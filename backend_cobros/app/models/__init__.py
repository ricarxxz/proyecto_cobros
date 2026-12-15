"""Modelos de base de datos y enums del dominio."""
import enum
from datetime import date, datetime

from sqlalchemy import Boolean, Column, Date, DateTime, Float, Integer, String

from app.core.database import Base


class RolUsuario(str, enum.Enum):
    ADMINISTRADOR = "administrador"
    TRABAJADOR = "trabajador"
    DESARROLLADOR = "desarrollador"


class FrecuenciaCuota(str, enum.Enum):
    SEMANAL = "semanal"
    QUINCENAL = "quincenal"
    MENSUAL = "mensual"


class Usuario(Base):
    __tablename__ = "usuarios"
    id = Column(Integer, primary_key=True, index=True)
    nombre = Column(String, index=True)
    email = Column(String, unique=True, index=True)
    password_hash = Column(String)
    rol = Column(String, default=RolUsuario.TRABAJADOR.value)
    activo = Column(Boolean, default=True)
    fecha_creacion = Column(DateTime, default=datetime.utcnow)
    creado_por = Column(Integer, nullable=True)


class PasswordResetCode(Base):
    __tablename__ = "password_reset_codes"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    codigo_hash = Column(String)
    expira_en = Column(DateTime)
    usado = Column(Boolean, default=False)
    intentos = Column(Integer, default=0)
    creado_en = Column(DateTime, default=datetime.utcnow)


class Cliente(Base):
    __tablename__ = "clientes"
    id = Column(Integer, primary_key=True, index=True)
    nombres = Column(String)
    cedula = Column(String, unique=True, index=True)
    telefono = Column(String)
    usuario_id = Column(Integer)
    trabajador_id = Column(Integer, nullable=True)
    fecha_creacion = Column(DateTime, default=datetime.utcnow)
    activo = Column(Boolean, default=True)
    dia_cobro = Column(String, default="lunes")
    orden = Column(Integer, default=0)


class TrabajadorDia(Base):
    __tablename__ = "trabajadores_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    dia = Column(String)


class Prestamo(Base):
    __tablename__ = "prestamos"
    id = Column(Integer, primary_key=True, index=True)
    cliente_id = Column(Integer, index=True)
    usuario_id = Column(Integer)
    monto_prestado = Column(Float)
    total_deuda = Column(Float)
    deuda_restante = Column(Float)
    interes_porcentaje = Column(Float, default=20.0)
    valor_cartulina = Column(Float)
    fecha_prestamo = Column(DateTime, default=datetime.utcnow)
    pagado = Column(Boolean, default=False)
    fecha_finalizacion = Column(DateTime, nullable=True)
    frecuencia = Column(String, default="semanal")


class Cuota(Base):
    __tablename__ = "cuotas"
    id = Column(Integer, primary_key=True, index=True)
    prestamo_id = Column(Integer, index=True)
    numero_cuota = Column(Integer)
    valor_cuota = Column(Float)
    fecha_vencimiento = Column(Date)
    pagada = Column(Boolean, default=False)
    valor_pagado = Column(Float, default=0.0)
    valor_pendiente = Column(Float)
    atrasada = Column(Boolean, default=False)
    fecha_creacion = Column(DateTime, default=datetime.utcnow)


class PagoCuota(Base):
    __tablename__ = "pagos_cuota"
    id = Column(Integer, primary_key=True, index=True)
    cuota_id = Column(Integer, index=True)
    prestamo_id = Column(Integer, index=True)
    cantidad_pagada = Column(Float)
    fecha_pago = Column(DateTime, default=datetime.utcnow)
    usuario_id = Column(Integer)


class IngresoDia(Base):
    __tablename__ = "ingresos_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    fecha = Column(Date, default=date.today)
    ingreso_cuotas = Column(Float, default=0.0)
    ingreso_cartulinas = Column(Float, default=0.0)
    total_ingresos = Column(Float, default=0.0)


class GastoDia(Base):
    __tablename__ = "gastos_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    fecha = Column(Date, default=date.today)
    concepto = Column(String)
    valor = Column(Float)
    fecha_registro = Column(DateTime, default=datetime.utcnow)


class CierreDia(Base):
    __tablename__ = "cierres_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    fecha_cierre = Column(Date, index=True)
    total_cuotas_pagadas = Column(Float)
    total_cartulinas = Column(Float)
    total_gastos = Column(Float)
    saldo_neto = Column(Float)
    fecha_creacion = Column(DateTime, default=datetime.utcnow)
    cerrado = Column(Boolean, default=True)


class DiasRegistro(Base):
    __tablename__ = "dias_registro"
    id = Column(Integer, primary_key=True, index=True)
    dia = Column(String, unique=True, index=True)


class AdminDiaRegistro(Base):
    __tablename__ = "admin_dias_registro"
    id = Column(Integer, primary_key=True, index=True)
    admin_id = Column(Integer, index=True)
    dia = Column(String)


class SolicitudRegistro(Base):
    __tablename__ = "solicitudes_registro"
    id = Column(Integer, primary_key=True, index=True)
    nombres = Column(String)
    email = Column(String, unique=True)
    password_hash = Column(String)
    mensaje = Column(String, default="")
    estado = Column(String, default="pendiente")
    fecha_solicitud = Column(DateTime, default=datetime.utcnow)
