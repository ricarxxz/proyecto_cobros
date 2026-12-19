import hashlib
import hmac
import logging
import secrets
from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.config import RESET_CODE_TTL_MINUTES, SECRET_KEY
from app.core.database import get_db
from app.core.security import create_access_token, get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.services.email import enviar_codigo_recuperacion
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

logger = logging.getLogger(__name__)

router = APIRouter()

_MAX_CODIGOS_POR_HORA = 10
_SEGUNDOS_ENTRE_CODIGOS = 60
_MAX_INTENTOS_CODIGO = 5


def _normalizar_email(email: str) -> str:
    return (email or "").strip().lower()


def _hash_codigo(codigo: str) -> str:
    return hmac.new(SECRET_KEY.encode("utf-8"), codigo.encode("utf-8"), hashlib.sha256).hexdigest()


def _enviar_codigo_en_segundo_plano(
    destino: str,
    nombre: str,
    codigo: str,
    minutos: int,
) -> None:
    try:
        enviar_codigo_recuperacion(destino, nombre, codigo, minutos)
    except Exception:
        logger.exception("No se pudo enviar el correo de recuperación a %s", destino)
@router.post("/api/auth/registro")
def registro_usuario(usuario: UsuarioRegistro, db: Session = Depends(get_db)):
    usuarios_existentes = db.query(Usuario).count()
    desarrolladores = db.query(Usuario).filter(Usuario.rol == RolUsuario.DESARROLLADOR).count()

    email_norm = _normalizar_email(usuario.email)
    # Verificar si el email ya existe en usuarios o solicitudes
    db_usuario = db.query(Usuario).filter(func.lower(Usuario.email) == email_norm).first()
    if db_usuario:
        raise HTTPException(status_code=400, detail="El email ya está registrado")
    solicitud_existente = db.query(SolicitudRegistro).filter(
        func.lower(SolicitudRegistro.email) == email_norm,
        SolicitudRegistro.estado == "pendiente",
    ).first()
    if solicitud_existente:
        raise HTTPException(status_code=400, detail="Ya hay una solicitud pendiente con este email")

    # Primer usuario siempre se registra directo como administrador
    if usuarios_existentes == 0:
        nuevo_usuario = Usuario(
            nombre=usuario.nombres,
            email=email_norm,
            password_hash=hash_password(usuario.password),
            rol=RolUsuario.ADMINISTRADOR
        )
        db.add(nuevo_usuario)
        db.commit()
        db.refresh(nuevo_usuario)
        return {
            "status": "success",
            "usuario_id": nuevo_usuario.id,
            "nombre": nuevo_usuario.nombre,
            "rol": nuevo_usuario.rol,
            "mensaje": "Primer administrador registrado"
        }

    # Si hay desarrollador, crear solicitud pendiente
    if desarrolladores > 0:
        solicitud = SolicitudRegistro(
            nombres=usuario.nombres,
            email=usuario.email,
            password_hash=hash_password(usuario.password),
            mensaje=usuario.mensaje if hasattr(usuario, 'mensaje') and usuario.mensaje else "",
        )
        db.add(solicitud)
        db.commit()
        return {
            "status": "solicitud_creada",
            "mensaje": "Solicitud enviada. Espera a que el desarrollador la apruebe."
        }

    raise HTTPException(status_code=403, detail="No hay desarrollador para aprobar tu registro")

@router.post("/api/auth/login")
def login(credenciales: UsuarioLogin, db: Session = Depends(get_db)):
    usuario = db.query(Usuario).filter(Usuario.email == credenciales.email).first()
    
    if not usuario or not verify_password(credenciales.password, usuario.password_hash):
        raise HTTPException(status_code=401, detail="Email o contraseña incorrectos")
    
    if not usuario.activo:
        raise HTTPException(status_code=403, detail="Cuenta desactivada. Contacte al administrador.")
    
    return {
        "status": "success",
        "usuario_id": usuario.id,
        "nombre": usuario.nombre,
        "email": usuario.email,
        "rol": usuario.rol,
        "access_token": create_access_token(
            usuario.id, usuario.rol, usuario.password_hash
        ),
        "token_type": "bearer",
    }

@router.get("/api/auth/verificar-activo")
def verificar_activo(current_user: Usuario = Depends(get_current_user)):
    return {"activo": current_user.activo}


