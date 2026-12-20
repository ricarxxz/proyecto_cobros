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

    import json
    import os
    from fastapi import File, Form, HTTPException, Request, UploadFile
    from fastapi.staticfiles import StaticFiles
    os.makedirs("uploads/avatars", exist_ok=True)
    os.makedirs("uploads/apk", exist_ok=True)
    api.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")

    @api.get("/api/app/version")
    def obtener_version_app():
        import re
        import urllib.request

        repo = os.getenv("GITHUB_REPO", "ricarxxz/proyecto_cobros")
        url = f"https://api.github.com/repos/{repo}/releases/latest"
        req = urllib.request.Request(
            url,
            headers={"Accept": "application/vnd.github+json", "User-Agent": "proyecto-cobros"},
        )
        try:
            with urllib.request.urlopen(req, timeout=8) as resp:
                data = json.loads(resp.read().decode("utf-8"))
        except Exception:
            return {"version_code": 0, "version_name": "0.0.0", "apk_url": "", "notas": ""}

        tag = data.get("tag_name", "")
        m = re.match(r"^v?(\d+\.\d+\.\d+)\+(\d+)$", tag)
        if not m:
            return {"version_code": 0, "version_name": "0.0.0", "apk_url": "", "notas": ""}

        version_name = m.group(1)
        version_code = int(m.group(2))
        apk_url = ""
        for asset in data.get("assets", []):
            if str(asset.get("name", "")).endswith(".apk"):
                apk_url = asset.get("browser_download_url", "")
                break

        return {
            "version_code": version_code,
            "version_name": version_name,
            "apk_url": apk_url,
            "notas": data.get("body") or "",
        }

    @api.post("/api/app/subir-apk")
    def subir_apk(
        request: Request,
        version_code: int = Form(...),
        version_name: str = Form(...),
        notas: str = Form(""),
        clave: str = Form(""),
        archivo: UploadFile = File(...),
    ):
        deploy_key = os.getenv("APK_DEPLOY_KEY", "cobros_deploy_2026")
        if clave != deploy_key:
            raise HTTPException(status_code=403, detail="Clave de despliegue inválida")
        os.makedirs("uploads/apk", exist_ok=True)
        ruta_apk = os.path.join("uploads", "apk", "app-release.apk")
        with open(ruta_apk, "wb") as f:
            f.write(archivo.file.read())
        base = str(request.base_url).rstrip("/")
        info = {
            "version_code": version_code,
            "version_name": version_name,
            "apk_url": f"{base}/uploads/apk/app-release.apk",
            "notas": notas,
        }
        with open(os.path.join("uploads", "apk", "version.json"), "w", encoding="utf-8") as f:
            json.dump(info, f, ensure_ascii=False, indent=2)
        return {"status": "success", **info}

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
