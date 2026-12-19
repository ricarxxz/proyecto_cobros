from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Request, UploadFile
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.database import get_db
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()
@router.post("/api/admin/registrar-trabajador")
def registrar_trabajador(usuario: UsuarioRegistro, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden registrar trabajadores")
    
    email_norm = (usuario.email or "").strip().lower()
    # Verificar si el email ya existe
    db_usuario = db.query(Usuario).filter(func.lower(Usuario.email) == email_norm).first()
    if db_usuario:
        raise HTTPException(status_code=400, detail="El email ya está registrado")
    
    # Crear nuevo trabajador (vinculado al admin; puede ser trabajador o administrador)
    rol_val = usuario.rol.value if isinstance(usuario.rol, RolUsuario) else str(usuario.rol or "trabajador")
    if rol_val not in (RolUsuario.TRABAJADOR.value, RolUsuario.ADMINISTRADOR.value):
        rol_val = RolUsuario.TRABAJADOR.value
    nuevo_trabajador = Usuario(
        nombre=usuario.nombres,
        email=email_norm,
        telefono=usuario.telefono,
        password_hash=hash_password(usuario.password),
        rol=rol_val,
        creado_por=admin_id
    )
    db.add(nuevo_trabajador)
    db.commit()
    db.refresh(nuevo_trabajador)
    
    return {
        "status": "success",
        "usuario_id": nuevo_trabajador.id,
        "nombre": nuevo_trabajador.nombre,
        "rol": nuevo_trabajador.rol,
        "mensaje": f"Trabajador {usuario.nombres} registrado exitosamente"
    }

@router.get("/api/admin/listar-trabajadores")
def listar_trabajadores(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden acceder a esto")
    
    # Obtener trabajadores (y otros administradores creados por este admin)
    trabajadores = db.query(Usuario).filter(
        Usuario.creado_por == admin_id,
        Usuario.rol.in_([RolUsuario.TRABAJADOR, RolUsuario.ADMINISTRADOR]),
    ).all()
    
    resultado = []
    for t in trabajadores:
        # Contar clientes cuyo `dia_cobro` está entre los días asignados a este trabajador
        dias_asignados = [d[0] for d in db.query(TrabajadorDia.dia).filter(TrabajadorDia.usuario_id == t.id).all()]
        if dias_asignados:
            clientes_asignados = db.query(Cliente).filter(Cliente.dia_cobro.in_(dias_asignados), Cliente.activo == True).count()
        else:
            clientes_asignados = 0
        resultado.append({
            "id": t.id,
            "nombre": t.nombre,
            "email": t.email,
            "telefono": t.telefono,
            "rol": t.rol,
            "activo": t.activo,
            "fecha_creacion": t.fecha_creacion,
            "clientes_asignados": clientes_asignados,
            "dias_asignados": dias_asignados
        })
    
    return resultado


@router.post("/api/admin/editar-trabajador")
async def editar_trabajador(request: Request, trabajador_id: int, nombres: str = None, email: str = None, activo: bool = None, password: str = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden editar trabajadores")

    trabajador = db.query(Usuario).filter(
        Usuario.id == trabajador_id,
        Usuario.creado_por == admin_id,
        Usuario.rol.in_([RolUsuario.TRABAJADOR, RolUsuario.ADMINISTRADOR]),
    ).first()
    if not trabajador:
        raise HTTPException(status_code=404, detail="Trabajador no encontrado")

    body = {}
    try:
        body = await request.json()
    except Exception:
        body = {}

    nombres = request.query_params.get("nombres") if request.query_params.get("nombres") is not None else (body.get("nombres") or nombres)
    email = request.query_params.get("email") if request.query_params.get("email") is not None else (body.get("email") or email)
    telefono = request.query_params.get("telefono") if request.query_params.get("telefono") is not None else body.get("telefono")
    rol = request.query_params.get("rol") if request.query_params.get("rol") is not None else body.get("rol")
    activo_raw = request.query_params.get("activo") if request.query_params.get("activo") is not None else body.get("activo")
    password = request.query_params.get("password") if request.query_params.get("password") is not None else (body.get("password") or password)
    activo = _coerce_bool(activo_raw) if activo_raw is not None else activo

    if nombres:
        trabajador.nombre = nombres
    if email and email != trabajador.email:
        # Verificar conflicto de email
        existe = db.query(Usuario).filter(Usuario.email == email).first()
        if existe:
            raise HTTPException(status_code=400, detail="Email ya en uso")
        trabajador.email = email
    if telefono is not None:
        trabajador.telefono = str(telefono).strip() or None
    if rol in (RolUsuario.TRABAJADOR.value, RolUsuario.ADMINISTRADOR.value):
        trabajador.rol = rol
    if activo is not None:
        trabajador.activo = activo
    if password:
        trabajador.password_hash = hash_password(password)

    db.commit()
    db.refresh(trabajador)

    return {"status": "success", "trabajador_id": trabajador.id, "mensaje": "Trabajador actualizado"}


@router.post("/api/admin/eliminar-trabajador")
def eliminar_trabajador(trabajador_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden eliminar trabajadores")

    trabajador = db.query(Usuario).filter(
        Usuario.id == trabajador_id,
        Usuario.creado_por == admin_id,
        Usuario.rol.in_([RolUsuario.TRABAJADOR, RolUsuario.ADMINISTRADOR]),
    ).first()
    if not trabajador:
        raise HTTPException(status_code=404, detail="Trabajador no encontrado")

    # Soft delete: desactivar
    trabajador.activo = False
    db.commit()

    return {"status": "success", "trabajador_id": trabajador.id, "mensaje": "Trabajador desactivado"}


@router.post("/api/admin/asignar-trabajador-dia")
def asignar_trabajador_dia(trabajador_id: int, dia: str, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden asignar días a trabajadores")

    trabajador = db.query(Usuario).filter(
        Usuario.id == trabajador_id,
        Usuario.rol == RolUsuario.TRABAJADOR,
        Usuario.creado_por == admin_id
    ).first()
    if not trabajador:
        raise HTTPException(status_code=404, detail="Trabajador no encontrado")

    # Evitar duplicados
    existente = db.query(TrabajadorDia).filter(TrabajadorDia.usuario_id == trabajador_id, TrabajadorDia.dia == dia).first()
    if existente:
        raise HTTPException(status_code=400, detail="El trabajador ya tiene asignado ese día")

    asignacion = TrabajadorDia(usuario_id=trabajador_id, dia=dia)
    db.add(asignacion)
    db.commit()

    return {"status": "success", "mensaje": f"Trabajador {trabajador.nombre} asignado al día {dia}"}


@router.post("/api/admin/desasignar-trabajador-dia")
def desasignar_trabajador_dia(trabajador_id: int, dia: str, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden desasignar días")

    # Verificar que el trabajador pertenece a este admin
    trabajador = db.query(Usuario).filter(
        Usuario.id == trabajador_id,
        Usuario.rol == RolUsuario.TRABAJADOR,
        Usuario.creado_por == admin_id
    ).first()
    if not trabajador:
        raise HTTPException(status_code=404, detail="Trabajador no encontrado o no pertenece a este admin")

    asignacion = db.query(TrabajadorDia).filter(TrabajadorDia.usuario_id == trabajador_id, TrabajadorDia.dia == dia).first()
    if not asignacion:
        raise HTTPException(status_code=404, detail="Asignación no encontrada")

    db.delete(asignacion)
    db.commit()

    return {"status": "success", "mensaje": f"Desasignado día {dia} para trabajador {trabajador_id}"}


@router.get("/api/admin/listar-asignaciones")
def listar_asignaciones(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden ver las asignaciones")

    # Solo trabajadores creados por este admin
    trabajadores_ids = [
        t[0] for t in db.query(Usuario.id).filter(
            Usuario.rol == RolUsuario.TRABAJADOR,
            Usuario.creado_por == admin_id
        ).all()
    ]
    asignaciones = db.query(TrabajadorDia).filter(
        TrabajadorDia.usuario_id.in_(trabajadores_ids)
    ).all() if trabajadores_ids else []
    resultado = []
    for a in asignaciones:
        trabajador = db.query(Usuario).filter(Usuario.id == a.usuario_id).first()
        resultado.append({
            "id": a.id,
            "trabajador_id": a.usuario_id,
            "trabajador_nombre": trabajador.nombre if trabajador else None,
            "dia": a.dia
        })

    return resultado


@router.get("/api/usuarios/perfil")
def ver_perfil(current_user: Usuario = Depends(get_current_user)):
    """Datos del usuario autenticado."""
    return {
        "id": current_user.id,
        "nombre": current_user.nombre,
        "email": current_user.email,
        "telefono": current_user.telefono,
        "avatar_url": current_user.avatar_url,
        "rol": current_user.rol,
        "activo": current_user.activo,
    }


@router.post("/api/usuarios/perfil")
def actualizar_perfil(
    datos: PerfilActualizacion,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Actualiza los datos del usuario autenticado."""
    if datos.nombre is not None:
        current_user.nombre = datos.nombre.strip() or current_user.nombre
    if datos.telefono is not None:
        current_user.telefono = (datos.telefono or "").strip() or None
    if datos.avatar_url is not None:
        current_user.avatar_url = (datos.avatar_url or "").strip() or None
    db.commit()
    return {
        "status": "success",
        "mensaje": "Perfil actualizado",
        "perfil": {
            "id": current_user.id,
            "nombre": current_user.nombre,
            "email": current_user.email,
            "telefono": current_user.telefono,
            "avatar_url": current_user.avatar_url,
            "rol": current_user.rol,
        },
    }


@router.post("/api/usuarios/perfil/avatar")
def subir_avatar_perfil(
    request: Request,
    archivo: UploadFile = File(...),
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Sube una imagen de perfil y actualiza avatar_url del usuario."""
    import os
    import uuid

    ext = os.path.splitext(archivo.filename or "")[1].lower()
    if ext not in (".jpg", ".jpeg", ".png", ".webp"):
        raise HTTPException(status_code=400, detail="Formato no permitido. Usa JPG, PNG o WEBP")

    os.makedirs("uploads/avatars", exist_ok=True)
    nombre_archivo = f"{current_user.id}_{uuid.uuid4().hex}{ext}"
    ruta_archivo = os.path.join("uploads", "avatars", nombre_archivo)

    contenido = archivo.file.read()
    if len(contenido) > 5 * 1024 * 1024:
        raise HTTPException(status_code=400, detail="La imagen no puede superar los 5 MB")

    with open(ruta_archivo, "wb") as f:
        f.write(contenido)

    base = str(request.base_url).rstrip("/")
    avatar_url = f"{base}/uploads/avatars/{nombre_archivo}"
    current_user.avatar_url = avatar_url
    db.commit()
    return {"status": "success", "avatar_url": avatar_url}


@router.post("/api/usuarios/cambiar-password")
def cambiar_password_propio(
    datos: CambioPasswordPropio,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Cambia la contraseña del usuario autenticado."""
    if not verify_password(datos.password_actual, current_user.password_hash or ""):
        raise HTTPException(status_code=400, detail="La contraseña actual no es correcta")
    try:
        current_user.password_hash = hash_password(datos.password_nueva)
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error))
    db.commit()
    return {"status": "success", "mensaje": "Contraseña actualizada"}
