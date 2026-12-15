from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.database import get_db
from app.core.prestamos import deuda_pendiente
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.helpers import _coerce_bool, calcular_cartulina, calcular_fecha_vencimiento

router = APIRouter()
@router.get("/api/admin/listar-clientes")
def listar_clientes_admin(
    current_user: Usuario = Depends(get_current_user),
    dia: str = None,
    frecuencia: str = None,
    db: Session = Depends(get_db)
):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden ver clientes")

    # Solo clientes registrados por este admin
    query = db.query(Cliente).filter(Cliente.usuario_id == admin_id)

    if dia:
        query = query.filter(Cliente.dia_cobro == dia)

    clientes = query.order_by(Cliente.orden).all()
    result = []
    for c in clientes:
        prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == c.id).all()
        deuda_total = round(sum(deuda_pendiente(db, p) for p in prestamos), 2)
        item = {
            "id": c.id,
            "nombres": c.nombres,
            "cedula": c.cedula,
            "telefono": c.telefono,
            "dia_cobro": c.dia_cobro,
            "activo": c.activo,
            "fecha_creacion": c.fecha_creacion,
            "deuda_total": deuda_total
        }
        if frecuencia:
            prestamos = db.query(Prestamo).filter(
                Prestamo.cliente_id == c.id,
                Prestamo.frecuencia == frecuencia,
                Prestamo.pagado == False
            ).first()
            if not prestamos:
                continue
        result.append(item)
    return result

