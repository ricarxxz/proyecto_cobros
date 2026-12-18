from datetime import date, datetime, timedelta
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session
from sqlalchemy.sql import func

from app.core.access import verificar_acceso_cliente
from app.core.database import get_db
from app.core.prestamos import deuda_pendiente, recalcular_deuda_prestamo
from app.core.rutas import rutas_abiertas_del_usuario, tiene_ruta_abierta_hoy
from app.core.security import get_current_user, hash_password, verify_password
from app.models import *
from app.schemas import *
from app.utils.tiempo import hoy_colombia, rango_utc_del_dia
from app.utils.helpers import (
    _coerce_bool,
    calcular_cartulina,
    calcular_fecha_vencimiento,
    ruta_por_frecuencia,
)

router = APIRouter()


@router.post("/api/clientes/registrar")
def registrar_cliente(cliente: ClienteRegistro, current_user: Usuario = Depends(get_current_user),
                      db: Session = Depends(get_db)):
    admin_id = current_user.id
    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden registrar clientes")

    # Verificar si la cédula ya existe
    db_cliente = db.query(Cliente).filter(Cliente.cedula == cliente.cedula).first()
    if db_cliente and db_cliente.activo:
        raise HTTPException(status_code=400, detail="Cliente con esta cédula ya existe")

    nuevo_cliente = Cliente(
        nombres=cliente.nombres,
        cedula=cliente.cedula,
        telefono=cliente.telefono,
        usuario_id=admin_id,
        trabajador_id=None,  # Se asignará después
        dia_cobro=cliente.dia_cobro
    )
    db.add(nuevo_cliente)
    db.commit()
    db.refresh(nuevo_cliente)

    return {
        "status": "success",
        "cliente_id": nuevo_cliente.id,
        "mensaje": f"Cliente {cliente.nombres} registrado correctamente. Puede registrar el préstamo inmediatamente con /api/clientes/registrar-con-prestamo"
    }


@router.post("/api/clientes/registrar-rapido")
def registrar_cliente_rapido(
        datos: ClienteRegistroRapido,
        current_user: Usuario = Depends(get_current_user),
        db: Session = Depends(get_db),
):
    """Paso 1 del registro: crea el cliente con sus datos de ruta.

    La ruta se deduce de la frecuencia de cobro: diario/quincenal/mensual van a
    su propia ruta y los semanales al día de la semana indicado.
    """
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(
            status_code=403, detail="Solo administradores pueden registrar clientes"
        )

    db_cliente = db.query(Cliente).filter(Cliente.cedula == datos.cedula).first()
    if db_cliente and db_cliente.activo:
        raise HTTPException(status_code=400, detail="Cliente con esta cédula ya existe")

    ruta = ruta_por_frecuencia(datos.frecuencia, datos.dia_cobro)

    nuevo_cliente = Cliente(
        nombres=datos.nombres,
        cedula=datos.cedula,
        telefono=datos.telefono,
        usuario_id=admin_id,
        trabajador_id=None,
        dia_cobro=datos.dia_cobro,
        direccion=datos.direccion,
        barrio=datos.barrio,
        notas=datos.notas,
        frecuencia=datos.frecuencia or "semanal",
        ruta=ruta,
    )
    db.add(nuevo_cliente)
    db.commit()
    db.refresh(nuevo_cliente)

    return {
        "status": "success",
        "cliente_id": nuevo_cliente.id,
        "ruta": ruta,
        "mensaje": f"Cliente {nuevo_cliente.nombres} registrado correctamente",
    }


