"""Rutas de cobro: apertura por día, cierre y control de cobro.

Una ruta es un día de la semana (lunes…domingo) o un flujo
(diarios, quincenales, mensuales). Cada ruta se abre una vez por día con una
base en efectivo y se cierra al terminar; de esa apertura depende el total de
base del día: base + cobrado - prestado - gastos.
"""
from datetime import date, datetime

from sqlalchemy.orm import Session

from app.core.access import ids_equipo
from app.models import (
    AperturaRuta,
    Cliente,
    CierreDia,
    Cuota,
    GastoDia,
    PagoCuota,
    Prestamo,
    RutaCobro,
    Usuario,
)
from app.utils.tiempo import hoy_colombia, rango_utc_del_dia

DIAS_SEMANA = [
    "lunes",
    "martes",
    "miercoles",
    "jueves",
    "viernes",
    "sabado",
    "domingo",
]

RUTAS_FLUJO = ["diarios", "quincenales", "mensuales"]

RUTAS_SISTEMA = DIAS_SEMANA + RUTAS_FLUJO

# Etiquetas legibles de las rutas de flujo (los días ya son legibles).
NOMBRES_FLUJO = {
    "diarios": "Diarios",
    "quincenales": "Quincenales",
    "mensuales": "Mensuales",
}


def nombre_ruta(clave: str) -> str:
    if clave in NOMBRES_FLUJO:
        return NOMBRES_FLUJO[clave]
    return clave.capitalize()


def ruta_corresponde_al_dia(clave: str, dia: date) -> bool:
    """¿Esta ruta se puede abrir hoy?

    Una ruta de día de la semana solo se abre ese día (la del lunes, los lunes).
    Las rutas de flujo (diarios, quincenales, mensuales) se pueden abrir cualquier
    día.
    """
    if clave in RUTAS_FLUJO:
        return True
    if clave not in DIAS_SEMANA:
        return False
    return dia.weekday() == DIAS_SEMANA.index(clave)


def asegurar_rutas(db: Session) -> list[RutaCobro]:
    """Crea las rutas del sistema si no existen y las devuelve ordenadas."""
    existentes = {r.clave: r for r in db.query(RutaCobro).all()}
    nuevas = []
    for orden, clave in enumerate(RUTAS_SISTEMA):
        if clave not in existentes:
            ruta = RutaCobro(
                clave=clave,
                nombre=nombre_ruta(clave),
                valor_base=0.0,
                abierto=False,
                orden=orden,
            )
            db.add(ruta)
            nuevas.append(ruta)
    if nuevas:
        db.flush()
    return (
        db.query(RutaCobro).order_by(RutaCobro.orden).all()
    )


def apertura_del_dia(db: Session, clave: str, fecha: date | None = None) -> AperturaRuta | None:
    """Apertura (abierta) de una ruta en una fecha."""
    dia = fecha or hoy_colombia()
    return (
        db.query(AperturaRuta)
        .filter(
            AperturaRuta.ruta == clave,
            AperturaRuta.fecha == dia,
            AperturaRuta.cerrada == False,
        )
        .order_by(AperturaRuta.abierta_at.desc())
        .first()
    )


def tiene_ruta_abierta_hoy(db: Session, usuario: Usuario, fecha: date | None = None) -> bool:
    """Indica si el usuario (o su equipo si es administrador) tiene al menos una ruta abierta hoy."""
    dia = fecha or hoy_colombia()
    equipo = ids_equipo(db, usuario)
    return (
        db.query(AperturaRuta)
        .filter(
            AperturaRuta.fecha == dia,
            AperturaRuta.cerrada == False,
            AperturaRuta.trabajador_id.in_(equipo),
        )
        .first()
        is not None
    )


def rutas_abiertas_del_usuario(db: Session, usuario_id: int, fecha: date | None = None):
    """Rutas que el usuario tiene abiertas hoy (para poder cobrar)."""
    dia = fecha or hoy_colombia()
    claves = [
        a.ruta
        for a in db.query(AperturaRuta)
        .filter(
            AperturaRuta.trabajador_id == usuario_id,
            AperturaRuta.fecha == dia,
            AperturaRuta.cerrada == False,
        )
        .all()
    ]
    if not claves:
        return []
    return (
        db.query(RutaCobro)
        .filter(RutaCobro.clave.in_(claves))
        .order_by(RutaCobro.orden)
        .all()
    )


