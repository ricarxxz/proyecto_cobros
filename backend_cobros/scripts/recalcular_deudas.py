"""Repara la deuda de los préstamos a partir del estado real de sus cuotas.

El bug original: al registrar un pago, el recálculo de `deuda_restante` usaba
un `SUM` sobre la base de datos con la sesión en `autoflush=False`, por lo que
leía el estado anterior al pago. Como resultado, un préstamo totalmente pagado
seguía apareciendo con deuda y como activo.

Este script recalcula cada préstamo desde sus cuotas y, si se indica, corrige
además las cuotas que quedaron huérfanas (préstamos marcados como pagados pero
con cuotas sin pagar, normalmente por una renovación o refinanciación).

Uso:
    python scripts/recalcular_deudas.py            # solo muestra el dry-run
    python scripts/recalcular_deudas.py --aplicar  # escribe los cambios
"""
import argparse
import os
import sys
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BASE_DIR))

from dotenv import load_dotenv  # noqa: E402

load_dotenv(BASE_DIR / ".env")

from app.core.database import SessionLocal  # noqa: E402
from app.core.prestamos import cerrar_cuotas_pendientes, recalcular_deuda_prestamo  # noqa: E402
from app.models import Cuota, Prestamo  # noqa: E402


def revisar_prestamos(db) -> list[dict]:
    """Calcula el estado correcto de cada préstamo y devuelve los cambios."""
    cambios = []

    for prestamo in db.query(Prestamo).order_by(Prestamo.id).all():
        cuotas = db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()
        if not cuotas:
            continue

        # Estado ANTES de tocar nada, para poder mostrar el diff.
        deuda_anterior = round(prestamo.deuda_restante or 0.0, 2)
        pagado_anterior = bool(prestamo.pagado)

        # Préstamo marcado como pagado pero con cuotas sin pagar: pasa en
        # renovaciones y cancelaciones. Sus cuotas quedan saldadas.
        huerfanas = [c for c in cuotas if not c.pagada]
        cerrar = bool(prestamo.pagado and huerfanas)

        if cerrar:
            cerrar_cuotas_pendientes(db, prestamo)

        nueva_deuda = recalcular_deuda_prestamo(db, prestamo)

        if (
            abs(nueva_deuda - deuda_anterior) > 0.01
            or pagado_anterior != (nueva_deuda <= 0)
            or cerrar
        ):
            cambios.append(
                {
                    "prestamo_id": prestamo.id,
                    "cliente_id": prestamo.cliente_id,
                    "deuda_anterior": deuda_anterior,
                    "deuda_nueva": nueva_deuda,
                    "pagado_anterior": pagado_anterior,
                    "cuotas_cerradas": len(huerfanas) if cerrar else 0,
                }
            )

    return cambios


def main() -> int:
    parser = argparse.ArgumentParser(description="Repara la deuda de los préstamos")
    parser.add_argument(
        "--aplicar",
        action="store_true",
        help="Escribe los cambios. Sin esta opción solo muestra el dry-run.",
    )
    args = parser.parse_args()

    db = SessionLocal()
    try:
        cambios = revisar_prestamos(db)

        if not cambios:
            print("No hay nada que reparar: todos los préstamos son consistentes.")
            return 0

        print(f"{'prestamo':>9} {'cliente':>8} {'deuda_antes':>16} {'deuda_ahora':>16} "
              f"{'cerradas':>9} estado")
        for c in cambios:
            estado = "cerrado" if c["cuotas_cerradas"] else (
                "pagado" if c["deuda_nueva"] <= 0 else "activo"
            )
            print(
                f"{c['prestamo_id']:>9} {c['cliente_id']:>8} {c['deuda_anterior']:>16,.2f} "
                f"{c['deuda_nueva']:>16,.2f} {c['cuotas_cerradas']:>9} {estado}"
            )

        print(f"\nTotal de préstamos a corregir: {len(cambios)}")

        if not args.aplicar:
            print("Dry-run: no se escribió nada. Usa --aplicar para guardar los cambios.")
            db.rollback()
            return 0

        db.commit()
        print("Cambios guardados.")
        return 0
    except Exception as error:
        db.rollback()
        print(f"Error: {error}")
        return 1
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
