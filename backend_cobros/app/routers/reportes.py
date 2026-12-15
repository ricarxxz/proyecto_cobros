from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import verificar_acceso_cliente
from app.core.database import get_db
from app.core.prestamos import deuda_pendiente, es_vigente
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()


def _cuota_vencida(cuota: Cuota, hoy: date) -> bool:
    """Una cuota está vencida si pasó su fecha y todavía no se pagó."""
    if cuota.pagada or not cuota.fecha_vencimiento:
        return False
    return cuota.fecha_vencimiento < hoy


@router.get("/api/reportes/cliente/{cliente_id}")
def reporte_cliente(cliente_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    cliente = db.query(Cliente).filter(Cliente.id == cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    verificar_acceso_cliente(db, cliente, current_user)

    # Obtener el admin_id desde el cliente
    admin_id = cliente.usuario_id
    prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == cliente_id).all()

    hoy = date.today()
    historial = []
    pendientes_por_prestamo = {}
    for prestamo in prestamos:
        cuotas = db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()
        pagos = db.query(PagoCuota).filter(PagoCuota.prestamo_id == prestamo.id).order_by(PagoCuota.fecha_pago).all()

        vigente = [c for c in cuotas if es_vigente(c)]
        pendientes = [c for c in vigente if not c.pagada]
        pendiente = round(sum((c.valor_pendiente or 0.0) for c in pendientes), 2)
        pendientes_por_prestamo[prestamo.id] = pendiente

        cuotas_pagadas = len([c for c in vigente if c.pagada])
        cuotas_atrasadas = len([c for c in pendientes if _cuota_vencida(c, hoy)])
        intereses = [
            {
                "id": i.id,
                "porcentaje": i.porcentaje,
                "monto_interes": i.monto_interes,
                "deuda_anterior": i.deuda_anterior,
                "deuda_nueva": i.deuda_nueva,
                "numero_cuotas": i.numero_cuotas,
                "frecuencia": i.frecuencia,
                "dia_semana": i.dia_semana,
                "fecha_inicio": i.fecha_inicio,
                "fecha_creacion": i.fecha_creacion,
            }
            for i in db.query(InteresMora)
            .filter(InteresMora.prestamo_id == prestamo.id)
            .order_by(InteresMora.fecha_creacion.desc())
            .all()
        ]

        historial.append({
            "prestamo_id": prestamo.id,
            "monto_prestado": prestamo.monto_prestado,
            "total_deuda": prestamo.total_deuda,
            "deuda_restante": pendiente,
            "pagado": pendiente <= 0,
            "fecha_prestamo": prestamo.fecha_prestamo,
            "fecha_finalizacion": prestamo.fecha_finalizacion,
            "frecuencia": prestamo.frecuencia or "semanal",
            "interes_porcentaje": prestamo.interes_porcentaje,
            "valor_cartulina": prestamo.valor_cartulina,
            "total_cuotas": len(vigente),
            "cuotas_pagadas": cuotas_pagadas,
            "cuotas_pendientes": len(pendientes),
            "cuotas_atrasadas": cuotas_atrasadas,
            "progreso": round(cuotas_pagadas / len(vigente), 3) if vigente else 0.0,
            "intereses": intereses,
            "cuotas": [{
                "id": c.id,
                "numero": c.numero_cuota,
                "valor": c.valor_cuota,
                "pagada": c.pagada,
                "valor_pagado": c.valor_pagado,
                "pendiente": c.valor_pendiente,
                "atrasada": _cuota_vencida(c, hoy),
                "estado": c.estado or "vigente",
                "vencimiento": c.fecha_vencimiento
            } for c in cuotas],
            "pagos": [{
                "id": p.id,
                "cuota_id": p.cuota_id,
                "cantidad_pagada": p.cantidad_pagada,
                "fecha_pago": p.fecha_pago
            } for p in pagos]
        })

    return {
        "cliente": {
            "id": cliente.id,
            "nombres": cliente.nombres,
            "cedula": cliente.cedula,
            "telefono": cliente.telefono,
            "usuario_id": cliente.usuario_id,
            "trabajador_id": cliente.trabajador_id,
            "dia_cobro": cliente.dia_cobro,
            "fecha_creacion": cliente.fecha_creacion,
            "activo": cliente.activo
        },
        "historial_prestamos": historial,
        "resumen": {
            "total_prestamos": len(prestamos),
            "prestamos_completos": sum(
                1 for p in prestamos if pendientes_por_prestamo.get(p.id, 0) <= 0
            ),
            "deuda_total": round(sum(pendientes_por_prestamo.values()), 2),
            "prestamos_atrasados": sum(
                1 for p in prestamos
                if pendientes_por_prestamo.get(p.id, 0) > 0
                and any(_cuota_vencida(c, hoy) for c in db.query(Cuota).filter(Cuota.prestamo_id == p.id).all())
            )
        }
    }
