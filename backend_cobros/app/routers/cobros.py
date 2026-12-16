from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import verificar_acceso_cliente
from app.core.database import get_db
from app.core.prestamos import (
    aplicar_interes_y_replanificar,
    plan_interes,
    recalcular_deuda_prestamo,
)
from app.core.rutas import rutas_abiertas_del_usuario, tiene_ruta_abierta_hoy
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import (
    _coerce_bool,
    calcular_cartulina,
    calcular_fecha_vencimiento,
    normalizar_dia_semana,
)
from app.utils.tiempo import hoy_colombia

router = APIRouter()
@router.post("/api/cobros/registrar-pago")
def registrar_pago(
    pago: PagoCuotaRegistroV2,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Registra el cobro de una cuota.

    Tipos: "cuota" (una cuota, o un pago parcial si se cobra menos) y
    "liquidacion" (saldar todo el préstamo). Los cobradores solo pueden cobrar
    si tienen una ruta abierta ese día.
    """
    usuario_id = current_user.id
    cuota = db.query(Cuota).filter(Cuota.id == pago.cuota_id).first()
    if not cuota:
        raise HTTPException(status_code=404, detail="Cuota no encontrada")

    prestamo = db.query(Prestamo).filter(Prestamo.id == cuota.prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo no encontrado")

    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    # Verificar que el cliente pertenece a la cuenta del usuario
    verificar_acceso_cliente(db, cliente, current_user)

    hoy = hoy_colombia()
    # Un cobrador solo cobra si tiene una ruta abierta hoy; un admin también
    # debe tener al menos una ruta abierta hoy para registrar cobros/cartulinas.
    if current_user.rol == RolUsuario.TRABAJADOR:
        if not rutas_abiertas_del_usuario(db, usuario_id, hoy):
            raise HTTPException(
                status_code=403,
                detail=(
                    "No tienes una ruta abierta hoy. "
                    "Pide al administrador que abra tu ruta antes de cobrar."
                ),
            )
    elif not tiene_ruta_abierta_hoy(db, current_user, hoy):
        raise HTTPException(
            status_code=400,
            detail="Debes abrir una ruta de cobro hoy antes de registrar cobros o cartulinas.",
        )

    tipo = (pago.tipo or "cuota").strip().lower()
    if tipo not in ("cuota", "abono", "liquidacion"):
        raise HTTPException(status_code=400, detail="Tipo de cobro no válido")

    cantidad = round(pago.cantidad_pagada or 0.0, 2)
    cartulina = round(pago.cartulina or 0.0, 2)

    if tipo == "liquidacion":
        # Se salda todo el préstamo: el pago se aplica sobre la primera cuota
        # pendiente y el excedente salda las siguientes.
        pendiente_total = round(
            sum(
                (c.valor_pendiente or 0.0)
                for c in db.query(Cuota).filter(Cuota.prestamo_id == prestamo.id).all()
                if not c.pagada
            ),
            2,
        )
        if pendiente_total <= 0:
            raise HTTPException(status_code=400, detail="El préstamo no tiene saldo pendiente")
        cantidad = pendiente_total
        primera_pendiente = (
            db.query(Cuota)
            .filter(Cuota.prestamo_id == prestamo.id, Cuota.pagada == False)
            .order_by(Cuota.numero_cuota)
            .first()
        )
        if primera_pendiente:
            cuota = primera_pendiente

    # Registrar pago
    pago_obj = PagoCuota(
        cuota_id=cuota.id,
        prestamo_id=cuota.prestamo_id,
        cantidad_pagada=cantidad,
        usuario_id=usuario_id,
        tipo=tipo,
        cartulina=cartulina,
        nota=pago.nota,
    )
    db.add(pago_obj)

    cantidad = cantidad

    cuota.valor_pagado = round(cuota.valor_pagado + cantidad, 2)
    restante = round(cuota.valor_cuota - cuota.valor_pagado, 2)

    if restante <= 0:
        # Pagó completo o con exceso
        exceso = abs(restante)
        cuota.valor_pagado = cuota.valor_cuota
        cuota.valor_pendiente = 0
        cuota.pagada = True

        if exceso > 0:
            siguientes = db.query(Cuota).filter(
                Cuota.prestamo_id == prestamo.id,
                Cuota.numero_cuota > cuota.numero_cuota,
                Cuota.pagada == False
            ).order_by(Cuota.numero_cuota).all()

            for sig in siguientes:
                if exceso <= 0:
                    break
                necesita = round(sig.valor_cuota - sig.valor_pagado, 2)
                if necesita <= 0:
                    continue
                if exceso >= necesita:
                    sig.valor_pagado = round(sig.valor_pagado + necesita, 2)
                    sig.valor_pendiente = 0
                    sig.pagada = True
                    exceso = round(exceso - necesita, 2)
                else:
                    sig.valor_pagado = round(sig.valor_pagado + exceso, 2)
                    sig.valor_pendiente = round(sig.valor_cuota - sig.valor_pagado, 2)
                    exceso = 0
    else:
        # Pagó menos de lo que vale la cuota
        falta = restante
        cuota.valor_pendiente = falta

        siguiente = db.query(Cuota).filter(
            Cuota.prestamo_id == prestamo.id,
            Cuota.numero_cuota > cuota.numero_cuota,
            Cuota.pagada == False
        ).order_by(Cuota.numero_cuota).first()

        if siguiente:
            cuota.valor_pendiente = 0
            cuota.pagada = True
            siguiente.valor_cuota = round(siguiente.valor_cuota + falta, 2)
            siguiente.valor_pendiente = round(siguiente.valor_pendiente + falta, 2)

    # Recalcular deuda real desde las cuotas pendientes.
    recalcular_deuda_prestamo(db, prestamo)

    # Registrar ingreso del día
    ingreso = db.query(IngresoDia).filter(
        IngresoDia.usuario_id == usuario_id,
        IngresoDia.fecha == hoy
    ).first()

    if not ingreso:
        ingreso = IngresoDia(usuario_id=usuario_id, fecha=hoy)
        db.add(ingreso)

    ingreso.ingreso_cartulinas = ingreso.ingreso_cartulinas or 0.0
    ingreso.ingreso_cuotas = ingreso.ingreso_cuotas or 0.0
    ingreso.ingreso_cuotas += cantidad
    ingreso.ingreso_cartulinas += cartulina
    ingreso.total_ingresos = ingreso.ingreso_cuotas + ingreso.ingreso_cartulinas

    db.commit()

    return {
        "status": "success",
        "cuota_id": cuota.id,
        "cantidad_pagada": cantidad,
        "cartulina": cartulina,
        "tipo": tipo,
        "cuota_pagada": cuota.pagada,
        "prestamo_finalizado": prestamo.pagado,
        "deuda_restante": prestamo.deuda_restante,
    }

@router.post("/api/cobros/gestionar-cuota")
def gestionar_cuota_cobros(cuota_id: int, accion: str, nuevo_porcentaje: float = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    """
    Permite a cualquier usuario (admin o trabajador) aplazar una cuota desde la pantalla de cobros.
    """
    usuario_id = current_user.id
    cuota = db.query(Cuota).filter(Cuota.id == cuota_id).first()
    if not cuota:
        raise HTTPException(status_code=404, detail="Cuota no encontrada")
    
    prestamo = db.query(Prestamo).filter(Prestamo.id == cuota.prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo no encontrado")
    
    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")
    
    # Verificar que el cliente pertenece a la cuenta del usuario
    verificar_acceso_cliente(db, cliente, current_user)

    dias_extra = {"diario": 1, "semanal": 7, "quincenal": 15, "mensual": 30}.get(prestamo.frecuencia or "semanal", 7)
    
    if accion == "aplazar":
        nueva_fecha = (cuota.fecha_vencimiento + timedelta(days=dias_extra)) if cuota.fecha_vencimiento else hoy_colombia() + timedelta(days=dias_extra)
        cuota.fecha_vencimiento = nueva_fecha
        cuota.atrasada = False
        db.commit()
        return {"status": "success", "mensaje": f"Cuota aplazada {dias_extra} días hasta {nueva_fecha}"}
    
    if accion == "aplazar_con_interes":
        # El interés de mora ahora se aplica desde /api/cobros/aplicar-interes-mora:
        # cobra sobre toda la deuda pendiente y pregunta el plan de pagos.
        raise HTTPException(
            status_code=400,
            detail=(
                "Usa 'Aplicar interés' para aplicar mora y replanificar el pago."
            ),
        )
    
    if accion == "pasar":
        siguiente = db.query(Cuota).filter(
            Cuota.prestamo_id == prestamo.id,
            Cuota.numero_cuota > cuota.numero_cuota,
            Cuota.pagada == False
        ).order_by(Cuota.numero_cuota).first()
        if not siguiente:
            raise HTTPException(status_code=400, detail="No hay una siguiente cuota para pasar")
        monto_a_pasar = cuota.valor_pendiente or cuota.valor_cuota
        siguiente.valor_cuota = round(siguiente.valor_cuota + monto_a_pasar, 2)
        siguiente.valor_pendiente = round(siguiente.valor_pendiente + monto_a_pasar, 2)
        cuota.valor_pendiente = 0
        cuota.valor_pagado = 0
        cuota.pagada = True
        recalcular_deuda_prestamo(db, prestamo)
        db.commit()
        return {"status": "success", "mensaje": f"Cuota #{cuota.numero_cuota} pasada a la cuota #{siguiente.numero_cuota}"}


def _prestamo_por_id(db: Session, prestamo_id: int, current_user: Usuario) -> Prestamo:
    """Carga el préstamo y verifica que el usuario pueda operar sobre él."""
    prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo no encontrado")

    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    verificar_acceso_cliente(db, cliente, current_user)
    return prestamo


@router.post("/api/cobros/simular-interes-mora")
def simular_interes_mora(
    datos: PlanInteresMora,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Previsualiza el plan de pagos tras aplicar interés de mora.

    No escribe nada: sirve para mostrarle al administrador cuánto queda y en
    qué fechas antes de confirmar.
    """
    prestamo = _prestamo_por_id(db, datos.prestamo_id, current_user)

    try:
        dia = normalizar_dia_semana(datos.dia_semana)
        frecuencia = FrecuenciaCuota(datos.frecuencia)
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error))

    try:
        plan = plan_interes(
            db, prestamo, datos.porcentaje, datos.numero_cuotas, frecuencia, dia
        )
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error))

    return {"status": "success", "plan": plan}


