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
from app.utils.tiempo import hoy_colombia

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
    prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == cliente_id).order_by(Prestamo.fecha_prestamo.desc()).all()

    hoy = hoy_colombia()
    historial = []
    pendientes_por_prestamo = {}
    total_abonado = 0.0
    total_cartulinas = 0.0
    total_pagos = 0
    for prestamo in prestamos:
        cuotas = db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()
        pagos = db.query(PagoCuota).filter(PagoCuota.prestamo_id == prestamo.id).order_by(PagoCuota.fecha_pago.desc()).all()

        vigente = [c for c in cuotas if es_vigente(c)]
        pendientes = [c for c in vigente if not c.pagada]
        pendiente = round(sum((c.valor_pendiente or 0.0) for c in pendientes), 2)
        pendientes_por_prestamo[prestamo.id] = pendiente
        pagado_prestamo = round(max(0.0, (prestamo.total_deuda or 0.0) - pendiente), 2)
        cartulina_prestamo = round(
            (prestamo.valor_cartulina or 0.0) + sum((p.cartulina or 0.0) for p in pagos),
            2,
        )
        total_abonado += pagado_prestamo
        total_cartulinas += cartulina_prestamo
        total_pagos += len(pagos)

        cuotas_pagadas = len([c for c in vigente if c.pagada])
        cuotas_atrasadas = len([c for c in pendientes if _cuota_vencida(c, hoy)])
        cobradores_ids = {p.usuario_id for p in pagos if p.usuario_id}
        cobradores = (
            {u.id: u.nombre for u in db.query(Usuario).filter(Usuario.id.in_(cobradores_ids)).all()}
            if cobradores_ids
            else {}
        )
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
            "cliente_id": prestamo.cliente_id,
            "monto_prestado": prestamo.monto_prestado,
            "total_deuda": prestamo.total_deuda,
            "deuda_restante": pendiente,
            "total_pagado": pagado_prestamo,
            "pagado": pendiente <= 0,
            "fecha_prestamo": prestamo.fecha_prestamo,
            "fecha_finalizacion": prestamo.fecha_finalizacion,
            "frecuencia": prestamo.frecuencia or "semanal",
            "ruta": prestamo.ruta or cliente.ruta or cliente.dia_cobro,
            "interes_porcentaje": prestamo.interes_porcentaje,
            "valor_cartulina": prestamo.valor_cartulina,
            "total_cartulina_pagada": cartulina_prestamo,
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
                "prestamo_id": p.prestamo_id,
                "cantidad_pagada": p.cantidad_pagada,
                "cartulina": p.cartulina or 0.0,
                "tipo": p.tipo or "cuota",
                "nota": p.nota,
                "cobrador": cobradores.get(p.usuario_id, ""),
                "fecha_pago": p.fecha_pago
            } for p in pagos]
        })

    return {
        "cliente": {
            "id": cliente.id,
            "nombres": cliente.nombres,
            "cedula": cliente.cedula,
            "telefono": cliente.telefono,
            "direccion": cliente.direccion,
            "barrio": cliente.barrio,
            "notas": cliente.notas,
            "frecuencia": cliente.frecuencia or "semanal",
            "ruta": cliente.ruta,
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
            "capital_prestado": round(sum((p.monto_prestado or 0.0) for p in prestamos), 2),
            "total_abonado": round(total_abonado, 2),
            "total_cartulinas": round(total_cartulinas, 2),
            "total_pagos": total_pagos,
            "deuda_total": round(sum(pendientes_por_prestamo.values()), 2),
            "prestamos_atrasados": sum(
                1 for p in prestamos
                if pendientes_por_prestamo.get(p.id, 0) > 0
                and any(_cuota_vencida(c, hoy) for c in db.query(Cuota).filter(Cuota.prestamo_id == p.id).all())
            )
        }
    }
