"""Esquemas Pydantic de entrada/salida."""
from datetime import date, datetime
from typing import List, Optional

from pydantic import BaseModel, field_validator

from app.models import FrecuenciaCuota, RolUsuario


def _validar_password_bcrypt(valor: str) -> str:
    if len(valor.encode("utf-8")) > 72:
        raise ValueError("La contraseña no puede superar 72 bytes.")
    return valor


class UsuarioRegistro(BaseModel):
    nombres: str
    email: str
    password: str
    rol: RolUsuario = RolUsuario.TRABAJADOR
    telefono: Optional[str] = None
    mensaje: Optional[str] = ""

    @field_validator("password")
    @classmethod
    def _password_valida(cls, valor: str) -> str:
        return _validar_password_bcrypt(valor)


class UsuarioLogin(BaseModel):
    email: str
    password: str


class ForgotPasswordRequest(BaseModel):
    email: str


class ResetPasswordRequest(BaseModel):
    email: str
    codigo: str
    nueva_password: str

    @field_validator("nueva_password")
    @classmethod
    def _password_valida(cls, valor: str) -> str:
        return _validar_password_bcrypt(valor)


class ClienteRegistro(BaseModel):
    nombres: str
    cedula: str
    telefono: str
    dia_cobro: str = "lunes"


class ClientePrestamoRegistro(BaseModel):
    nombres: str
    cedula: str
    telefono: str
    dia_cobro: str = "lunes"
    monto_prestado: float
    interes_porcentaje: float = 20.0
    numero_cuotas: int
    frecuencia: FrecuenciaCuota
    cobrar_cartulina: Optional[bool] = True
    valor_cartulina: Optional[float] = None


class ClienteResponse(BaseModel):
    id: int
    nombres: str
    cedula: str
    telefono: str
    fecha_creacion: datetime


class PrestamoRegistro(BaseModel):
    cliente_id: int
    monto_prestado: float
    interes_porcentaje: float = 20.0
    numero_cuotas: int
    frecuencia: FrecuenciaCuota
    cobrar_cartulina: Optional[bool] = True
    valor_cartulina: Optional[float] = None


class PagoCuotaRegistro(BaseModel):
    cuota_id: int
    cantidad_pagada: float


class GestionCuotaVencidaRequest(BaseModel):
    cuota_id: int
    accion: str
    nuevo_porcentaje: Optional[float] = None
    frecuencia: Optional[str] = None


class PlanInteresMora(BaseModel):
    """Datos para aplicar interés de mora y replanificar el pago."""

    prestamo_id: int
    porcentaje: float = 20.0
    numero_cuotas: int = 2
    frecuencia: str = "semanal"
    dia_semana: str = "lunes"


class ClienteRegistroRapido(BaseModel):
    """Paso 1 del registro: solo los datos del cliente (sin préstamo)."""

    nombres: str
    cedula: str
    telefono: str
    direccion: Optional[str] = None
    barrio: Optional[str] = None
    notas: Optional[str] = None
    frecuencia: str = "semanal"
    dia_cobro: str = "lunes"
    es_cliente_anterior: bool = False


class PagoCuotaRegistroV2(BaseModel):
    """Cobro de una cuota: cuota, abono o liquidación."""

    cuota_id: int
    cantidad_pagada: float
    tipo: str = "cuota"
    cartulina: float = 0.0
    nota: Optional[str] = None


class GastoDiaRegistroV2(BaseModel):
    """Gasto del día, con categoría y ruta."""

    concepto: str
    valor: float
    categoria: Optional[str] = None
    ruta: Optional[str] = None
    fecha: Optional[date] = None


class PerfilActualizacion(BaseModel):
    """Actualización del perfil del usuario."""

    nombre: Optional[str] = None
    telefono: Optional[str] = None
    avatar_url: Optional[str] = None


class CambioPasswordPropio(BaseModel):
    """Cambio de contraseña del propio usuario."""

    password_actual: str
    password_nueva: str


class GastoDiaRegistro(BaseModel):
    concepto: str
    valor: float


class CuotaAnteriorDetalle(BaseModel):
    numero_cuota: int
    valor_cuota: float
    pagada: bool = False
    valor_pagado: float = 0.0
    numero_pagos: int = 1
    fecha_vencimiento: Optional[date] = None
    fecha_pago: Optional[date] = None


class ClienteAnteriorRegistro(BaseModel):
    nombres: str
    cedula: str
    telefono: str
    dia_cobro: str = "lunes"
    monto_prestado: float
    interes_porcentaje: float = 20.0
    frecuencia: str = "semanal"
    fecha_prestamo: Optional[datetime] = None
    cuotas: List[CuotaAnteriorDetalle]
    cobrar_cartulina: Optional[bool] = True