def totales_ruta(db: Session, clave: str, fecha: date | None = None) -> dict:
    """Cuadre del día para una ruta: base, cobrado, prestado, gastos y base final."""
    dia = fecha or hoy_colombia()
    inicio_utc, fin_utc = rango_utc_del_dia(dia)

    apertura = (
        db.query(AperturaRuta)
        .filter(AperturaRuta.ruta == clave, AperturaRuta.fecha == dia)
        .order_by(AperturaRuta.abierta_at.desc())
        .first()
    )
    base = round(apertura.valor_base or 0.0, 2) if apertura else 0.0

    prestamos = (
        db.query(Prestamo)
        .join(Cliente, Cliente.id == Prestamo.cliente_id)
        .filter(
            Prestamo.ruta == clave,
            Prestamo.fecha_prestamo >= inicio_utc,
            Prestamo.fecha_prestamo <= fin_utc,
        )
        .all()
    )
    prestado = round(sum(p.monto_prestado or 0.0 for p in prestamos), 2)
    cartulinas_prestamos = sum(p.valor_cartulina or 0.0 for p in prestamos)

    pagos = (
        db.query(PagoCuota)
        .join(Prestamo, Prestamo.id == PagoCuota.prestamo_id)
        .join(Cliente, Cliente.id == Prestamo.cliente_id)
        .filter(
            Prestamo.ruta == clave,
            PagoCuota.fecha_pago >= inicio_utc,
            PagoCuota.fecha_pago <= fin_utc,
        )
        .all()
    )
    cuotas = round(sum(p.cantidad_pagada or 0.0 for p in pagos), 2)
    cartulinas_pagos = sum(p.cartulina or 0.0 for p in pagos)
    cartulinas = round(cartulinas_pagos + cartulinas_prestamos, 2)
    cobrado = round(cuotas + cartulinas, 2)

    gastos = (
        db.query(GastoDia)
        .filter(
            GastoDia.ruta == clave,
            GastoDia.fecha == dia,
        )
        .order_by(GastoDia.fecha_registro.desc())
        .all()
    )
    total_gastos = round(sum(g.valor or 0.0 for g in gastos), 2)

    base_final = round(base + cobrado - prestado - total_gastos, 2)

    return {
        "ruta": clave,
        "fecha": dia.isoformat(),
        "base_inicial": base,
        "apertura_id": apertura.id if apertura else None,
        "abierta": bool(apertura and not apertura.cerrada),
        "cuotas_total": cuotas,
        "cartulinas_total": cartulinas,
        "total_ingresos": cobrado,
        "prestamos_total": prestado,
        "gastos_total": total_gastos,
        "gastos": [
            {
                "id": g.id,
                "concepto": g.concepto,
                "valor": g.valor,
                "categoria": g.categoria,
                "fecha_registro": g.fecha_registro.isoformat()
                if g.fecha_registro
                else None,
            }
            for g in gastos
        ],
        "base_final": base_final,
        "saldo_neto": round(cobrado - total_gastos, 2),
    }


def cerrar_ruta(
    db: Session,
    clave: str,
    usuario_id: int,
    nota: str | None = None,
    fecha: date | None = None,
) -> dict:
    """Cierra el cobro del día de una ruta y guarda el cierre."""
    dia = fecha or hoy_colombia()
    totales = totales_ruta(db, clave, dia)

    cierre = CierreDia(
        usuario_id=usuario_id,
        fecha_cierre=dia,
        total_cuotas_pagadas=totales["cuotas_total"],
        total_cartulinas=totales["cartulinas_total"],
        total_gastos=totales["gastos_total"],
        prestamos_total=totales["prestamos_total"],
        base_total=totales["base_inicial"],
        base_final=totales["base_final"],
        saldo_neto=totales["saldo_neto"],
        ruta=clave,
        nota=(nota or None),
        cerrado=True,
    )
    db.add(cierre)

    apertura = (
        db.query(AperturaRuta)
        .filter(AperturaRuta.ruta == clave, AperturaRuta.fecha == dia)
        .order_by(AperturaRuta.abierta_at.desc())
        .first()
    )
    if apertura:
        apertura.cerrada = True
        apertura.cerrada_at = datetime.utcnow()

    ruta = db.query(RutaCobro).filter(RutaCobro.clave == clave).first()
    if ruta:
        ruta.abierto = False

    db.flush()
    totales["cierre_id"] = cierre.id
    return totales
