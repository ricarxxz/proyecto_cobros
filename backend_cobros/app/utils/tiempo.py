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


def rango_utc_del_dia(dia: date) -> tuple[datetime, datetime]:
    """Inicio y fin de un día colombiano expresados como datetime naive UTC.

    Los campos `fecha_prestamo`, `fecha_pago` y similares se guardan como UTC
    naive (`datetime.utcnow()`). En Colombia (UTC-5), un día va desde las
    05:00:00 UTC hasta las 04:59:59.999999 UTC del día siguiente.
    """
    inicio_cot = datetime.combine(dia, datetime.min.time(), tzinfo=ZONA_COLOMBIA)
    fin_cot = datetime.combine(dia, datetime.max.time(), tzinfo=ZONA_COLOMBIA)
    inicio_utc = inicio_cot.astimezone(timezone.utc).replace(tzinfo=None)
    fin_utc = fin_cot.astimezone(timezone.utc).replace(tzinfo=None)
    return inicio_utc, fin_utc