@router.post("/api/clientes/registrar-con-prestamo")
def registrar_cliente_con_prestamo(datos: ClientePrestamoRegistro, current_user: Usuario = Depends(get_current_user),
                                   db: Session = Depends(get_db)):
    """
    Registra un cliente Y crea un préstamo en una sola transacción.
    Solo para administradores.
    admin_id proviene del token autenticado.
    """
    admin_id = current_user.id

    # Verificar que el usuario que solicita es administrador
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden registrar clientes")

    # Verificar si la cédula ya existe
    db_cliente = db.query(Cliente).filter(Cliente.cedula == datos.cedula).first()
    if db_cliente and db_cliente.activo:
        raise HTTPException(status_code=400, detail="Cliente con esta cédula ya existe")

    hoy = hoy_colombia()
    if not tiene_ruta_abierta_hoy(db, admin, hoy):
        raise HTTPException(
            status_code=400,
            detail="Debes abrir una ruta de cobro hoy antes de generar un crédito.",
        )

    frec_str = datos.frecuencia.value if hasattr(datos.frecuencia, "value") else str(datos.frecuencia)
    ruta_cliente = ruta_por_frecuencia(frec_str, datos.dia_cobro)

    # Crear cliente
    nuevo_cliente = Cliente(
        nombres=datos.nombres,
        cedula=datos.cedula,
        telefono=datos.telefono,
        usuario_id=admin_id,
        trabajador_id=None,
        dia_cobro=datos.dia_cobro,
        frecuencia=frec_str,
        ruta=ruta_cliente,
    )
    db.add(nuevo_cliente)
    db.commit()
    db.refresh(nuevo_cliente)

    # Crear préstamo
    interes = datos.monto_prestado * (datos.interes_porcentaje / 100)
    total_deuda = datos.monto_prestado + interes
    if hasattr(datos, 'cobrar_cartulina') and not datos.cobrar_cartulina:
        valor_cartulina = 0.0
    elif getattr(datos, 'valor_cartulina', None) is not None:
        valor_cartulina = round(max(0.0, float(datos.valor_cartulina)), 2)
    else:
        valor_cartulina = calcular_cartulina(datos.monto_prestado)
    valor_cuota = total_deuda / datos.numero_cuotas

    nuevo_prestamo = Prestamo(
        cliente_id=nuevo_cliente.id,
        usuario_id=admin_id,
        monto_prestado=datos.monto_prestado,
        total_deuda=total_deuda,
        deuda_restante=total_deuda,
        interes_porcentaje=datos.interes_porcentaje,
        valor_cartulina=valor_cartulina,
        frecuencia=frec_str,
        ruta=ruta_cliente,
    )
    db.add(nuevo_prestamo)
    db.commit()
    db.refresh(nuevo_prestamo)

    # Crear cuotas
    for i in range(1, datos.numero_cuotas + 1):
        fecha_vencimiento = calcular_fecha_vencimiento(
            hoy, i, datos.frecuencia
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
        IngresoDia.usuario_id == admin_id,
        IngresoDia.fecha == hoy
    ).first()

    if not ingreso:
        ingreso = IngresoDia(usuario_id=admin_id, fecha=hoy)
        db.add(ingreso)

    if ingreso.ingreso_cartulinas is None:
        ingreso.ingreso_cartulinas = 0.0
    ingreso.ingreso_cartulinas += valor_cartulina
    if ingreso.ingreso_cuotas is None:
        ingreso.ingreso_cuotas = 0.0
    ingreso.total_ingresos = ingreso.ingreso_cuotas + ingreso.ingreso_cartulinas
    db.commit()

    valor_entregado = datos.monto_prestado - valor_cartulina
    return {
        "status": "success",
        "cliente_id": nuevo_cliente.id,
        "prestamo_id": nuevo_prestamo.id,
        "total_deuda": total_deuda,
        "valor_cartulina": valor_cartulina,
        "monto_prestado": datos.monto_prestado,
        "valor_entregado": valor_entregado,
        "deuda_anterior": 0.0,
        "total_entregado": valor_entregado,
        "valor_cuota": valor_cuota,
        "numero_cuotas": datos.numero_cuotas,
        "mensaje": f"Cliente {datos.nombres} registrado con préstamo de ${datos.monto_prestado}"
    }


