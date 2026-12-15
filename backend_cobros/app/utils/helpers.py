"""Funciones auxiliares de cálculo."""
import math
from datetime import date, timedelta

from app.models import FrecuenciaCuota


def calcular_cartulina(monto: float) -> float:
    return math.ceil((monto / 100000) * 5000 / 1000) * 1000


def calcular_fecha_vencimiento(
    fecha_inicio: date, numero_cuota: int, frecuencia: FrecuenciaCuota
) -> date:
    if frecuencia == FrecuenciaCuota.SEMANAL:
        return fecha_inicio + timedelta(weeks=numero_cuota)
    if frecuencia == FrecuenciaCuota.QUINCENAL:
        return fecha_inicio + timedelta(days=15 * numero_cuota)
    return fecha_inicio + timedelta(days=30 * numero_cuota)


def _coerce_bool(value):
    if value is None:
        return None
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in {"true", "1", "si", "sí", "yes", "y"}:
            return True
        if lowered in {"false", "0", "no", "n"}:
            return False
    return bool(value)
