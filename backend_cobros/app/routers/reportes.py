from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import verificar_acceso_cliente
from app.core.database import get_db
from app.core.prestamos import deuda_pendiente
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()
@router.get("/api/reportes/cliente/{cliente_id}")
def reporte_cliente(cliente_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    cliente = db.query(Cliente).filter(Cliente.id == cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    verificar_acceso_cliente(db, cliente, current_user)

    # Obtener el admin_id desde el cliente
    admin_id = cliente.usuario_id
    prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == cliente_id).all()
    
    historial = []
    pendientes_por_prestamo = {}
    for prestamo in prestamos:
        cuotas = db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()
        pagos = db.query(PagoCuota).filter(PagoCuota.prestamo_id == prestamo.id).order_by(PagoCuota.fecha_pago).all()
        pendiente = round(sum(
            (c.valor_pendiente or 0.0) for c in cuotas if not c.pagada
        ), 2)
        pendientes_por_prestamo[prestamo.id] = pendiente
        historial.append({
            "prestamo_id": prestamo.id,
            "monto_prestado": prestamo.monto_prestado,
            "total_deuda": prestamo.total_deuda,
            "deuda_restante": pendiente,
            "pagado": pendiente <= 0,
            "fecha_prestamo": prestamo.fecha_prestamo,
            "frecuencia": prestamo.frecuencia or "semanal",
            "cuotas": [{
                "id": c.id,
                "numero": c.numero_cuota,
                "valor": c.valor_cuota,
                "pagada": c.pagada,
                "valor_pagado": c.valor_pagado,
                "pendiente": c.valor_pendiente,
                "atrasada": c.atrasada,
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
                and any(c.atrasada for c in db.query(Cuota).filter(Cuota.prestamo_id == p.id).all())
            )
        }
    }
