"""Punto de entrada de la aplicación FastAPI."""
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.core.config import CORS_ORIGINS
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
)


def create_app() -> FastAPI:
    init_db()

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

    @api.get("/")
    @api.head("/")
    def inicio():
        return {"mensaje": "Servidor de Cobros Activo", "version": "1.0.2"}

    return api


app = create_app()
