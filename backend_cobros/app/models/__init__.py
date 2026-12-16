"""Modelos de base de datos y enums del dominio."""
import enum
from datetime import date, datetime

from sqlalchemy import Boolean, Column, Date, DateTime, Float, Integer, String

from app.core.database import Base
from app.utils.tiempo import hoy_colombia


class RolUsuario(str, enum.Enum):
    ADMINISTRADOR = "administrador"
    TRABAJADOR = "trabajador"
    DESARROLLADOR = "desarrollador"


class FrecuenciaCuota(str, enum.Enum):
    DIARIO = "diario"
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
    telefono = Column(String, nullable=True)
    avatar_url = Column(String, nullable=True)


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
    direccion = Column(String, nullable=True)
    barrio = Column(String, nullable=True)
    notas = Column(String, nullable=True)
    frecuencia = Column(String, default="semanal")
    ruta = Column(String, nullable=True)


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
    ruta = Column(String, nullable=True)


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
    # "vigente" = cuota normal. "sustituida" = fue reemplazada por un recálculo
    # de interés (o cancelada por una renovación) y ya no cuenta como deuda.
    estado = Column(String, default="vigente")


class PagoCuota(Base):
    __tablename__ = "pagos_cuota"
    id = Column(Integer, primary_key=True, index=True)
    cuota_id = Column(Integer, index=True)
    prestamo_id = Column(Integer, index=True)
    cantidad_pagada = Column(Float)
    fecha_pago = Column(DateTime, default=datetime.utcnow)
    usuario_id = Column(Integer)
    tipo = Column(String, default="cuota")
    cartulina = Column(Float, default=0.0)
    nota = Column(String, nullable=True)


class InteresMora(Base):
    """Aplicación de interés de mora sobre un préstamo.

    Se guarda cada vez que se recalcula la deuda de un préstamo: sirve como
    historial auditable de cuánto interés se cobró, cuándo y con qué plan de
    pago se reemplazaron las cuotas.
    """

    __tablename__ = "intereses_mora"
    id = Column(Integer, primary_key=True, index=True)
    prestamo_id = Column(Integer, index=True)
    cliente_id = Column(Integer, index=True)
    porcentaje = Column(Float)
    deuda_anterior = Column(Float)
    monto_interes = Column(Float)
    deuda_nueva = Column(Float)
    numero_cuotas = Column(Integer)
    frecuencia = Column(String)
    dia_semana = Column(String)
    fecha_inicio = Column(Date)
    usuario_id = Column(Integer)
    fecha_creacion = Column(DateTime, default=datetime.utcnow)


class IngresoDia(Base):
    __tablename__ = "ingresos_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    fecha = Column(Date, default=hoy_colombia)
    ingreso_cuotas = Column(Float, default=0.0)
    ingreso_cartulinas = Column(Float, default=0.0)
    total_ingresos = Column(Float, default=0.0)


class GastoDia(Base):
    __tablename__ = "gastos_dia"
    id = Column(Integer, primary_key=True, index=True)
    usuario_id = Column(Integer, index=True)
    fecha = Column(Date, default=hoy_colombia)
    concepto = Column(String)
    valor = Column(Float)
    fecha_registro = Column(DateTime, default=datetime.utcnow)
    categoria = Column(String, nullable=True)
    ruta = Column(String, nullable=True)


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
    ruta = Column(String, nullable=True)
    base_total = Column(Float, nullable=True)
    base_final = Column(Float, nullable=True)
    prestamos_total = Column(Float, nullable=True)
    nota = Column(String, nullable=True)


class RutaCobro(Base):
    """Ruta de cobro: un día de la semana o un flujo (diario/mensual/quincenal)."""

    __tablename__ = "rutas_cobro"
    id = Column(Integer, primary_key=True, index=True)
    clave = Column(String, unique=True, index=True)
    nombre = Column(String)
    valor_base = Column(Float, default=0.0)
    abierto = Column(Boolean, default=False)
    abierto_at = Column(DateTime, nullable=True)
    trabajador_id = Column(Integer, nullable=True)
    orden = Column(Integer, default=0)


class AperturaRuta(Base):
    """Apertura de una ruta en una fecha concreta (la base del día)."""

    __tablename__ = "aperturas_ruta"
    id = Column(Integer, primary_key=True, index=True)
    ruta = Column(String, index=True)
    fecha = Column(Date, index=True)
    trabajador_id = Column(Integer, nullable=True)
    valor_base = Column(Float, default=0.0)
    abierta_at = Column(DateTime, default=datetime.utcnow)
    cerrada_at = Column(DateTime, nullable=True)
    cerrada = Column(Boolean, default=False)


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
