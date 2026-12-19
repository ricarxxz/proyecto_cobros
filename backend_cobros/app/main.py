"""Punto de entrada de la aplicación FastAPI."""
import logging

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import (
    BREVO_API_KEY,
    BREVO_SMTP_PASSWORD,
    BREVO_SMTP_USER,
    CORS_ORIGINS,
    EMAIL_FROM,
)
from app.core.database import init_db
from app.routers import (
    admin_clientes,
    admin_usuarios,
    auth,
    caja,
    clientes,
    cobros,
    desarrollador,
    prestamos,
    reportes,
    rutas,
)

_ROUTERS = (
    auth,
    admin_usuarios,
    admin_clientes,
    clientes,
    prestamos,
    desarrollador,
    cobros,
    caja,
    reportes,
    rutas,
)


logger = logging.getLogger(__name__)


def create_app() -> FastAPI:
    init_db()

    if not (BREVO_API_KEY or (BREVO_SMTP_USER and BREVO_SMTP_PASSWORD)) or not EMAIL_FROM:
        logger.warning(
            "Correo no configurado: falta BREVO_API_KEY (recomendado en Render) "
            "o BREVO_SMTP_USER/BREVO_SMTP_PASSWORD, y EMAIL_FROM. "
            "La recuperación de contraseña no podrá enviar correos."
        )

    api = FastAPI(
        title="Sistema de Cobros",
        version="1.0",
        docs_url="/docs",
        redoc_url="/redoc",
        openapi_url="/openapi.json",
    )

    api.add_middleware(
        CORSMiddleware,
        allow_origins=CORS_ORIGINS,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    for module in _ROUTERS:
        api.include_router(module.router)

    import os
    from fastapi.staticfiles import StaticFiles
    os.makedirs("uploads/avatars", exist_ok=True)
    api.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")

    @api.get("/")
    @api.head("/")
    def inicio():
        return {"mensaje": "Servidor de Cobros Activo", "version": "1.0.2"}

    @api.get("/ping")
    @api.head("/ping")
    def ping():
        """Keep-alive: endpoint vacio para un cron que evita que Render apague el servicio.

        Render apaga las instancias gratuitas tras unos minutos sin tráfico.
        Llamar a este endpoint cada 10 minutos con un cron externo (por ejemplo
        cron-job.org) mantiene el servicio encendido.
        """
        return {"status": "ok"}

    return api


app = create_app()
