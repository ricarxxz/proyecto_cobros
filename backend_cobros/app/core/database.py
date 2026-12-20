"""Conexión a la base de datos y sesión de SQLAlchemy."""
from sqlalchemy import create_engine, text
from sqlalchemy.orm import declarative_base, sessionmaker

from app.core.config import DATABASE_URL

engine = create_engine(
    DATABASE_URL,
    connect_args={"check_same_thread": False} if "sqlite" in DATABASE_URL else {},
    pool_pre_ping=True,
    pool_recycle=300,
)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
Base = declarative_base()


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def init_db() -> None:
    """Crea las tablas y aplica migraciones ligeras idempotentes."""
    from app import models  # noqa: F401  (registra los modelos en Base)

    Base.metadata.create_all(bind=engine)

    statements = [
        "ALTER TABLE usuarios ADD COLUMN IF NOT EXISTS creado_por INTEGER",
        "ALTER TABLE clientes ADD COLUMN IF NOT EXISTS orden INTEGER DEFAULT 0",
        "ALTER TABLE prestamos ADD COLUMN IF NOT EXISTS frecuencia VARCHAR DEFAULT 'semanal'",
    ]
    with engine.connect() as conn:
        for statement in statements:
            try:
                conn.execute(text(statement))
                conn.commit()
            except Exception:
                conn.rollback()

        for rol in ("administrador", "trabajador", "desarrollador"):
            try:
                conn.execute(
                    text(f"UPDATE usuarios SET rol = '{rol}' WHERE LOWER(rol) = '{rol}'")
                )
                conn.commit()
            except Exception:
                conn.rollback()
