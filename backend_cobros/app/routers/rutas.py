"""Rutas de cobro: abrir y cerrar el cobro de cada día."""
from datetime import date, datetime

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.rutas import (
    DIAS_SEMANA,
    apertura_del_dia,
    asegurar_rutas,
    cerrar_ruta,
    nombre_ruta,
    ruta_corresponde_al_dia,
    rutas_abiertas_del_usuario,
    tiene_ruta_abierta_hoy,
    totales_ruta,
)
from app.core.security import get_current_user, hash_password, verify_password
from app.models import AperturaRuta, RutaCobro, Usuario
from app.utils.tiempo import hoy_colombia
from app.models import Usuario, RolUsuario

router = APIRouter()


@router.get("/api/rutas")
def listar_rutas(
    fecha: date = None,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Rutas del sistema con su estado de hoy y el cuadre del día."""
    dia = fecha or hoy_colombia()
    asegurar_rutas(db)
    db.commit()

    resultado = []
    for ruta in db.query(RutaCobro).order_by(RutaCobro.orden).all():
        totales = totales_ruta(db, ruta.clave, dia)
        apertura = apertura_del_dia(db, ruta.clave, dia)
        trabajador = None
        if apertura and apertura.trabajador_id:
            t = db.query(Usuario).filter(Usuario.id == apertura.trabajador_id).first()
            if t:
                trabajador = {"id": t.id, "nombre": t.nombre}
        resultado.append(
            {
                "clave": ruta.clave,
                "nombre": ruta.nombre or nombre_ruta(ruta.clave),
                "valor_base": ruta.valor_base or 0.0,
                "abierta": bool(apertura and not apertura.cerrada),
                "puede_abrirse_hoy": ruta_corresponde_al_dia(ruta.clave, dia),
                "trabajador": trabajador,
                "abierta_at": apertura.abierta_at.isoformat() if apertura else None,
                "totales": totales,
            }
        )
    return resultado


@router.post("/api/rutas/{clave}/abrir")
def abrir_ruta(
    clave: str,
    trabajador_id: str = None,
    valor_base: float = 0.0,
    fecha: date = None,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Abre el cobro de una ruta para hoy, con su base en efectivo.

    Solo se puede abrir la ruta que corresponde al día de hoy (martes → martes).
    Las rutas de flujo (diarios, quincenales, mensuales) se abren cualquier día.
    `trabajador_id` se recibe como texto para tolerar el parámetro vacío
    (`trabajador_id=`) que enviaba el cliente y respondía 422.
    """
    dia = fecha or hoy_colombia()
    asegurar_rutas(db)

    ruta = db.query(RutaCobro).filter(RutaCobro.clave == clave).first()
    if not ruta:
        raise HTTPException(status_code=404, detail="Ruta no encontrada")

    if not ruta_corresponde_al_dia(clave, dia):
        raise HTTPException(
            status_code=400,
            detail=(
                f"La ruta {nombre_ruta(clave)} solo se puede abrir los "
                f"{nombre_ruta(clave)}. Hoy es {DIAS_SEMANA[dia.weekday()]}."
            ),
        )

    if apertura_del_dia(db, clave, dia):
        raise HTTPException(
            status_code=400,
            detail=f"El cobro de {nombre_ruta(clave)} ya está abierto hoy.",
        )

    trabajador = None
    if trabajador_id not in (None, ""):
        try:
            tid = int(trabajador_id)
        except (TypeError, ValueError):
            raise HTTPException(status_code=400, detail="Trabajador inválido")
        trabajador = db.query(Usuario).filter(Usuario.id == tid).first()
        if not trabajador:
            raise HTTPException(status_code=404, detail="Trabajador no encontrado")

    apertura = AperturaRuta(
        ruta=clave,
        fecha=dia,
        trabajador_id=trabajador.id if trabajador else current_user.id,
        valor_base=round(valor_base or 0.0, 2),
        abierta_at=datetime.utcnow(),
        cerrada=False,
    )
    db.add(apertura)

    ruta.abierto = True
    ruta.abierto_at = datetime.utcnow()
    ruta.trabajador_id = trabajador.id if trabajador else current_user.id
    if valor_base:
        ruta.valor_base = round(valor_base, 2)

    db.commit()
    db.refresh(apertura)

    return {
        "status": "success",
        "mensaje": (
            f"{nombre_ruta(clave)} abierto"
            + (f" · {trabajador.nombre} habilitado" if trabajador else "")
            + f" · Base {apertura.valor_base:,.0f}"
        ),
        "ruta": clave,
        "apertura_id": apertura.id,
        "totales": totales_ruta(db, clave, dia),
    }


@router.post("/api/rutas/{clave}/cerrar")
async def cerrar_cobro_ruta(
    clave: str,
    request: Request,
    nota: str = None,
    fecha: date = None,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Cierra el cobro del día de una ruta y guarda el cierre."""
    dia = fecha or hoy_colombia()
    body = {}
    try:
        body = await request.json()
    except Exception:
        body = {}
    if nota is None and isinstance(body, dict):
        nota = body.get("nota")
    ruta = db.query(RutaCobro).filter(RutaCobro.clave == clave).first()
    if not ruta:
        raise HTTPException(status_code=404, detail="Ruta no encontrada")

    if not apertura_del_dia(db, clave, dia):
        raise HTTPException(
            status_code=400,
            detail=f"El cobro de {nombre_ruta(clave)} no está abierto hoy.",
        )

    totales = cerrar_ruta(db, clave, current_user.id, nota=nota, fecha=dia)
    db.commit()

    return {
        "status": "success",
        "mensaje": (
            f"Cierre {nombre_ruta(clave)} guardado · "
            f"Total base {totales['base_final']:,.0f}"
        ),
        "totales": totales,
    }


@router.get("/api/rutas/estado-cobro")
def estado_cobro(
    fecha: date = None,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Rutas abiertas hoy por el usuario actual (y por su equipo)."""
    dia = fecha or hoy_colombia()
    rutas = rutas_abiertas_del_usuario(db, current_user.id, dia)
    equipo_abierto = tiene_ruta_abierta_hoy(db, current_user, dia)
    return {
        "puede_cobrar": len(rutas) > 0 or (current_user.rol == RolUsuario.ADMINISTRADOR and equipo_abierto),
        "tiene_ruta_abierta": equipo_abierto,
        "rutas": [{"clave": r.clave, "nombre": r.nombre or nombre_ruta(r.clave)} for r in rutas],
    }
