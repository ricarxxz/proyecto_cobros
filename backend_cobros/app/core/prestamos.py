"""Cálculo de la deuda pendiente de un préstamo.

Regla: lo que el cliente debe = `total_deuda` (lo que se prestó con interés)
menos lo que realmente ha pagado.

"Lo que ha pagado" se toma del libro de pagos (`PagoCuota.cantidad_pagada`) y,
por si algún pago no quedó registrado ahí, también del valor pagado de las
cuotas; se usa el mayor de los dos.

Importante: la sesión se crea con `autoflush=False`. Por eso el cálculo se
hace en Python sobre los objetos ya cargados en la sesión (que sí reflejan los
cambios en memoria) y nunca con un `SUM` sobre la base de datos: un agregado
leería el estado anterior al pago y dejaría el préstamo con la deuda Vieja.
"""
from datetime import date, datetime

from sqlalchemy.orm import Session

from app.models import Cuota, FrecuenciaCuota, InteresMora, PagoCuota, Prestamo
from app.utils.helpers import fechas_plan_pagos, normalizar_dia_semana
from app.utils.tiempo import hoy_colombia

ESTADO_VIGENTE = "vigente"
ESTADO_SUSTITUIDA = "sustituida"


def es_vigente(cuota: Cuota) -> bool:
    """Una cuota sustituida ya no cuenta como deuda vigente."""
    return (cuota.estado or ESTADO_VIGENTE) != ESTADO_SUSTITUIDA


def cuotas_del_prestamo(db: Session, prestamo: Prestamo) -> list[Cuota]:
    """Todas las cuotas del préstamo (incluye las ya saldadas)."""
    return (
        db.query(Cuota)
        .filter(Cuota.prestamo_id == prestamo.id)
        .order_by(Cuota.numero_cuota)
        .all()
    )


def total_pagado(db: Session, prestamo: Prestamo) -> float:
    """Dinero efectivamente pagado por el préstamo."""
    # El pago registrado en esta misma transacción todavía no está en la BD
    # (autoflush=False), así que se fuerza el volcado antes de consultarlo.
    db.flush()
    libro = db.query(PagoCuota).filter(PagoCuota.prestamo_id == prestamo.id).all()
    desde_pagos = round(sum(p.cantidad_pagada or 0.0 for p in libro), 2)
    desde_cuotas = round(
        sum(c.valor_pagado or 0.0 for c in cuotas_del_prestamo(db, prestamo)), 2
    )
    return max(desde_pagos, desde_cuotas)


def deuda_pendiente(db: Session, prestamo: Prestamo) -> float:
    """Lo que el cliente aún debe (no modifica nada).

    Se toma el mayor entre:
      - la suma del pendiente de las cuotas todavía sin pagar, y
      - `total_deuda` menos lo efectivamente pagado.

    Así nunca se pierde deuda que quedó registrada a nivel de préstamo (por
    ejemplo intereses cargados sin repartirse entre las cuotas).
    """
    cuotas = cuotas_del_prestamo(db, prestamo)
    pendientes = [c for c in cuotas if not c.pagada and es_vigente(c)]

    if not pendientes:
        # Todas las cuotas están saldadas: no se debe nada.
        return 0.0

    por_cuotas = round(sum(c.valor_pendiente or 0.0 for c in pendientes), 2)

    if (prestamo.total_deuda or 0.0) > 0:
        por_prestamo = round((prestamo.total_deuda or 0.0) - total_pagado(db, prestamo), 2)
    else:
        por_prestamo = por_cuotas

    return round(max(0.0, por_cuotas, por_prestamo), 2)


def recalcular_deuda_prestamo(db: Session, prestamo: Prestamo) -> float:
    """Recalcula `deuda_restante`, `pagado` y `fecha_finalizacion` del préstamo."""
    pendiente = deuda_pendiente(db, prestamo)
    prestamo.deuda_restante = pendiente

    if pendiente <= 0:
        prestamo.pagado = True
        if not prestamo.fecha_finalizacion:
            prestamo.fecha_finalizacion = datetime.utcnow()
    else:
        prestamo.pagado = False
        prestamo.fecha_finalizacion = None

    return pendiente


def cerrar_cuotas_pendientes(db: Session, prestamo: Prestamo) -> int:
    """Marca como saldadas las cuotas que quedaron pendientes.

    Se usa cuando un préstamo se renueva o se refinancia: la deuda anterior se
    absorbe en el préstamo nuevo, así que sus cuotas quedan saldadas.
    """
    cerradas = 0
    for cuota in cuotas_del_prestamo(db, prestamo):
        if cuota.pagada:
            continue
        cuota.pagada = True
        cuota.valor_pendiente = 0
        cerradas += 1
    if cerradas:
        recalcular_deuda_prestamo(db, prestamo)
    return cerradas