@router.post("/api/admin/registrar-cliente-anterior")
def registrar_cliente_anterior(datos: ClienteAnteriorRegistro, current_user: Usuario = Depends(get_current_user),
                               db: Session = Depends(get_db)):
    admin_id = current_user.id
    admin = db.query(Usuario).filter(Usuario.id == admin_id).first()
    if not admin or admin.rol != RolUsuario.ADMINISTRADOR:
        raise HTTPException(status_code=403, detail="Solo administradores pueden registrar clientes anteriores")

    db_cliente = db.query(Cliente).filter(Cliente.cedula == datos.cedula).first()
    if db_cliente and db_cliente.activo:
        raise HTTPException(status_code=400, detail="Cliente con esta cédula ya existe")

    ruta_cliente = ruta_por_frecuencia(datos.frecuencia, datos.dia_cobro)
    nuevo_cliente = Cliente(
        nombres=datos.nombres,
        cedula=datos.cedula,
        telefono=datos.telefono,
        usuario_id=admin_id,
        trabajador_id=None,
        dia_cobro=datos.dia_cobro,
        frecuencia=datos.frecuencia,
        ruta=ruta_cliente,
    )
    db.add(nuevo_cliente)
    db.commit()
    db.refresh(nuevo_cliente)

    interes = datos.monto_prestado * (datos.interes_porcentaje / 100)
    total_deuda = datos.monto_prestado + interes
    valor_cartulina = calcular_cartulina(datos.monto_prestado)
    if not datos.cobrar_cartulina:
        valor_cartulina = 0.0

    fecha_prestamo = datos.fecha_prestamo or datetime.utcnow()

    nuevo_prestamo = Prestamo(
        cliente_id=nuevo_cliente.id,
        usuario_id=admin_id,
        monto_prestado=datos.monto_prestado,
        total_deuda=total_deuda,
        deuda_restante=total_deuda,
        interes_porcentaje=datos.interes_porcentaje,
        valor_cartulina=valor_cartulina,
        frecuencia=datos.frecuencia,
        ruta=ruta_cliente,
        fecha_prestamo=fecha_prestamo,
        pagado=True,
        fecha_finalizacion=datetime.utcnow()
    )
    db.add(nuevo_prestamo)
    db.commit()
    db.refresh(nuevo_prestamo)

    todas_pagadas = all(c.pagada for c in datos.cuotas)
    if not todas_pagadas:
        nuevo_prestamo.pagado = False
        nuevo_prestamo.fecha_finalizacion = None

    total_pagado = 0.0
    for c in datos.cuotas:
        fecha_venc = c.fecha_vencimiento if c.fecha_vencimiento else calcular_fecha_vencimiento(hoy_colombia(),
                                                                                                c.numero_cuota,
                                                                                                FrecuenciaCuota(
                                                                                                    datos.frecuencia))
        cuota_db = Cuota(
            prestamo_id=nuevo_prestamo.id,
            numero_cuota=c.numero_cuota,
            valor_cuota=c.valor_cuota,
            fecha_vencimiento=fecha_venc,
            pagada=c.pagada,
            valor_pagado=c.valor_pagado,
            valor_pendiente=max(0, c.valor_cuota - c.valor_pagado)
        )
        db.add(cuota_db)
        db.commit()
        db.refresh(cuota_db)

        fecha_pago_dt = datetime.combine(c.fecha_pago, datetime.min.time()) if c.fecha_pago else datetime.utcnow()

        if c.pagada and c.valor_pagado > 0:
            num_pagos = max(1, c.numero_pagos)
            pago_individual = round(c.valor_pagado / num_pagos, 2)
            for _ in range(num_pagos):
                pago_db = PagoCuota(
                    cuota_id=cuota_db.id,
                    prestamo_id=nuevo_prestamo.id,
                    cantidad_pagada=pago_individual,
                    usuario_id=admin_id,
                    fecha_pago=fecha_pago_dt
                )
                db.add(pago_db)
                total_pagado += pago_individual
        elif not c.pagada and c.valor_pagado > 0:
            pago_db = PagoCuota(
                cuota_id=cuota_db.id,
                prestamo_id=nuevo_prestamo.id,
                cantidad_pagada=c.valor_pagado,
                usuario_id=admin_id,
                fecha_pago=fecha_pago_dt
            )
            db.add(pago_db)
            total_pagado += c.valor_pagado

    db.commit()

    if total_pagado > 0:
        recalcular_deuda_prestamo(db, nuevo_prestamo)

    db.refresh(nuevo_prestamo)

    return {
        "status": "success",
        "cliente_id": nuevo_cliente.id,
        "prestamo_id": nuevo_prestamo.id,
        "total_deuda": total_deuda,
        "total_pagado": round(total_pagado, 2),
        "deuda_restante": nuevo_prestamo.deuda_restante,
        "valor_cartulina": valor_cartulina,
        "cuotas_creadas": len(datos.cuotas),
        "mensaje": f"Cliente anterior {datos.nombres} registrado con {len(datos.cuotas)} cuotas"
    }


