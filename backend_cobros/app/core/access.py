"""Reglas de acceso y alcance por cuenta (tenant).

Un administrador solo accede a sus propios clientes. Un trabajador solo
accede a los clientes del administrador que lo creó y de los días que
tenga asignados. El desarrollador actúa como superusuario de soporte.
"""
from fastapi import HTTPException
from sqlalchemy.orm import Session

from app.models import AperturaRuta, Cliente, RolUsuario, TrabajadorDia, Usuario
from app.utils.tiempo import hoy_colombia


def es_administrador(usuario: Usuario) -> bool:
    return bool(usuario and usuario.rol == RolUsuario.ADMINISTRADOR)


def es_trabajador(usuario: Usuario) -> bool:
    return bool(usuario and usuario.rol == RolUsuario.TRABAJADOR)


def es_desarrollador(usuario: Usuario) -> bool:
    return bool(usuario and usuario.rol == RolUsuario.DESARROLLADOR)


def dias_asignados(db: Session, trabajador_id: int) -> set[str]:
    return {
        d[0]
        for d in db.query(TrabajadorDia.dia)
        .filter(TrabajadorDia.usuario_id == trabajador_id)
        .all()
    }


def ids_equipo(db: Session, usuario: Usuario) -> list[int]:
    """IDs del admin y sus trabajadores (o solo el usuario si no es admin)."""
    if not es_administrador(usuario):
        return [usuario.id]
    trabajadores = (
        db.query(Usuario.id)
        .filter(
            Usuario.rol == RolUsuario.TRABAJADOR,
            Usuario.creado_por == usuario.id,
        )
        .all()
    )
    return [usuario.id] + [t[0] for t in trabajadores]


def verificar_acceso_cliente(db: Session, cliente: Cliente, usuario: Usuario) -> None:
    """Lanza 403 si el usuario no puede operar sobre el cliente dado."""
    if cliente is None:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    if es_desarrollador(usuario):
        return

    if es_administrador(usuario):
        if cliente.usuario_id != usuario.id:
            raise HTTPException(
                status_code=403,
                detail="No tienes permiso para acceder a este cliente",
            )
        return

    if es_trabajador(usuario):
        if not usuario.creado_por or cliente.usuario_id != usuario.creado_por:
            raise HTTPException(
                status_code=403,
                detail="No tienes permiso para acceder a este cliente",
            )
        rutas_hoy = {
            a.ruta
            for a in db.query(AperturaRuta)
            .filter(
                AperturaRuta.trabajador_id == usuario.id,
                AperturaRuta.fecha == hoy_colombia(),
                AperturaRuta.cerrada == False,
            )
            .all()
        }
        if (
            cliente.dia_cobro not in dias_asignados(db, usuario.id)
            and (cliente.ruta or cliente.dia_cobro) not in rutas_hoy
        ):
            raise HTTPException(
                status_code=403,
                detail="No tienes permiso para acceder a este cliente",
            )
        return

    raise HTTPException(
        status_code=403,
        detail="No tienes permiso para acceder a este cliente",
    )
