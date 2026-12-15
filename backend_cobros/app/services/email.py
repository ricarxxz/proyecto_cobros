"""Envío de correos transaccionales por SMTP (Brevo)."""
import logging
from datetime import datetime
from email.message import EmailMessage
from email.utils import formataddr
from functools import lru_cache
from html import escape
from pathlib import Path
from smtplib import SMTP, SMTP_SSL
from string import Template

from app.core.config import (
    BREVO_SMTP_HOST,
    BREVO_SMTP_PASSWORD,
    BREVO_SMTP_PORT,
    BREVO_SMTP_USER,
    EMAIL_FROM,
    EMAIL_FROM_NAME,
)

logger = logging.getLogger(__name__)

_TEMPLATE_PATH = Path(__file__).resolve().parent.parent / "templates" / "password_reset.html"


class EmailConfigurationError(RuntimeError):
    """Se lanza cuando faltan credenciales SMTP en el entorno."""


@lru_cache(maxsize=1)
def _plantilla_recuperacion() -> Template:
    return Template(_TEMPLATE_PATH.read_text(encoding="utf-8"))


def render_password_reset(nombre: str, codigo: str, minutos: int) -> str:
    """Devuelve el HTML del correo con los datos ya escapados."""
    return _plantilla_recuperacion().safe_substitute(
        nombre=escape(nombre or "usuario"),
        codigo=escape(str(codigo)),
        minutos=str(minutos),
        app_name=escape(EMAIL_FROM_NAME),
        anio=str(datetime.now().year),
    )


def _texto_plano(nombre: str, codigo: str, minutos: int) -> str:
    return (
        f"Hola {nombre or 'usuario'},\n\n"
        "Recibimos una solicitud para restablecer la contraseña de tu cuenta.\n\n"
        f"Tu código de verificación es: {codigo}\n"
        f"Vence en {minutos} minutos.\n\n"
        "Si no solicitaste este cambio, ignora este correo: tu contraseña no cambiará.\n\n"
        "Por seguridad, nunca compartas este código con nadie.\n\n"
        f"{EMAIL_FROM_NAME} - Correo automático, no responder.\n"
    )


def enviar_correo(destino: str, asunto: str, texto: str, html: str | None = None) -> None:
    """Envía un correo por Brevo SMTP. Lanza excepción si falla."""
    if not BREVO_SMTP_USER or not BREVO_SMTP_PASSWORD or not EMAIL_FROM:
        raise EmailConfigurationError(
            "Faltan BREVO_SMTP_USER, BREVO_SMTP_PASSWORD o EMAIL_FROM en el entorno."
        )

    mensaje = EmailMessage()
    mensaje["From"] = formataddr((EMAIL_FROM_NAME, EMAIL_FROM))
    mensaje["To"] = destino
    mensaje["Subject"] = asunto
    mensaje.set_content(texto)
    if html:
        mensaje.add_alternative(html, subtype="html")

    if BREVO_SMTP_PORT == 465:
        with SMTP_SSL(BREVO_SMTP_HOST, BREVO_SMTP_PORT, timeout=15) as smtp:
            smtp.login(BREVO_SMTP_USER, BREVO_SMTP_PASSWORD)
            smtp.send_message(mensaje)
    else:
        with SMTP(BREVO_SMTP_HOST, BREVO_SMTP_PORT, timeout=15) as smtp:
            smtp.ehlo()
            smtp.starttls()
            smtp.ehlo()
            smtp.login(BREVO_SMTP_USER, BREVO_SMTP_PASSWORD)
            smtp.send_message(mensaje)

    logger.info("Correo enviado a %s con asunto %r", destino, asunto)


def enviar_codigo_recuperacion(
    destino: str,
    nombre: str,
    codigo: str,
    minutos: int,
) -> None:
    """Envía el correo de recuperación con la plantilla HTML del proyecto."""
    enviar_correo(
        destino=destino,
        asunto="Tu código para restablecer la contraseña",
        texto=_texto_plano(nombre, codigo, minutos),
        html=render_password_reset(nombre, codigo, minutos),
    )
