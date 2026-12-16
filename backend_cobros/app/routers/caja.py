from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import ids_equipo
from app.core.database import get_db
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()
@router.post("/api/gastos/registrar")
def registrar_gasto(gasto: GastoDiaRegistroV2, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    """Registra un gasto del día, con su categoría y la ruta a la que pertenece."""
    usuario_id = current_user.id
    nuevo_gasto = GastoDia(
        usuario_id=usuario_id,
        concepto=gasto.concepto,
        valor=gasto.valor,
        fecha=gasto.fecha or date.today(),
        categoria=gasto.categoria,
        ruta=gasto.ruta,
    )
    db.add(nuevo_gasto)
    db.commit()

    return {
        "status": "success",
        "gasto_id": nuevo_gasto.id,
        "mensaje": f"Gasto de ${gasto.valor} ({gasto.concepto}) registrado"
    }

@router.get("/api/ingresos-gastos/resumen-dia")
def resumen_dia(fecha: date = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    if not fecha:
        fecha = date.today()
    
    usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
    es_admin = usuario and usuario.rol == RolUsuario.ADMINISTRADOR
    
    # IDs del equipo (admin + sus trabajadores, o solo el trabajador)
    if es_admin:
        ids_equipo = [usuario_id] + [
            t[0] for t in db.query(Usuario.id).filter(
                Usuario.rol == RolUsuario.TRABAJADOR,
                Usuario.creado_por == usuario_id
            ).all()
        ]
    else:
        ids_equipo = [usuario_id]
    
    if es_admin:
        ingreso = db.query(
            func.coalesce(func.sum(IngresoDia.ingreso_cuotas), 0),
            func.coalesce(func.sum(IngresoDia.ingreso_cartulinas), 0),
        ).filter(IngresoDia.fecha == fecha, IngresoDia.usuario_id.in_(ids_equipo)).first()
        
        gastos = db.query(GastoDia).filter(
            func.date(GastoDia.fecha_registro) == fecha,
            GastoDia.usuario_id.in_(ids_equipo)
        ).all()
        
        ingreso_cuotas = float(ingreso[0] or 0)
        ingreso_cartulinas = float(ingreso[1] or 0)
    else:
        ingreso = db.query(IngresoDia).filter(
            IngresoDia.usuario_id == usuario_id,
            IngresoDia.fecha == fecha
        ).first()
        
        gastos = db.query(GastoDia).filter(
            GastoDia.usuario_id == usuario_id,
            func.date(GastoDia.fecha_registro) == fecha
        ).all()
        
        ingreso_cuotas = ingreso.ingreso_cuotas if ingreso else 0.0
        ingreso_cartulinas = ingreso.ingreso_cartulinas if ingreso else 0.0
    
    total_gastos = sum(g.valor for g in gastos)
    total_ingresos = ingreso_cuotas + ingreso_cartulinas
    
    prestamos_hoy = db.query(
        func.coalesce(func.sum(Prestamo.monto_prestado), 0)
    ).filter(
        func.date(Prestamo.fecha_prestamo) == fecha,
        Prestamo.cliente_id.in_(
            db.query(Cliente.id).filter(Cliente.usuario_id.in_(ids_equipo))
        )
    ).scalar() or 0
    
    return {
        "fecha": fecha,
        "ingreso_cuotas": ingreso_cuotas,
        "ingreso_cartulinas": ingreso_cartulinas,
        "total_ingresos": total_ingresos,
        "gastos": [{"concepto": g.concepto, "valor": g.valor} for g in gastos],
        "total_gastos": total_gastos,
        "saldo_neto": total_ingresos - total_gastos,
        "prestamos_hoy": float(prestamos_hoy)
    }

# ============= ENDPOINTS: CIERRE DE DÍA =============

@router.post("/api/cierre-dia/crear")
def crear_cierre_dia(fecha: date = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    if not fecha:
        fecha = date.today()
    
    # Verificar que el usuario es administrador
    usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
    if usuario.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden hacer cierre")
    
    # Admin acumula ingresos de sus trabajadores
    ids_equipo = [usuario_id] + [
        t[0] for t in db.query(Usuario.id).filter(
            Usuario.rol == RolUsuario.TRABAJADOR,
            Usuario.creado_por == usuario_id
        ).all()
    ]
    ingreso = db.query(
        func.coalesce(func.sum(IngresoDia.ingreso_cuotas), 0),
        func.coalesce(func.sum(IngresoDia.ingreso_cartulinas), 0),
    ).filter(IngresoDia.fecha == fecha, IngresoDia.usuario_id.in_(ids_equipo)).first()
    
    gastos = db.query(GastoDia).filter(
        func.date(GastoDia.fecha_registro) == fecha,
        GastoDia.usuario_id.in_(ids_equipo)
    ).all()
    
    total_gastos = sum(g.valor for g in gastos)
    ingreso_cuotas = float(ingreso[0] or 0)
    ingreso_cartulinas = float(ingreso[1] or 0)
    total_ingresos = ingreso_cuotas + ingreso_cartulinas
    
    cierre = CierreDia(
        usuario_id=usuario_id,
        fecha_cierre=fecha,
        total_cuotas_pagadas=ingreso_cuotas,
        total_cartulinas=ingreso_cartulinas,
        total_gastos=total_gastos,
        saldo_neto=total_ingresos - total_gastos,
        ruta="General",
        base_total=0.0,
        base_final=total_ingresos - total_gastos,
        prestamos_total=0.0,
    )
    db.add(cierre)
    db.commit()
    
    return {
        "status": "success",
        "cierre_id": cierre.id,
        "fecha": fecha,
        "total_cuotas": cierre.total_cuotas_pagadas,
        "total_cartulinas": cierre.total_cartulinas,
        "total_gastos": cierre.total_gastos,
        "saldo_neto": cierre.saldo_neto
    }

@router.post("/api/cierre-dia/desactivar")
def desactivar_cierre(fecha: date = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    if not fecha:
        fecha = date.today()
    
    usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
    if usuario.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden desactivar el cierre")
    
    cierre = db.query(CierreDia).filter(
        CierreDia.usuario_id == usuario_id,
        CierreDia.fecha_cierre == fecha
    ).first()
    
    if cierre:
        db.delete(cierre)
        db.commit()
    
    return {"status": "success", "mensaje": "Cierre desactivado"}

@router.get("/api/cierre-dia/historial")
def historial_cierres(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    usuario = current_user
    
    if usuario.rol == RolUsuario.ADMINISTRADOR:
        # Admin solo ve los cierres de su propio equipo
        cierres = db.query(CierreDia).filter(
            CierreDia.usuario_id.in_(ids_equipo(db, usuario))
        ).order_by(CierreDia.fecha_cierre.desc()).all()
    else:
        # Trabajador solo ve sus cierres
        cierres = db.query(CierreDia).filter(
            CierreDia.usuario_id == usuario_id
        ).order_by(CierreDia.fecha_cierre.desc()).all()
    
    return [
        {
            "id": c.id,
            "usuario_id": c.usuario_id,
            "fecha_cierre": c.fecha_cierre,
            "total_cuotas_pagadas": c.total_cuotas_pagadas,
            "total_cartulinas": c.total_cartulinas,
            "total_gastos": c.total_gastos,
            "saldo_neto": c.saldo_neto,
            "fecha_creacion": c.fecha_creacion,
            "cerrado": c.cerrado,
            "ruta": c.ruta,
            "base_total": c.base_total,
            "base_final": c.base_final,
            "prestamos_total": c.prestamos_total,
            "nota": c.nota,
        }
        for c in cierres
    ]
