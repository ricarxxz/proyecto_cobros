"""Fecha y hora de Colombia (UTC-5, sin horario de verano).

El servidor de producción suele correr en UTC, así que ``date.today()`` puede
devolver el día siguiente cuando en Colombia todavía es de noche. Estas
utilidades fijan la zona para toda la lógica de "hoy".
"""
from datetime import date, datetime, timedelta, timezone

ZONA_COLOMBIA = timezone(timedelta(hours=-5), name="America/Bogota")


def ahora_colombia() -> datetime:
    """Ahora en hora de Colombia, con zona horaria."""
    return datetime.now(timezone.utc).astimezone(ZONA_COLOMBIA)


def hoy_colombia() -> date:
    """Fecha actual en Colombia."""
    return ahora_colombia().date()
