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


class PagoCuotaRegistro(BaseModel):
    cuota_id: int
    cantidad_pagada: float


class GestionCuotaVencidaRequest(BaseModel):
    cuota_id: int
    accion: str
    nuevo_porcentaje: Optional[float] = None
    frecuencia: Optional[str] = None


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
