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
from datetime import datetime

from sqlalchemy.orm import Session

from app.models import Cuota, PagoCuota, Prestamo


def cuotas_del_prestamo(db: Session, prestamo: Prestamo) -> list[Cuota]:
    """Todas las cuotas del préstamo (incluye las ya saldadas)."""
    return db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()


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
    pendientes = [c for c in cuotas if not c.pagada]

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