@router.get("/api/clientes/por-ruta")
def clientes_por_ruta(
        ruta: str = None,
        frecuencia: str = None,
        q: str = None,
        fecha: date = None,
        current_user: Usuario = Depends(get_current_user),
        db: Session = Depends(get_db),
):
    """Clientes de una ruta con su deuda, cuotas y orden de visita.

    Solo incluye clientes cuya próxima cuota vence exactamente hoy (más los que ya
    pagaron hoy). Los vencidos de días anteriores van en la pestaña de Vencidas,
    y los de semanas futuras (ej. martes 22) aparecerán cuando llegue su fecha.
    """
    usuario = current_user
    claves = []

    hoy = fecha or hoy_colombia()
    inicio_utc, fin_utc = rango_utc_del_dia(hoy)

    if ruta == "todas" and current_user.rol == RolUsuario.ADMINISTRADOR:
        query = db.query(Cliente).filter(
            Cliente.activo == True,
            Cliente.usuario_id == usuario.id,
        )
    else:
        if ruta and ruta != "todas":
            claves = [ruta]
        else:
            claves = [
                r.clave
                for r in rutas_abiertas_del_usuario(db, usuario.id, hoy)
            ]

        if not claves:
            return []

        query = db.query(Cliente).filter(
            Cliente.activo == True,
            Cliente.usuario_id == (
                usuario.creado_por if usuario.rol == RolUsuario.TRABAJADOR and usuario.creado_por else usuario.id),
            Cliente.ruta.in_(claves),
        )

    if frecuencia and frecuencia.lower() != "todas":
        query = query.filter(Cliente.frecuencia == frecuencia.lower())

    if q:
        texto = f"%{q.strip().lower()}%"
        query = query.filter(
            db.or_(
                db.func.lower(Cliente.nombres).like(texto),
                Cliente.cedula.like(texto),
                db.func.lower(Cliente.barrio).like(texto),
            )
        )

    resultado = []
    for c in query.order_by(Cliente.orden).all():
        prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == c.id).all()
        pendientes = []
        for p in prestamos:
            if deuda_pendiente(db, p) > 0:
                pendientes.append(p)
        activos = pendientes[0] if pendientes else None

        capital = 0.0
        cuotas_totales = 0
        cuotas_pagadas = 0
        if activos is not None:
            todas = db.query(Cuota).filter(Cuota.prestamo_id == activos.id).all()
            cuotas_totales = len(todas)
            cuotas_pagadas = sum(1 for cu in todas if cu.pagada)
            capital = activos.monto_prestado or 0.0

        cuotas = []
        for p in pendientes:
            for cuota in db.query(Cuota).filter(Cuota.prestamo_id == p.id).all():
                if not cuota.pagada:
                    cuotas.append(
                        {
                            "id": cuota.id,
                            "numero": cuota.numero_cuota,
                            "valor": cuota.valor_cuota,
                            "pendiente": cuota.valor_pendiente,
                            "vencimiento": cuota.fecha_vencimiento,
                            "atrasada": cuota.atrasada,
                            "prestamo_id": p.id,
                        }
                    )
        cuotas.sort(key=lambda q: str(q["vencimiento"]))

        proxima = cuotas[0] if cuotas else None
        total_pendiente = round(sum(q["pendiente"] or 0 for q in cuotas), 2)

        pagado_hoy = (
                db.query(PagoCuota)
                .join(Prestamo, Prestamo.id == PagoCuota.prestamo_id)
                .filter(
                    Prestamo.cliente_id == c.id,
                    PagoCuota.fecha_pago >= inicio_utc,
                    PagoCuota.fecha_pago <= fin_utc,
                )
                .count()
                > 0
        )

        # Para trabajadores, filtrar por fecha: si no ha pagado hoy, solo mostrar si le toca hoy exacto.
        # Los vencidos de días anteriores van en la pestaña de Vencidas, y los de
        # próximas semanas (ej. martes 22) aparecerán cuando llegue su fecha.
        # El administrador ve todos los clientes de la ruta/día seleccionado aunque no les toque pagar ese día.
        if current_user.rol != RolUsuario.ADMINISTRADOR and not pagado_hoy:
            if proxima is None or proxima["vencimiento"] is None:
                continue
            venc = proxima["vencimiento"]
            fecha_venc = venc.date() if isinstance(venc, datetime) else venc
            if fecha_venc != hoy:
                continue

        resultado.append(
            {
                "id": c.id,
                "nombres": c.nombres,
                "cedula": c.cedula,
                "telefono": c.telefono,
                "direccion": c.direccion,
                "barrio": c.barrio,
                "notas": c.notas,
                "frecuencia": c.frecuencia or "semanal",
                "ruta": c.ruta,
                "dia_cobro": c.dia_cobro,
                "orden": c.orden,
                "deuda_total": total_pendiente,
                "cuotas_pendientes": len(cuotas),
                "proxima_cuota": proxima,
                "prestamo_id": activos.id if activos else None,
                "valor_cuota": round(total_pendiente / len(cuotas), 2) if cuotas else 0,
                "frecuencia_prestamo": (activos.frecuencia if activos else None),
                "pagado_hoy": pagado_hoy,
                "capital": round(capital, 2),
                "cuotas_totales": cuotas_totales,
                "cuotas_pagadas": cuotas_pagadas,
            }
        )

    return resultado