@router.post("/api/auth/forgot-password")
def forgot_password(
    datos: ForgotPasswordRequest,
    background_tasks: BackgroundTasks,
    db: Session = Depends(get_db),
):
    respuesta = {
        "status": "success",
        "mensaje": "Código de recuperación enviado a tu correo.",
    }

    email = _normalizar_email(datos.email)
    if not email:
        raise HTTPException(status_code=400, detail="Ingresa un correo válido")

    usuario = db.query(Usuario).filter(func.lower(Usuario.email) == email).first()
    if not usuario or not usuario.activo:
        raise HTTPException(
            status_code=404,
            detail="Este correo no está registrado en el sistema",
        )

    ahora = datetime.utcnow()

    # Evita reenvíos seguidos y limita la cantidad por hora.
    ultimo = (
        db.query(PasswordResetCode)
        .filter(PasswordResetCode.usuario_id == usuario.id)
        .order_by(PasswordResetCode.creado_en.desc())
        .first()
    )
    if ultimo and (ahora - ultimo.creado_en) < timedelta(seconds=_SEGUNDOS_ENTRE_CODIGOS):
        return respuesta

    codigos_recientes = (
        db.query(PasswordResetCode)
        .filter(
            PasswordResetCode.usuario_id == usuario.id,
            PasswordResetCode.creado_en >= ahora - timedelta(hours=1),
        )
        .count()
    )
    if codigos_recientes >= _MAX_CODIGOS_POR_HORA:
        return respuesta

    # Solo puede existir un código vigente por usuario.
    db.query(PasswordResetCode).filter(
        PasswordResetCode.usuario_id == usuario.id,
        PasswordResetCode.usado.is_(False),
    ).update({"usado": True})

    codigo = f"{secrets.randbelow(1_000_000):06d}"
    db.add(
        PasswordResetCode(
            usuario_id=usuario.id,
            codigo_hash=_hash_codigo(codigo),
            expira_en=ahora + timedelta(minutes=RESET_CODE_TTL_MINUTES),
        )
    )
    db.commit()

    background_tasks.add_task(
        _enviar_codigo_en_segundo_plano,
        usuario.email,
        usuario.nombre,
        codigo,
        RESET_CODE_TTL_MINUTES,
    )
    return respuesta


@router.post("/api/auth/reset-password")
def reset_password(datos: ResetPasswordRequest, db: Session = Depends(get_db)):
    error_generico = HTTPException(
        status_code=400, detail="Código inválido o vencido"
    )

    email = _normalizar_email(datos.email)
    codigo = (datos.codigo or "").strip()
    nueva_password = datos.nueva_password or ""

    if not email or len(codigo) != 6 or not codigo.isdigit():
        raise error_generico
    if not nueva_password or len(nueva_password.encode("utf-8")) > 72:
        raise HTTPException(
            status_code=400,
            detail="La contraseña debe tener entre 1 y 72 caracteres.",
        )

    usuario = db.query(Usuario).filter(func.lower(Usuario.email) == email).first()
    if not usuario or not usuario.activo:
        raise error_generico

    ahora = datetime.utcnow()
    registro = (
        db.query(PasswordResetCode)
        .filter(
            PasswordResetCode.usuario_id == usuario.id,
            PasswordResetCode.usado.is_(False),
        )
        .order_by(PasswordResetCode.creado_en.desc())
        .first()
    )

    if not registro or registro.expira_en < ahora:
        raise error_generico

    if registro.intentos >= _MAX_INTENTOS_CODIGO:
        registro.usado = True
        db.commit()
        raise error_generico

    if not hmac.compare_digest(registro.codigo_hash, _hash_codigo(codigo)):
        registro.intentos += 1
        if registro.intentos >= _MAX_INTENTOS_CODIGO:
            registro.usado = True
        db.commit()
        raise error_generico

    try:
        usuario.password_hash = hash_password(nueva_password)
    except ValueError:
        raise HTTPException(
            status_code=400,
            detail="La contraseña debe tener entre 1 y 72 caracteres.",
        )
    registro.usado = True
    db.query(PasswordResetCode).filter(
        PasswordResetCode.usuario_id == usuario.id,
        PasswordResetCode.usado.is_(False),
    ).update({"usado": True})
    db.commit()

    return {
        "status": "success",
        "mensaje": "Contraseña actualizada. Ya puedes iniciar sesión.",
    }
