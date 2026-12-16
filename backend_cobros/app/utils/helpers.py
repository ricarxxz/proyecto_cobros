"""Funciones auxiliares de cálculo."""
import math
from datetime import date, timedelta

from app.models import FrecuenciaCuota

_DIAS_SEMANA = {
    "lunes": 0,
    "martes": 1,
    "miercoles": 2,
    "miércoles": 2,
    "jueves": 3,
    "viernes": 4,
    "sabado": 5,
    "sábado": 5,
    "domingo": 6,
}

_DIAS_ETIQUETA = {
    0: "lunes",
    1: "martes",
    2: "miércoles",
    3: "jueves",
    4: "viernes",
    5: "sábado",
    6: "domingo",
}


def normalizar_dia_semana(dia: str) -> str:
    """Normaliza el nombre del día (con o sin tilde) a su forma canónica."""
    if not dia:
        return "lunes"
    clave = str(dia).strip().lower()
    if clave not in _DIAS_SEMANA:
        raise ValueError(f"Día de la semana no válido: {dia}")
    return _DIAS_ETIQUETA[_DIAS_SEMANA[clave]]


def proxima_fecha_en_dia(fecha: date, dia: str) -> date:
    """Primera fecha >= `fecha` que cae en el día de la semana indicado."""
    objetivo = _DIAS_SEMANA[normalizar_dia_semana(dia)]
    dias = (objetivo - fecha.weekday()) % 7
    return fecha + timedelta(days=dias)


def fechas_plan_pagos(
    fecha_inicio: date, numero_cuotas: int, frecuencia: FrecuenciaCuota, dia: str
) -> list[date]:
    """Fechas de vencimiento de un plan de pagos.

    La primera cuota cae en el próximo `dia` de la semana a partir de
    `fecha_inicio`; las siguientes se separan según la frecuencia.
    """
    primera = proxima_fecha_en_dia(fecha_inicio, dia)
    if frecuencia == FrecuenciaCuota.DIARIO:
        salto = timedelta(days=1)
    elif frecuencia == FrecuenciaCuota.QUINCENAL:
        salto = timedelta(days=15)
    elif frecuencia == FrecuenciaCuota.MENSUAL:
        salto = timedelta(days=30)
    else:
        salto = timedelta(weeks=1)
    return [primera + salto * i for i in range(numero_cuotas)]


def calcular_cartulina(monto: float) -> float:
    """Cartulina = 5% del capital redondeado al mil más cercano."""
    if not monto or monto <= 0:
        return 0.0
    return math.ceil((monto * 0.05) / 1000) * 1000


def ruta_por_frecuencia(frecuencia: str, dia_cobro: str) -> str:
    """Ruta del cliente según su frecuencia de cobro.

    Diario -> "diarios", Quincenal -> "quincenales", Mensual -> "mensuales" y
    Semanal -> el día de la semana indicado.
    """
    frec = (frecuencia or "semanal").strip().lower()
    if frec == "diario":
        return "diarios"
    if frec == "quincenal":
        return "quincenales"
    if frec == "mensual":
        return "mensuales"
    return (dia_cobro or "lunes").strip().lower()


def calcular_fecha_vencimiento(
    fecha_inicio: date, numero_cuota: int, frecuencia: FrecuenciaCuota
) -> date:
    if frecuencia == FrecuenciaCuota.DIARIO:
        return fecha_inicio + timedelta(days=numero_cuota)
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