@router.get("/api/clientes/verificar-dia")
def verificar_dia_disponible(current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    usuario_id = current_user.id
    dias_map = {
        "monday": "lunes", "tuesday": "martes", "wednesday": "miércoles",
        "thursday": "jueves", "friday": "viernes", "saturday": "sábado", "sunday": "domingo"
    }
    today_spanish = dias_map.get(hoy_colombia().strftime("%A").lower(), hoy_colombia().strftime("%A").lower())
    dias_admin = [d[0] for d in db.query(AdminDiaRegistro.dia).filter(AdminDiaRegistro.admin_id == usuario_id).all()]
    if len(dias_admin) == 0:
        return {"disponible": True, "dia": today_spanish, "dias_bloqueados": []}
    return {"disponible": True, "dia": today_spanish, "dias_bloqueados": dias_admin}


@router.get("/api/clientes/buscar")
def buscar_cliente(cedula: str = None, nombre: str = None, current_user: Usuario = Depends(get_current_user),
                   db: Session = Depends(get_db)):
    """
    Si el usuario es trabajador, solo busca entre sus clientes asignados.
    Si es admin, busca entre todos los clientes.
    """
    usuario_id = current_user.id
    usuario = current_user

    query = db.query(Cliente).filter(Cliente.activo == True)

    if usuario and usuario.rol == RolUsuario.ADMINISTRADOR:
        query = query.filter(Cliente.usuario_id == usuario_id)
    elif usuario and usuario.rol == RolUsuario.TRABAJADOR:
        # El trabajador solo ve los clientes del admin que lo creó
        admin_id = usuario.creado_por
        if admin_id:
            query = query.filter(Cliente.usuario_id == admin_id)
        dias_asignados = [d[0] for d in
                          db.query(TrabajadorDia.dia).filter(TrabajadorDia.usuario_id == usuario_id).all()]
        if not dias_asignados:
            raise HTTPException(status_code=403, detail="No tienes días asignados")
        query = query.filter(Cliente.dia_cobro.in_(dias_asignados))

    if cedula:
        query = query.filter(Cliente.cedula == cedula)
    elif nombre:
        query = query.filter(Cliente.nombres.contains(nombre))
    else:
        raise HTTPException(status_code=400, detail="Debe proporcionar cédula o nombre")

    clientes = query.all()
    if not clientes:
        raise HTTPException(status_code=404, detail="No se encontraron clientes")

    return [
        {
            "id": c.id,
            "nombres": c.nombres,
            "cedula": c.cedula,
            "telefono": c.telefono,
            "usuario_id": c.usuario_id,
            "trabajador_id": c.trabajador_id,
            "dia_cobro": c.dia_cobro,
            "fecha_creacion": c.fecha_creacion,
            "activo": c.activo
        }
        for c in clientes
    ]


@router.get("/api/clientes/{cliente_id}")
def obtener_cliente(cliente_id: int, current_user: Usuario = Depends(get_current_user), db: Session = Depends(get_db)):
    """
    Obtiene detalles de un cliente.
    Los trabajadores solo pueden ver sus clientes asignados.
    Los admins solo ven sus propios clientes.
    """
    usuario_id = current_user.id
    cliente = db.query(Cliente).filter(Cliente.id == cliente_id).first()
    if not cliente:
        raise HTTPException(status_code=404, detail="Cliente no encontrado")

    verificar_acceso_cliente(db, cliente, current_user)

    # Obtener préstamos activos del cliente (los que tienen cuotas por pagar)
    prestamos_activos = [
        p for p in db.query(Prestamo).filter(Prestamo.cliente_id == cliente_id).all()
        if deuda_pendiente(db, p) > 0
    ]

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
        "prestamos_activos": [
            {
                "id": p.id,
                "cliente_id": p.cliente_id,
                "usuario_id": p.usuario_id,
                "monto_prestado": p.monto_prestado,
                "total_deuda": p.total_deuda,
                "deuda_restante": p.deuda_restante,
                "interes_porcentaje": p.interes_porcentaje,
                "valor_cartulina": p.valor_cartulina,
                "fecha_prestamo": p.fecha_prestamo,
                "pagado": p.pagado,
                "fecha_finalizacion": p.fecha_finalizacion
            }
            for p in prestamos_activos
        ]
    }


