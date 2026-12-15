from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.database import get_db
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()
@router.get("/api/desarrollador/listar-usuarios")
def desarrollador_listar_usuarios(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    
    admins = db.query(Usuario).filter(Usuario.rol == RolUsuario.ADMINISTRADOR).all()
    result = []
    for admin in admins:
        workers = db.query(Usuario).filter(Usuario.creado_por == admin.id).all()
        clientes_count = db.query(Cliente).filter(Cliente.usuario_id == admin.id).count()
        result.append({
            "id": admin.id,
            "nombre": admin.nombre,
            "email": admin.email,
            "activo": admin.activo,
            "clientes_count": clientes_count,
            "trabajadores": [
                {"id": w.id, "nombre": w.nombre, "email": w.email, "activo": w.activo}
                for w in workers
            ]
        })
    return result

@router.post("/api/desarrollador/desactivar-usuario")
def desarrollador_desactivar(target_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    dev = current_user
    if not dev or dev.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target = db.query(Usuario).filter(Usuario.id == target_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    target.activo = False
    db.commit()
    return {"status": "success", "mensaje": f"Usuario {target.nombre} desactivado"}

@router.post("/api/desarrollador/activar-usuario")
def desarrollador_activar(target_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    dev = current_user
    if not dev or dev.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target = db.query(Usuario).filter(Usuario.id == target_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    target.activo = True
    db.commit()
    return {"status": "success", "mensaje": f"Usuario {target.nombre} activado"}

@router.post("/api/desarrollador/eliminar-usuario")
def desarrollador_eliminar(target_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    dev = current_user
    if not dev or dev.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target = db.query(Usuario).filter(Usuario.id == target_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    if target.rol == RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=400, detail="No puedes eliminar otro desarrollador")
    db.delete(target)
    db.commit()
    return {"status": "success", "mensaje": f"Usuario {target.nombre} eliminado"}

@router.get("/api/desarrollador/dias-registro")
def desarrollador_dias_registro(admin_id: int = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target_id = admin_id if admin_id else usuario_id
    dias = [d[0] for d in db.query(AdminDiaRegistro.dia).filter(AdminDiaRegistro.admin_id == target_id).all()]
    return {"dias": dias}

@router.post("/api/desarrollador/dias-registro")
def desarrollador_actualizar_dias_registro(datos: dict, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    admin_id = datos.get("admin_id")
    if not admin_id:
        raise HTTPException(status_code=400, detail="admin_id requerido")
    db.query(AdminDiaRegistro).filter(AdminDiaRegistro.admin_id == admin_id).delete()
    for dia in datos.get("dias", []):
        db.add(AdminDiaRegistro(admin_id=admin_id, dia=dia))
    db.commit()
    return {"status": "success", "dias": datos.get("dias", [])}

@router.post("/api/desarrollador/cambiar-contrasena")
def desarrollador_cambiar_contrasena(datos: dict, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target_id = datos.get("target_id")
    nueva_contrasena = datos.get("nueva_contrasena")
    if not target_id or not nueva_contrasena:
        raise HTTPException(status_code=400, detail="target_id y nueva_contrasena requeridos")
    target = db.query(Usuario).filter(Usuario.id == target_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    target.password_hash = hash_password(nueva_contrasena)
    db.commit()
    return {"status": "success", "mensaje": "Contraseña actualizada"}

@router.post("/api/desarrollador/cambiar-email")
def desarrollador_cambiar_email(datos: dict, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    target_id = datos.get("target_id")
    nuevo_email = datos.get("nuevo_email")
    if not target_id or not nuevo_email:
        raise HTTPException(status_code=400, detail="target_id y nuevo_email requeridos")
    existe = db.query(Usuario).filter(Usuario.email == nuevo_email).first()
    if existe:
        raise HTTPException(status_code=400, detail="El email ya está registrado")
    target = db.query(Usuario).filter(Usuario.id == target_id).first()
    if not target:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    target.email = nuevo_email
    db.commit()
    return {"status": "success", "mensaje": "Email actualizado"}

@router.get("/api/desarrollador/solicitudes")
def desarrollador_listar_solicitudes(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    solicitudes = db.query(SolicitudRegistro).filter(SolicitudRegistro.estado == "pendiente").order_by(SolicitudRegistro.fecha_solicitud.desc()).all()
    return [
        {
            "id": s.id,
            "nombres": s.nombres,
            "email": s.email,
            "mensaje": s.mensaje,
            "fecha_solicitud": s.fecha_solicitud,
        }
        for s in solicitudes
    ]

@router.post("/api/desarrollador/aprobar-solicitud")
def desarrollador_aprobar_solicitud(datos: dict, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    if not usuario or usuario.rol != RolUsuario.DESARROLLADOR:
        raise HTTPException(status_code=403, detail="Solo desarrolladores")
    solicitud_id = datos.get("solicitud_id")
    accion = datos.get("accion")
    if not solicitud_id or accion not in ("aprobar", "rechazar"):
        raise HTTPException(status_code=400, detail="solicitud_id y accion (aprobar/rechazar) requeridos")
    solicitud = db.query(SolicitudRegistro).filter(SolicitudRegistro.id == solicitud_id).first()
    if not solicitud:
        raise HTTPException(status_code=404, detail="Solicitud no encontrada")
    if solicitud.estado != "pendiente":
        raise HTTPException(status_code=400, detail="La solicitud ya fue procesada")

    if accion == "rechazar":
        solicitud.estado = "rechazado"
        db.commit()
        return {"status": "success", "mensaje": f"Solicitud de {solicitud.nombres} rechazada"}

    nuevo_usuario = Usuario(
        nombre=solicitud.nombres,
        email=solicitud.email,
        password_hash=solicitud.password_hash,
        rol=RolUsuario.ADMINISTRADOR
    )
    db.add(nuevo_usuario)
    solicitud.estado = "aprobado"
    db.commit()
    return {
        "status": "success",
        "usuario_id": nuevo_usuario.id,
        "mensaje": f"Administrador {solicitud.nombres} creado exitosamente"
    }