@router.post("/api/admin/reordenar-clientes")
def reordenar_clientes(datos: dict, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores")
    ordenes = datos.get("ordenes", [])
    for item in ordenes:
        cliente_id = item.get("id")
        orden = item.get("orden", 0)
        db.query(Cliente).filter(Cliente.id == cliente_id, Cliente.usuario_id == admin_id).update({"orden": orden})
    db.commit()
    return {"status": "success"}

@router.get("/api/admin/alertas-cuotas-vencidas")
def alertas_cuotas_vencidas(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden ver alertas")

    hoy = date.today()
    # Solo cuotas de clientes de este admin
    clientes_ids = [c[0] for c in db.query(Cliente.id).filter(Cliente.usuario_id == admin_id).all()]
    if not clientes_ids:
        return []
    prestamos_ids = [p[0] for p in db.query(Prestamo.id).filter(Prestamo.cliente_id.in_(clientes_ids)).all()]
    if not prestamos_ids:
        return []
    cuotas = db.query(Cuota).filter(
        Cuota.pagada == False,
        Cuota.fecha_vencimiento <= hoy,
        Cuota.prestamo_id.in_(prestamos_ids)
    ).all()
    alertas = []

    # Solo la última cuota (mayor número) de cada préstamo
    ultimas_por_prestamo = {}
    for cuota in cuotas:
        pid = cuota.prestamo_id
        if pid not in ultimas_por_prestamo or cuota.numero_cuota > ultimas_por_prestamo[pid].numero_cuota:
            ultimas_por_prestamo[pid] = cuota

    for pid, cuota in ultimas_por_prestamo.items():
        prestamo = db.query(Prestamo).filter(Prestamo.id == pid).first()
        if not prestamo:
            continue

        cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
        if not cliente:
            continue

        cuota.atrasada = True
        dias_atrasados = (hoy - cuota.fecha_vencimiento).days if cuota.fecha_vencimiento else 0
        alertas.append({
            "id": cuota.id,
            "cuota_id": cuota.id,
            "prestamo_id": pid,
            "cliente_id": cliente.id,
            "cliente_nombre": cliente.nombres,
            "cedula": cliente.cedula,
            "numero_cuota": cuota.numero_cuota,
            "total_cuotas": db.query(Cuota).filter(Cuota.prestamo_id == pid).count(),
            "valor": cuota.valor_cuota,
            "pendiente": cuota.valor_pendiente,
            "vencimiento": cuota.fecha_vencimiento,
            "dias_atrasados": dias_atrasados,
            "frecuencia": prestamo.frecuencia or "semanal",
        })

    db.commit()
    return alertas


@router.post("/api/admin/gestionar-cuota-vencida")
def gestionar_cuota_vencida(request: GestionCuotaVencidaRequest, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden gestionar cuotas vencidas")

    cuota = db.query(Cuota).filter(Cuota.id == request.cuota_id).first()
    if not cuota:
        raise HTTPException(status_code=404, detail="Cuota no encontrada")

    prestamo = db.query(Prestamo).filter(Prestamo.id == cuota.prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo no encontrado")

    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente or cliente.usuario_id != admin_id:
        raise HTTPException(status_code=403, detail="No tienes permiso para gestionar esta cuota")

    if request.accion == "dejar":
        cuota.atrasada = True
        db.commit()
        return {"status": "success", "mensaje": "Se dejó la cuota tal como está"}

    if request.accion == "rodar_cuota":
        dias_extra = {"semanal": 7, "quincenal": 15, "mensual": 30}.get(request.frecuencia, 7)
        nueva_fecha = (cuota.fecha_vencimiento + timedelta(days=dias_extra)) if cuota.fecha_vencimiento else date.today() + timedelta(days=dias_extra)
        cuota.fecha_vencimiento = nueva_fecha
        cuota.atrasada = False
        db.commit()
        return {"status": "success", "mensaje": f"Cuota rodada {dias_extra} días hasta {nueva_fecha}"}

    if request.accion == "aplicar_interes":
        if request.nuevo_porcentaje is None:
            raise HTTPException(status_code=400, detail="Debe indicar el porcentaje")
        porcentaje_anterior = prestamo.interes_porcentaje or 0.0
        prestamo.interes_porcentaje = request.nuevo_porcentaje
        if prestamo.deuda_restante is not None and prestamo.deuda_restante > 0:
            delta = request.nuevo_porcentaje - porcentaje_anterior
            if delta > 0:
                aumento = prestamo.deuda_restante * (delta / 100)
                prestamo.deuda_restante = prestamo.deuda_restante + aumento
                prestamo.total_deuda = (prestamo.total_deuda or 0.0) + aumento
        cuota.atrasada = True
        db.commit()
        return {"status": "success", "mensaje": f"Se ajustó el interés a {request.nuevo_porcentaje}%"}

    if request.accion == "aplazar_con_interes":
        if request.nuevo_porcentaje is None:
            raise HTTPException(status_code=400, detail="Debe indicar el porcentaje")
        dias_extra = {"semanal": 7, "quincenal": 15, "mensual": 30}.get(prestamo.frecuencia or "semanal", 7)
        nueva_fecha = (cuota.fecha_vencimiento + timedelta(days=dias_extra)) if cuota.fecha_vencimiento else date.today() + timedelta(days=dias_extra)
        cuota.fecha_vencimiento = nueva_fecha
        # Aplicar interés solo a esta cuota
        aumento = cuota.valor_cuota * (request.nuevo_porcentaje / 100)
        cuota.valor_cuota = round(cuota.valor_cuota + aumento, 2)
        cuota.valor_pendiente = round(cuota.valor_pendiente + aumento, 2)
        cuota.atrasada = False
        # Reflejar en el préstamo
        prestamo.deuda_restante = round((prestamo.deuda_restante or 0.0) + aumento, 2)
        prestamo.total_deuda = round((prestamo.total_deuda or 0.0) + aumento, 2)
        db.commit()
        return {"status": "success", "mensaje": f"Cuota aplazada {dias_extra} días con {request.nuevo_porcentaje}% de interés"}

    raise HTTPException(status_code=400, detail="Acción no soportada")


@router.post("/api/admin/editar-cliente")
async def editar_cliente_admin(request: Request, cliente_id: int, nombres: str = None, telefono: str = None, dia_cobro: str = None, activo: bool = None, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden editar clientes")

    cliente = db.query(Cliente).filter(Cliente.id == cliente_id, Cliente.usuario_id == admin_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    body = {}
    try:
        body = await request.json()
    except Exception:
        body = {}

    nombres = request.query_params.get("nombres") if request.query_params.get("nombres") is not None else (body.get("nombres") or nombres)
    telefono = request.query_params.get("telefono") if request.query_params.get("telefono") is not None else (body.get("telefono") or telefono)
    dia_cobro = request.query_params.get("dia_cobro") if request.query_params.get("dia_cobro") is not None else (body.get("dia_cobro") or dia_cobro)
    activo_raw = request.query_params.get("activo") if request.query_params.get("activo") is not None else body.get("activo")
    activo = _coerce_bool(activo_raw) if activo_raw is not None else activo

    if nombres:
        cliente.nombres = nombres
    if telefono:
        cliente.telefono = telefono
    if dia_cobro:
        cliente.dia_cobro = dia_cobro
    if activo is not None:
        cliente.activo = activo

    db.commit()
    db.refresh(cliente)

    return {"status": "success", "cliente_id": cliente.id, "mensaje": "Cliente actualizado"}


@router.post("/api/admin/eliminar-cliente")
def eliminar_cliente_admin(cliente_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden eliminar clientes")

    cliente = db.query(Cliente).filter(Cliente.id == cliente_id, Cliente.usuario_id == admin_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    # Obtener todos los préstamos del cliente
    prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == cliente.id).all()
    prestamo_ids = [p.id for p in prestamos]

    # Eliminar pagos de las cuotas
    if prestamo_ids:
        db.query(PagoCuota).filter(PagoCuota.prestamo_id.in_(prestamo_ids)).delete(synchronize_session=False)

    # Eliminar cuotas
    if prestamo_ids:
        db.query(Cuota).filter(Cuota.prestamo_id.in_(prestamo_ids)).delete(synchronize_session=False)

    # Eliminar préstamos
    for p in prestamos:
        db.delete(p)

    # Eliminar cliente
    db.delete(cliente)
    db.commit()

    return {"status": "success", "mensaje": "Cliente y todos sus datos eliminados permanentemente"}


@router.post("/api/admin/agregar-interes-mora")
def agregar_interes_mora(cuota_id: int, monto_interes: float, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    """
    Permite al administrador agregar un monto fijo de intereses de mora a una cuota.
    Actualiza la cuota y el préstamo relacionado (total_deuda y deuda_restante).
    """
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden aplicar intereses de mora")

    cuota = db.query(Cuota).filter(Cuota.id == cuota_id).first()
    if not cuota:
        raise HTTPException(status_code=404, detail="Cuota no encontrada")

    prestamo = db.query(Prestamo).filter(Prestamo.id == cuota.prestamo_id).first()
    if not prestamo:
        raise HTTPException(status_code=404, detail="Préstamo relacionado no encontrado")

    cliente = db.query(Cliente).filter(Cliente.id == prestamo.cliente_id).first()
    if not cliente or cliente.usuario_id != admin_id:
        raise HTTPException(status_code=403, detail="No tienes permiso para modificar esta cuota")

    # Aplicar intereses: aumentar valor_cuota y valor_pendiente en la cuota
    cuota.valor_cuota = (cuota.valor_cuota or 0.0) + monto_interes
    cuota.valor_pendiente = (cuota.valor_pendiente or 0.0) + monto_interes

    # Actualizar el préstamo: total_deuda y deuda_restante
    prestamo.total_deuda = (prestamo.total_deuda or 0.0) + monto_interes
    prestamo.deuda_restante = (prestamo.deuda_restante or 0.0) + monto_interes

    db.commit()

    return {"status": "success", "cuota_id": cuota.id, "monto_interes": monto_interes, "mensaje": "Interés de mora agregado"}

@router.post("/api/admin/asignar-cliente")
def asignar_cliente(cliente_id: int, trabajador_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden asignar clientes")
    
    # Verificar que el cliente existe
    cliente = db.query(Cliente).filter(Cliente.id == cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")
    
    # Verificar que el trabajador existe
    trabajador = db.query(Usuario).filter(
        Usuario.id == trabajador_id,
        Usuario.rol == RolUsuario.TRABAJADOR
    ).first()
    if not trabajador:
        raise HTTPException(status_code=404, detail="Trabajador no encontrado")
    
    # Este endpoint queda obsoleto: la asignación se hace por día.
    raise HTTPException(status_code=400, detail="Asignación directa de cliente a trabajador está obsoleta. Asigne el trabajador a un día con /api/admin/asignar-trabajador-dia")

@router.post("/api/admin/desasignar-cliente")
def desasignar_cliente(cliente_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden desasignar clientes")
    
    # Verificar que el cliente existe y pertenece a este admin
    cliente = db.query(Cliente).filter(Cliente.id == cliente_id, Cliente.usuario_id == admin_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")
    
    # Desasignar cliente
    cliente.trabajador_id = None
    db.commit()
    
    return {
        "status": "success",
        "mensaje": f"Cliente {cliente.nombres} desasignado"
    }

@router.get("/api/admin/clientes-sin-asignar")
def clientes_sin_asignar(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden acceder a esto")
    
    # Obtener clientes del admin cuyo día no tiene ningún trabajador asignado
    clientes = db.query(Cliente).filter(Cliente.activo == True, Cliente.usuario_id == admin_id).all()

    resultado = []
    for c in clientes:
        asignado = db.query(TrabajadorDia).filter(TrabajadorDia.dia == c.dia_cobro).first()
        if not asignado:
            resultado.append({
                "id": c.id,
                "nombres": c.nombres,
                "cedula": c.cedula,
                "telefono": c.telefono,
                "dia_cobro": c.dia_cobro,
                "fecha_creacion": c.fecha_creacion
            })

    return resultado