@router.get("/api/clientes/dia/{dia}")
def clientes_por_dia(dia: str, trabajador_id: int = None, current_user: Usuario = Depends(get_current_user),
                     db: Session = Depends(get_db)):
    """
    Obtiene clientes para un día específico.
    Si es trabajador, solo obtiene sus clientes si tiene asignado ese día.
    Si es admin, devuelve los clientes de ese día sin filtrar por trabajador.
    """
    usuario_id = current_user.id
    if usuario_id is not None:
        usuario = db.query(Usuario).filter(Usuario.id == usuario_id).first()
        if not usuario:
            raise HTTPException(status_code=404, detail="Usuario no encontrado")
        if usuario.rol == RolUsuario.TRABAJADOR:
            asignacion = db.query(TrabajadorDia).filter(TrabajadorDia.usuario_id == usuario_id,
                                                        TrabajadorDia.dia == dia).first()
            if not asignacion:
                raise HTTPException(status_code=403, detail="No tienes asignado este día")
            admin_id = usuario.creado_por
            clientes = db.query(Cliente).filter(Cliente.dia_cobro == dia, Cliente.activo == True,
                                                Cliente.usuario_id == admin_id).order_by(Cliente.orden).all()
        elif usuario.rol == RolUsuario.ADMINISTRADOR:
            clientes = db.query(Cliente).filter(Cliente.dia_cobro == dia, Cliente.activo == True,
                                                Cliente.usuario_id == usuario_id).order_by(Cliente.orden).all()
        else:
            raise HTTPException(status_code=403, detail="Usuario no válido")
    elif trabajador_id is not None:
        clientes = db.query(Cliente).filter(Cliente.dia_cobro == dia, Cliente.activo == True).order_by(
            Cliente.orden).all()
    else:
        raise HTTPException(status_code=400, detail="Debe proporcionar trabajador_id o usuario_id")

    result = []
    for c in clientes:
        prestamos = db.query(Prestamo).filter(Prestamo.cliente_id == c.id).all()
        deuda_total = round(sum(deuda_pendiente(db, p) for p in prestamos), 2)
        result.append({
            "id": c.id,
            "nombres": c.nombres,
            "cedula": c.cedula,
            "telefono": c.telefono,
            "dia_cobro": c.dia_cobro,
            "fecha_creacion": c.fecha_creacion,
            "deuda_total": deuda_total,
        })
    return result