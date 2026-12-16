"""columnas de rutas y campos nuevos

Revision ID: 65ae26f5b3c5
Revises: e5f4ebcc942f
Create Date: 2026-12-15 19:28:54.197012

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = '65ae26f5b3c5'
down_revision: Union[str, Sequence[str], None] = 'e5f4ebcc942f'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Upgrade schema."""
    # --- Columnas nuevas ---
    op.execute("ALTER TABLE usuarios ADD COLUMN IF NOT EXISTS telefono VARCHAR")
    op.execute("ALTER TABLE usuarios ADD COLUMN IF NOT EXISTS avatar_url VARCHAR")

    op.execute("ALTER TABLE clientes ADD COLUMN IF NOT EXISTS direccion VARCHAR")
    op.execute("ALTER TABLE clientes ADD COLUMN IF NOT EXISTS barrio VARCHAR")
    op.execute("ALTER TABLE clientes ADD COLUMN IF NOT EXISTS notas VARCHAR")
    op.execute("ALTER TABLE clientes ADD COLUMN IF NOT EXISTS frecuencia VARCHAR")
    op.execute("ALTER TABLE clientes ADD COLUMN IF NOT EXISTS ruta VARCHAR")

    op.execute("ALTER TABLE prestamos ADD COLUMN IF NOT EXISTS ruta VARCHAR")

    op.execute("ALTER TABLE cuotas ADD COLUMN IF NOT EXISTS estado VARCHAR")

    op.execute("ALTER TABLE pagos_cuota ADD COLUMN IF NOT EXISTS tipo VARCHAR")
    op.execute("ALTER TABLE pagos_cuota ADD COLUMN IF NOT EXISTS cartulina DOUBLE PRECISION")
    op.execute("ALTER TABLE pagos_cuota ADD COLUMN IF NOT EXISTS nota VARCHAR")

    op.execute("ALTER TABLE gastos_dia ADD COLUMN IF NOT EXISTS categoria VARCHAR")
    op.execute("ALTER TABLE gastos_dia ADD COLUMN IF NOT EXISTS ruta VARCHAR")

    op.execute("ALTER TABLE cierres_dia ADD COLUMN IF NOT EXISTS ruta VARCHAR")
    op.execute("ALTER TABLE cierres_dia ADD COLUMN IF NOT EXISTS base_total DOUBLE PRECISION")
    op.execute("ALTER TABLE cierres_dia ADD COLUMN IF NOT EXISTS base_final DOUBLE PRECISION")
    op.execute("ALTER TABLE cierres_dia ADD COLUMN IF NOT EXISTS prestamos_total DOUBLE PRECISION")
    op.execute("ALTER TABLE cierres_dia ADD COLUMN IF NOT EXISTS nota VARCHAR")

    # --- Tablas nuevas ---
    # Ya existen en produccion (las creo create_all al arrancar), por eso IF NOT EXISTS.
    op.execute("""
        CREATE TABLE IF NOT EXISTS rutas_cobro (
            id SERIAL PRIMARY KEY,
            clave VARCHAR UNIQUE,
            nombre VARCHAR,
            valor_base DOUBLE PRECISION,
            abierto BOOLEAN,
            abierto_at TIMESTAMP WITHOUT TIME ZONE,
            trabajador_id INTEGER,
            orden INTEGER
        )
    """)
    op.execute("CREATE INDEX IF NOT EXISTS ix_rutas_cobro_id ON rutas_cobro (id)")
    op.execute("CREATE INDEX IF NOT EXISTS ix_rutas_cobro_clave ON rutas_cobro (clave)")

    op.execute("""
        CREATE TABLE IF NOT EXISTS aperturas_ruta (
            id SERIAL PRIMARY KEY,
            ruta VARCHAR,
            fecha DATE,
            trabajador_id INTEGER,
            valor_base DOUBLE PRECISION,
            abierta_at TIMESTAMP WITHOUT TIME ZONE,
            cerrada_at TIMESTAMP WITHOUT TIME ZONE,
            cerrada BOOLEAN
        )
    """)
    op.execute("CREATE INDEX IF NOT EXISTS ix_aperturas_ruta_id ON aperturas_ruta (id)")
    op.execute("CREATE INDEX IF NOT EXISTS ix_aperturas_ruta_ruta ON aperturas_ruta (ruta)")
    op.execute("CREATE INDEX IF NOT EXISTS ix_aperturas_ruta_fecha ON aperturas_ruta (fecha)")

    op.execute("""
        CREATE TABLE IF NOT EXISTS intereses_mora (
            id SERIAL PRIMARY KEY,
            prestamo_id INTEGER,
            cliente_id INTEGER,
            porcentaje DOUBLE PRECISION,
            deuda_anterior DOUBLE PRECISION,
            monto_interes DOUBLE PRECISION,
            deuda_nueva DOUBLE PRECISION,
            numero_cuotas INTEGER,
            frecuencia VARCHAR,
            dia_semana VARCHAR,
            fecha_inicio DATE,
            usuario_id INTEGER,
            fecha_creacion TIMESTAMP WITHOUT TIME ZONE
        )
    """)
    op.execute("CREATE INDEX IF NOT EXISTS ix_intereses_mora_id ON intereses_mora (id)")
    op.execute("CREATE INDEX IF NOT EXISTS ix_intereses_mora_prestamo_id ON intereses_mora (prestamo_id)")
    op.execute("CREATE INDEX IF NOT EXISTS ix_intereses_mora_cliente_id ON intereses_mora (cliente_id)")

    # --- Backfill (los defaults de los modelos son de Python, no del servidor) ---
    op.execute("UPDATE cuotas SET estado = 'vigente' WHERE estado IS NULL")
    op.execute("UPDATE clientes SET frecuencia = 'semanal' WHERE frecuencia IS NULL")
    op.execute("UPDATE pagos_cuota SET tipo = 'cuota' WHERE tipo IS NULL")
    op.execute("UPDATE pagos_cuota SET cartulina = 0 WHERE cartulina IS NULL")
    op.execute("UPDATE clientes SET ruta = lower(dia_cobro) WHERE ruta IS NULL")
    op.execute(
        "UPDATE prestamos p SET ruta = c.ruta FROM clientes c "
        "WHERE c.id = p.cliente_id AND p.ruta IS NULL"
    )

    # --- Seed de las 10 rutas del sistema ---
    op.execute("""
        INSERT INTO rutas_cobro (clave, nombre, valor_base, abierto, orden) VALUES
            ('lunes','Lunes',0,false,0),
            ('martes','Martes',0,false,1),
            ('miercoles','Miércoles',0,false,2),
            ('jueves','Jueves',0,false,3),
            ('viernes','Viernes',0,false,4),
            ('sabado','Sábado',0,false,5),
            ('domingo','Domingo',0,false,6),
            ('diarios','Diarios',0,false,7),
            ('quincenales','Quincenales',0,false,8),
            ('mensuales','Mensuales',0,false,9)
        ON CONFLICT (clave) DO NOTHING
    """)


def downgrade() -> None:
    """Downgrade schema."""
    op.execute(
        "DELETE FROM rutas_cobro WHERE clave IN "
        "('lunes','martes','miercoles','jueves','viernes','sabado','domingo',"
        "'diarios','quincenales','mensuales')"
    )
    for tabla, columnas in {
        "usuarios": ["telefono", "avatar_url"],
        "clientes": ["direccion", "barrio", "notas", "frecuencia", "ruta"],
        "prestamos": ["ruta"],
        "cuotas": ["estado"],
        "pagos_cuota": ["tipo", "cartulina", "nota"],
        "gastos_dia": ["categoria", "ruta"],
        "cierres_dia": ["ruta", "base_total", "base_final", "prestamos_total", "nota"],
    }.items():
        for columna in columnas:
            op.execute(f"ALTER TABLE {tabla} DROP COLUMN IF EXISTS {columna}")
    op.execute("DROP TABLE IF EXISTS intereses_mora")
    op.execute("DROP TABLE IF EXISTS aperturas_ruta")
    op.execute("DROP TABLE IF EXISTS rutas_cobro")