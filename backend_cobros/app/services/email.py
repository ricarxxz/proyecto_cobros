"""Envío de correos transaccionales (Brevo por API HTTPS o por SMTP)."""
import json
import logging
from datetime import datetime
from email.message import EmailMessage
from email.utils import formataddr
from functools import lru_cache
from html import escape
from pathlib import Path
from smtplib import SMTP, SMTP_SSL
from string import Template
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from app.core.config import (
    BREVO_API_KEY,
    BREVO_API_URL,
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


def _enviar_por_api(destino: str, asunto: str, texto: str, html: str | None) -> None:
    """Envía el correo con la API HTTPS de Brevo (puerto 443)."""
    payload = {
        "sender": {"name": EMAIL_FROM_NAME, "email": EMAIL_FROM},
        "to": [{"email": destino}],
        "subject": asunto,
        "text": texto,
    }
    if html:
        payload["html"] = html

    peticion = Request(
        BREVO_API_URL,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "api-key": BREVO_API_KEY,
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )

    try:
        with urlopen(peticion, timeout=20) as respuesta:
            cuerpo = respuesta.read().decode("utf-8", errors="replace")
    except HTTPError as error:
        detalle = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(
            f"Brevo API respondió {error.code}: {detalle[:300]}"
        ) from error
    except URLError as error:
        raise RuntimeError(f"No se pudo conectar con la API de Brevo: {error}") from error

    logger.info("Brevo API aceptó el correo para %s: %s", destino, cuerpo[:200])


def _enviar_por_smtp(destino: str, asunto: str, texto: str, html: str | None) -> None:
    """Envía el correo por SMTP de Brevo (puerto 587 o 465)."""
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


def enviar_correo(destino: str, asunto: str, texto: str, html: str | None = None) -> None:
    """Envía un correo. Prefiere la API HTTPS de Brevo y cae a SMTP si falla."""
    if not EMAIL_FROM:
        raise EmailConfigurationError("Falta EMAIL_FROM en el entorno.")

    if BREVO_API_KEY:
        try:
            _enviar_por_api(destino, asunto, texto, html)
            logger.info("Correo enviado a %s con asunto %r (API Brevo)", destino, asunto)
            return
        except Exception as error:
            logger.warning("Falló el envío por la API de Brevo: %s", error)
            if not (BREVO_SMTP_USER and BREVO_SMTP_PASSWORD):
                raise

    if BREVO_SMTP_USER and BREVO_SMTP_PASSWORD:
        _enviar_por_smtp(destino, asunto, texto, html)
        logger.info("Correo enviado a %s con asunto %r (SMTP)", destino, asunto)
        return

    raise EmailConfigurationError(
        "Faltan BREVO_API_KEY o las credenciales SMTP "
        "(BREVO_SMTP_USER y BREVO_SMTP_PASSWORD) en el entorno."
    )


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
