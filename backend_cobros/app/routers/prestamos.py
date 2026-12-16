from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import verificar_acceso_cliente
from app.core.database import get_db
from app.core.prestamos import cerrar_cuotas_pendientes, recalcular_deuda_prestamo
from app.core.rutas import tiene_ruta_abierta_hoy
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import (
    _coerce_bool,
    calcular_cartulina,
    calcular_fecha_vencimiento,
    ruta_por_frecuencia,
)
from app.utils.tiempo import hoy_colombia

router = APIRouter()
@router.post("/api/prestamos/crear")
def crear_prestamo(prestamo: PrestamoRegistro, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    # Solo admins pueden crear préstamos normales
    usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
    if not usuario or usuario.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden crear préstamos")
    
    # Verificar que el cliente existe y pertenece a este admin
    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id, Cliente.usuario_id == usuario_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado o no pertenece a este admin")

    hoy = hoy_colombia()
    if not tiene_ruta_abierta_hoy(db, usuario, hoy):
        raise HTTPException(
            status_code=400,
            detail="Debes abrir una ruta de cobro hoy antes de generar un crédito.",
        )

    frec_str = prestamo.frecuencia.value if hasattr(prestamo.frecuencia, "value") else str(prestamo.frecuencia)
    ruta_prestamo = cliente.ruta or ruta_por_frecuencia(frec_str, cliente.dia_cobro)
    if not prestamo.cobrar_cartulina:
        valor_cartulina_calc = 0.0
    elif getattr(prestamo, "valor_cartulina", None) is not None:
        valor_cartulina_calc = round(max(0.0, float(prestamo.valor_cartulina)), 2)
    else:
        valor_cartulina_calc = calcular_cartulina(prestamo.monto_prestado)
    
    # Verificar deuda activa
    prestamo_activo = db.query(Prestamo).filter(
        Prestamo.cliente_id == prestamo.cliente_id,
        Prestamo.pagado == False
    ).first()
    
    deuda_anterior = 0.0
    es_refinanciacion = False
    
    if prestamo_activo and prestamo_activo.total_deuda and prestamo_activo.total_deuda > 0:
        deuda_anterior = prestamo_activo.deuda_restante
        
        if deuda_anterior >= prestamo.monto_prestado:
            # Suma: añadir al préstamo existente y recacular cuotas
            interes = prestamo.monto_prestado * (prestamo.interes_porcentaje / 100)
            nueva_deuda = prestamo.monto_prestado + interes
            valor_cartulina = valor_cartulina_calc
            
            total_deuda_final = round(deuda_anterior + nueva_deuda, 2)
            valor_cuota = total_deuda_final / prestamo.numero_cuotas
            
            prestamo_activo.deuda_restante = total_deuda_final
            prestamo_activo.total_deuda = round((prestamo_activo.total_deuda or 0.0) + nueva_deuda, 2)
            prestamo_activo.monto_prestado = round((prestamo_activo.monto_prestado or 0.0) + prestamo.monto_prestado, 2)
            prestamo_activo.valor_cartulina = round((prestamo_activo.valor_cartulina or 0.0) + valor_cartulina, 2)
            
            # Eliminar cuotas impagas existentes
            cuotas_impagas = db.query(Cuota).filter(
                Cuota.prestamo_id == prestamo_activo.id,
                Cuota.pagada == False
            ).all()
            for c in cuotas_impagas:
                db.delete(c)
            
            # Crear nuevas cuotas con el nuevo número
            for i in range(1, prestamo.numero_cuotas + 1):
                fecha_vencimiento = calcular_fecha_vencimiento(hoy, i, prestamo.frecuencia)
                cuota = Cuota(
                    prestamo_id=prestamo_activo.id,
                    numero_cuota=i,
                    valor_cuota=round(valor_cuota, 2),
                    fecha_vencimiento=fecha_vencimiento,
                    valor_pendiente=round(valor_cuota, 2)
                )
                db.add(cuota)
            db.commit()
            
            # Registrar cartulina
            ingreso = db.query(IngresoDia).filter(IngresoDia.usuario_id == usuario_id, IngresoDia.fecha == hoy).first()
            if not ingreso:
                ingreso = IngresoDia(usuario_id=usuario_id, fecha=hoy)
                db.add(ingreso)
            if ingreso.ingreso_cartulinas is None: ingreso.ingreso_cartulinas = 0.0
            ingreso.ingreso_cartulinas += valor_cartulina
            if ingreso.ingreso_cuotas is None: ingreso.ingreso_cuotas = 0.0
            ingreso.total_ingresos = ingreso.ingreso_cuotas + ingreso.ingreso_cartulinas
            db.commit()
            
            total_entregado = prestamo.monto_prestado - valor_cartulina
            return {
                "status": "success",
                "prestamo_id": prestamo_activo.id,
                "total_deuda": total_deuda_final,
                "deuda_restante": total_deuda_final,
                "valor_cartulina": valor_cartulina,
                "monto_prestado": prestamo.monto_prestado,
                "deuda_anterior": deuda_anterior,
                "valor_entregado": prestamo.monto_prestado - valor_cartulina,
                "total_entregado": total_entregado,
                "valor_cuota": round(valor_cuota, 2),
                "numero_cuotas": prestamo.numero_cuotas,
                "mensaje": f"Sumado ${prestamo.monto_prestado} a deuda existente"
            }
        
        # Refinanciación: nuevo préstamo cancela el anterior.
        # Las cuotas pendientes del anterior quedan saldadas porque su deuda
        # se absorbe en el préstamo nuevo.
        cerrar_cuotas_pendientes(db, prestamo_activo)
        prestamo_activo.pagado = True
        prestamo_activo.fecha_finalizacion = datetime.utcnow()
        es_refinanciacion = True
    
    # Crear nuevo préstamo (sin deuda activa o refinanciación)
    interes = prestamo.monto_prestado * (prestamo.interes_porcentaje / 100)
    total_deuda = prestamo.monto_prestado + interes
    valor_cartulina = valor_cartulina_calc
    valor_cuota = total_deuda / prestamo.numero_cuotas
    
    nuevo_prestamo = Prestamo(
        cliente_id=prestamo.cliente_id,
        usuario_id=usuario_id,
        monto_prestado=prestamo.monto_prestado,
        total_deuda=total_deuda,
        deuda_restante=total_deuda,
        interes_porcentaje=prestamo.interes_porcentaje,
        valor_cartulina=valor_cartulina,
        frecuencia=frec_str,
        ruta=ruta_prestamo,
    )
    db.add(nuevo_prestamo)
    db.commit()
    db.refresh(nuevo_prestamo)
    
    for i in range(1, prestamo.numero_cuotas + 1):
        fecha_vencimiento = calcular_fecha_vencimiento(hoy, i, prestamo.frecuencia)
        cuota = Cuota(
            prestamo_id=nuevo_prestamo.id,
            numero_cuota=i,
            valor_cuota=valor_cuota,
            fecha_vencimiento=fecha_vencimiento,
            valor_pendiente=valor_cuota
        )
        db.add(cuota)
    db.commit()
    
    # Registrar ingreso de cartulina
    ingreso = db.query(IngresoDia).filter(IngresoDia.usuario_id == usuario_id, IngresoDia.fecha == hoy).first()
    if not ingreso:
        ingreso = IngresoDia(usuario_id=usuario_id, fecha=hoy)
        db.add(ingreso)
    if ingreso.ingreso_cartulinas is None: ingreso.ingreso_cartulinas = 0.0
    ingreso.ingreso_cartulinas += valor_cartulina
    if ingreso.ingreso_cuotas is None: ingreso.ingreso_cuotas = 0.0
    ingreso.total_ingresos = ingreso.ingreso_cuotas + ingreso.ingreso_cartulinas
    db.commit()
    
    valor_entregado = prestamo.monto_prestado - valor_cartulina
    total_entregado = prestamo.monto_prestado - (deuda_anterior if es_refinanciacion else 0) - valor_cartulina
    
    return {
        "status": "success",
        "prestamo_id": nuevo_prestamo.id,
        "total_deuda": total_deuda,
        "deuda_restante": total_deuda,
        "valor_cartulina": valor_cartulina,
        "monto_prestado": prestamo.monto_prestado,
        "deuda_anterior": deuda_anterior if es_refinanciacion else 0,
        "valor_entregado": valor_entregado,
        "total_entregado": total_entregado,
        "valor_cuota": valor_cuota,
        "numero_cuotas": prestamo.numero_cuotas,
        "mensaje": f"Préstamo de ${prestamo.monto_prestado} creado para {cliente.nombres}"
    }

@router.post("/api/prestamos/renovar")
def renovar_prestamo(prestamo: PrestamoRegistro, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    """
    Los trabajadores pueden renovar un préstamo existente.
    Crea un nuevo préstamo marcando el anterior como pagado.
    """
    usuario_id = current_user.id
    # Obtener el usuario (trabajador)
    usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
    if not usuario:
        raise HTTPException(status_code=404, detail="Usuario no encontrado")
    
    # Verificar que el cliente existe y pertenece a la cuenta del usuario
    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    verificar_acceso_cliente(db, cliente, usuario)

    hoy = hoy_colombia()
    if not tiene_ruta_abierta_hoy(db, usuario, hoy):
        raise HTTPException(
            status_code=400,
            detail="Debes abrir una ruta de cobro hoy antes de generar o renovar un crédito.",
        )

    # Obtener el préstamo anterior (el más reciente sin pagarse completamente)
    prestamo_anterior = db.query(Prestamo).filter(
        Prestamo.cliente_id == prestamo.cliente_id,
        Prestamo.pagado == False
    ).order_by(Prestamo.fecha_prestamo.desc()).first()
    
    # Si hay un préstamo anterior, marcarlo como pagado.
    # Sus cuotas pendientes quedan saldadas porque la deuda se absorbe en el
    # préstamo nuevo; si no, el préstamo anterior seguiría contando como deuda.
    if prestamo_anterior:
        cerrar_cuotas_pendientes(db, prestamo_anterior)
        prestamo_anterior.pagado = True
        prestamo_anterior.fecha_finalizacion = datetime.utcnow()
    
    # Cálculos para nuevo préstamo
    frec_str = prestamo.frecuencia.value if hasattr(prestamo.frecuencia, "value") else str(prestamo.frecuencia)
    ruta_prestamo = cliente.ruta or ruta_por_frecuencia(frec_str, cliente.dia_cobro)
    interes = prestamo.monto_prestado * (prestamo.interes_porcentaje / 100)
    total_deuda = prestamo.monto_prestado + interes
    if not prestamo.cobrar_cartulina:
        valor_cartulina = 0.0
    elif getattr(prestamo, "valor_cartulina", None) is not None:
        valor_cartulina = round(max(0.0, float(prestamo.valor_cartulina)), 2)
    else:
        valor_cartulina = calcular_cartulina(prestamo.monto_prestado)
    valor_cuota = total_deuda / prestamo.numero_cuotas
    
    # Crear nuevo préstamo
    nuevo_prestamo = Prestamo(
        cliente_id=prestamo.cliente_id,
        usuario_id=cliente.usuario_id,
        monto_prestado=prestamo.monto_prestado,
        total_deuda=total_deuda,
        deuda_restante=total_deuda,
        interes_porcentaje=prestamo.interes_porcentaje,
        valor_cartulina=valor_cartulina,
        frecuencia=frec_str,
        ruta=ruta_prestamo,
    )
    db.add(nuevo_prestamo)
    db.commit()
    db.refresh(nuevo_prestamo)
    
    # Crear cuotas
    for i in range(1, prestamo.numero_cuotas + 1):
        fecha_vencimiento = calcular_fecha_vencimiento(
            hoy, i, prestamo.frecuencia
        )
        cuota = Cuota(
            prestamo_id=nuevo_prestamo.id,
            numero_cuota=i,
            valor_cuota=valor_cuota,
            fecha_vencimiento=fecha_vencimiento,
            valor_pendiente=valor_cuota
        )
        db.add(cuota)
    db.commit()
    
    # Registrar ingreso de cartulina
    ingreso = db.query(IngresoDia).filter(
        IngresoDia.usuario_id == usuario_id,
        IngresoDia.fecha == hoy
    ).first()
    
    if not ingreso:
        ingreso = IngresoDia(usuario_id=usuario_id, fecha=hoy)
        db.add(ingreso)

    if ingreso.ingreso_cartulinas is None:
        ingreso.ingreso_cartulinas = 0.0
    ingreso.ingreso_cartulinas += valor_cartulina
    if ingreso.ingreso_cuotas is None:
        ingreso.ingreso_cuotas = 0.0
    ingreso.total_ingresos = ingreso.ingreso_cuotas + ingreso.ingreso_cartulinas
    db.commit()
    
    return {
        "status": "success",
        "prestamo_anterior_id": prestamo_anterior.id if prestamo_anterior else None,
        "prestamo_nuevo_id": nuevo_prestamo.id,
        "total_deuda": total_deuda,
        "valor_cartulina": valor_cartulina,
        "valor_cuota": valor_cuota,
        "numero_cuotas": prestamo.numero_cuotas,
        "mensaje": f"Préstamo renovado para {cliente.nombres}"
    }

@router.get("/api/prestamos/{prestamo_id}")
def obtener_prestamo(prestamo_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo no encontrado")

    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")
    verificar_acceso_cliente(db, cliente, current_user)

    cuotas = db.query(Cuota).filter(Cuota.prestamo_id == prestamo_id).all()
    
    return {
        "prestamo": {
            "id": prestamo.id,
            "cliente_id": prestamo.cliente_id,
            "usuario_id": prestamo.usuario_id,
            "monto_prestado": prestamo.monto_prestado,
            "total_deuda": prestamo.total_deuda,
            "deuda_restante": prestamo.deuda_restante,
            "interes_porcentaje": prestamo.interes_porcentaje,
            "valor_cartulina": prestamo.valor_cartulina,
            "fecha_prestamo": prestamo.fecha_prestamo,
            "pagado": prestamo.pagado,
            "fecha_finalizacion": prestamo.fecha_finalizacion
        },
        "cuotas": [
            {
                "id": c.id,
                "prestamo_id": c.prestamo_id,
                "numero_cuota": c.numero_cuota,
                "valor_cuota": c.valor_cuota,
                "fecha_vencimiento": c.fecha_vencimiento,
                "pagada": c.pagada,
                "valor_pagado": c.valor_pagado,
                "valor_pendiente": c.valor_pendiente,
                "atrasada": c.atrasada,
                "fecha_creacion": c.fecha_creacion
            }
            for c in cuotas
        ]
    }