def plan_interes(
    db: Session,
    prestamo: Prestamo,
    porcentaje: float,
    numero_cuotas: int,
    frecuencia: FrecuenciaCuota,
    dia_semana: str,
    fecha_inicio: date | None = None,
) -> dict:
    """Calcula el plan de pago tras aplicar interés de mora (sin escribir nada).

    El interés se aplica sobre todo lo que el cliente debe hasta el momento.
    Ejemplo: debe 100.000 y se aplica 20% -> debe 120.000, repartido en las
    cuotas del plan y con vencimientos los días indicados.
    """
    if porcentaje < 0:
        raise ValueError("El porcentaje no puede ser negativo.")
    if numero_cuotas < 1:
        raise ValueError("Debe haber al menos una cuota.")

    dia = normalizar_dia_semana(dia_semana)
    inicio = fecha_inicio or hoy_colombia()

    pendientes = [
        c for c in cuotas_del_prestamo(db, prestamo)
        if not c.pagada and es_vigente(c)
    ]

    deuda_actual = round(deuda_pendiente(db, prestamo), 2)
    monto_interes = round(deuda_actual * (porcentaje / 100), 2)
    deuda_nueva = round(deuda_actual + monto_interes, 2)

    valor_cuota = round(deuda_nueva / numero_cuotas, 2)
    # La última cuota absorbe el redondeo para que el total cuadre exacto.
    valores = [valor_cuota] * numero_cuotas
    valores[-1] = round(deuda_nueva - valor_cuota * (numero_cuotas - 1), 2)

    fechas = fechas_plan_pagos(inicio, numero_cuotas, frecuencia, dia)

    return {
        "prestamo_id": prestamo.id,
        "cliente_id": prestamo.cliente_id,
        "porcentaje": porcentaje,
        "deuda_actual": deuda_actual,
        "monto_interes": monto_interes,
        "deuda_nueva": deuda_nueva,
        "numero_cuotas": numero_cuotas,
        "frecuencia": frecuencia.value,
        "dia_semana": dia,
        "fecha_inicio": inicio.isoformat(),
        "cuotas_reemplazadas": len(pendientes),
        "valor_cuota": valor_cuota,
        "plan": [
            {
                "numero": i + 1,
                "valor": valores[i],
                "vencimiento": fechas[i].isoformat(),
            }
            for i in range(numero_cuotas)
        ],
    }


def aplicar_interes_y_replanificar(
    db: Session,
    prestamo: Prestamo,
    porcentaje: float,
    numero_cuotas: int,
    frecuencia: FrecuenciaCuota,
    dia_semana: str,
    usuario_id: int | None = None,
    fecha_inicio: date | None = None,
) -> dict:
    """Aplica el interés de mora y reemplaza las cuotas pendientes por el plan.

    Las cuotas pendientes que se reemplazan quedan con `estado='sustituida'`
    (no se borran) para no perder los pagos parciales ya registrados.
    """
    plan = plan_interes(
        db, prestamo, porcentaje, numero_cuotas, frecuencia, dia_semana, fecha_inicio
    )

    # 1. Las cuotas pendientes vigentes pasan a sustituidas.
    for cuota in cuotas_del_prestamo(db, prestamo):
        if cuota.pagada or not es_vigente(cuota):
            continue
        cuota.estado = ESTADO_SUSTITUIDA
        cuota.valor_pendiente = 0
        cuota.pagada = True

    # 2. Se crean las cuotas del plan, numeradas a continuación de las que ya
    #    existen para no cambiar los números del historial.
    ultimo_numero = max(
        [c.numero_cuota or 0 for c in cuotas_del_prestamo(db, prestamo)] or [0]
    )
    for detalle in plan["plan"]:
        db.add(
            Cuota(
                prestamo_id=prestamo.id,
                numero_cuota=ultimo_numero + detalle["numero"],
                valor_cuota=detalle["valor"],
                fecha_vencimiento=date.fromisoformat(detalle["vencimiento"]),
                pagada=False,
                valor_pagado=0.0,
                valor_pendiente=detalle["valor"],
                atrasada=False,
                estado=ESTADO_VIGENTE,
            )
        )

    # La sesión tiene autoflush=False: sin este volcado las cuotas nuevas no
    # existirían todavía en la BD y el recálculo no las vería.
    db.flush()

    # 3. El préstamo reflecte el interés aplicado.
    prestamo.total_deuda = round((prestamo.total_deuda or 0.0) + plan["monto_interes"], 2)
    recalcular_deuda_prestamo(db, prestamo)

    # 4. Queda registrado el movimiento para poder auditarlo.
    db.add(
        InteresMora(
            prestamo_id=prestamo.id,
            cliente_id=prestamo.cliente_id,
            porcentaje=porcentaje,
            deuda_anterior=plan["deuda_actual"],
            monto_interes=plan["monto_interes"],
            deuda_nueva=plan["deuda_nueva"],
            numero_cuotas=numero_cuotas,
            frecuencia=plan["frecuencia"],
            dia_semana=plan["dia_semana"],
            fecha_inicio=date.fromisoformat(plan["fecha_inicio"]),
            usuario_id=usuario_id,
        )
    )

    return plan
