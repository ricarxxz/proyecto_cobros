"""Compatibilidad: permite `uvicorn main:app` desde backend_cobros."""
from app.main import app

__all__ = ["app"]