@router.post("/api/cobros/aplicar-interes-mora")
def aplicar_interes_mora(
    datos: PlanInteresMora,
    current_user: Usuario = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Aplica el interés de mora y reemplaza las cuotas pendientes por el plan.

    El interés se aplica sobre todo lo que el cliente debe hasta el momento.
    Ejemplo: debe 100.000 y se aplica 20% -> debe 120.000, repartido en las
    cuotas del plan y con vencimientos los días indicados.
    """
    prestamo = _prestamo_por_id(db, datos.prestamo_id, current_user)

    try:
        dia = normalizar_dia_semana(datos.dia_semana)
        frecuencia = FrecuenciaCuota(datos.frecuencia)
    except ValueError as error:
        raise HTTPException(status_code=400, detail=str(error))

    try:
        plan = aplicar_interes_y_replanificar(
            db,
            prestamo,
            datos.porcentaje,
            datos.numero_cuotas,
            frecuencia,
            dia,
            usuario_id=current_user.id,
        )
    except ValueError as error:
        db.rollback()
        raise HTTPException(status_code=400, detail=str(error))

    db.commit()

    return {
        "status": "success",
        "mensaje": (
            f"Interés aplicado: {plan['monto_interes']:,.2f}. "
            f"Nueva deuda: {plan['deuda_nueva']:,.2f} en {plan['numero_cuotas']} cuotas."
        ),
        "plan": plan,
    }
    
    raise HTTPException(status_code=400, detail="Acción no soportada")
