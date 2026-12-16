import json
import os
import tempfile

import pytest

_DB_PATH = os.path.join(tempfile.gettempdir(), "cobros_backend_test.db").replace("\\", "/")
if os.path.exists(_DB_PATH):
    os.remove(_DB_PATH)
os.environ["DATABASE_URL"] = f"sqlite:///{_DB_PATH}"
os.environ.setdefault("SECRET_KEY", "test-secret")

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402

client = TestClient(app)


def auth_headers(session):
    return {"Authorization": f"Bearer {session['access_token']}"}


@pytest.fixture(scope="module")
def admin_session():
    resp = client.post(
        "/api/auth/registro",
        json={
            "nombres": "Admin Test",
            "email": "admin@test.com",
            "password": "secreto123",
        },
    )
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["rol"] == "administrador"

    login = client.post(
        "/api/auth/login",
        json={"email": "admin@test.com", "password": "secreto123"},
    )
    assert login.status_code == 200, login.text
    return login.json()


def test_root():
    resp = client.get("/")
    assert resp.status_code == 200
    assert "Servidor" in resp.json()["mensaje"]


def test_login_emite_token(admin_session):
    assert admin_session["token_type"] == "bearer"
    assert admin_session["access_token"]

    from app.core.security import decode_access_token

    payload = decode_access_token(admin_session["access_token"])
    assert payload["sub"] == str(admin_session["usuario_id"])


def test_endpoint_protegido_sin_token():
    resp = client.get("/api/admin/listar-clientes")
    assert resp.status_code == 401


def test_token_invalido():
    resp = client.get(
        "/api/admin/listar-clientes",
        headers={"Authorization": "Bearer token-invalido"},
    )
    assert resp.status_code == 401


def test_verificar_activo(admin_session):
    resp = client.get(
        "/api/auth/verificar-activo",
        headers=auth_headers(admin_session),
    )
    assert resp.status_code == 200
    assert resp.json()["activo"] is True


def test_listar_rutas_admin(admin_session):
    """GET /api/rutas con token de admin: 200 y las 10 rutas del sistema.

    Regresión: el router usaba RutaCobro sin importarlo y el endpoint
    respondía 500 (NameError) en producción.
    """
    resp = client.get("/api/rutas", headers=auth_headers(admin_session))
    assert resp.status_code == 200, resp.text
    rutas = resp.json()
    assert len(rutas) == 10
    assert all(
        {"clave", "nombre", "abierta", "totales"} <= set(r) for r in rutas
    )


def test_abrir_ruta_tolera_trabajador_vacio(admin_session):
    """Regresión: `trabajador_id=` vacío respondía 422 (validación de int)."""
    resp = client.post(
        "/api/rutas/diarios/abrir",
        headers=auth_headers(admin_session),
        params={"trabajador_id": "", "valor_base": 10000},
    )
    assert resp.status_code == 200, resp.text
    assert resp.json()["status"] == "success"


def test_abrir_ruta_de_otro_dia_se_rechaza(admin_session):
    """Solo se abre la ruta del día de hoy (martes → solo martes)."""
    from app.utils.tiempo import hoy_colombia

    dias = [
        "lunes",
        "martes",
        "miercoles",
        "jueves",
        "viernes",
        "sabado",
        "domingo",
    ]
    hoy = dias[hoy_colombia().weekday()]
    otro = next(d for d in dias if d != hoy)

    resp = client.post(
        f"/api/rutas/{otro}/abrir",
        headers=auth_headers(admin_session),
        params={"valor_base": 0},
    )
    assert resp.status_code == 400, resp.text


def test_registrar_trabajador(admin_session):
    resp = client.post(
        "/api/admin/registrar-trabajador",
        headers=auth_headers(admin_session),
        json={
            "nombres": "Trabajador Test",
            "email": "trabajador@test.com",
            "password": "secreto123",
        },
    )
    assert resp.status_code == 200, resp.text
    assert resp.json()["rol"] == "trabajador"


def test_listar_clientes_vacio(admin_session):
    resp = client.get(
        "/api/admin/listar-clientes",
        headers=auth_headers(admin_session),
    )
    assert resp.status_code == 200
    assert resp.json() == []


def test_registrar_cliente(admin_session):
    resp = client.post(
        "/api/clientes/registrar",
        headers=auth_headers(admin_session),
        json={
            "nombres": "Cliente Test",
            "cedula": "001-0000000-1",
            "telefono": "8090000000",
            "dia_cobro": "lunes",
        },
    )
    assert resp.status_code == 200, resp.text
    assert resp.json()["cliente_id"] == 1


def test_cliente_visible_para_admin(admin_session):
    resp = client.get(
        "/api/clientes/1",
        headers=auth_headers(admin_session),
    )
    assert resp.status_code == 200
    assert resp.json()["cliente"]["id"] == 1


def _crear_admin_directo(email, nombre):
    from app.core.database import SessionLocal
    from app.core.security import hash_password
    from app.models import RolUsuario, Usuario

    db = SessionLocal()
    try:
        admin = Usuario(
            nombre=nombre,
            email=email,
            password_hash=hash_password("secreto123"),
            rol=RolUsuario.ADMINISTRADOR,
        )
        db.add(admin)
        db.commit()
        db.refresh(admin)
        return admin.id
    finally:
        db.close()


def _crear_cliente_con_prestamo(admin_id, cedula, dia="lunes"):
    from datetime import date, timedelta

    from app.core.database import SessionLocal
    from app.models import Cliente, Cuota, Prestamo

    db = SessionLocal()
    try:
        cliente = Cliente(
            nombres="Cliente Ajeno",
            cedula=cedula,
            telefono="8091111111",
            usuario_id=admin_id,
            dia_cobro=dia,
        )
        db.add(cliente)
        db.commit()
        db.refresh(cliente)

        prestamo = Prestamo(
            cliente_id=cliente.id,
            usuario_id=admin_id,
            monto_prestado=1000.0,
            total_deuda=1200.0,
            deuda_restante=1200.0,
            interes_porcentaje=20.0,
            valor_cartulina=0.0,
            frecuencia="semanal",
        )
        db.add(prestamo)
        db.commit()
        db.refresh(prestamo)

        cuota = Cuota(
            prestamo_id=prestamo.id,
            numero_cuota=1,
            valor_cuota=300.0,
            fecha_vencimiento=date.today() + timedelta(days=7),
            valor_pendiente=300.0,
        )
        db.add(cuota)
        db.commit()
        db.refresh(cuota)
        return cliente.id, prestamo.id, cuota.id
    finally:
        db.close()


def _crear_cierre(admin_id):
    from datetime import date

    from app.core.database import SessionLocal
    from app.models import CierreDia

    db = SessionLocal()
    try:
        cierre = CierreDia(
            usuario_id=admin_id,
            fecha_cierre=date.today(),
            total_cuotas_pagadas=10.0,
            total_cartulinas=5.0,
            total_gastos=1.0,
            saldo_neto=14.0,
        )
        db.add(cierre)
        db.commit()
        db.refresh(cierre)
        return cierre.id
    finally:
        db.close()


def _trabajador_id(email):
    from app.core.database import SessionLocal
    from app.models import Usuario

    db = SessionLocal()
    try:
        return db.query(Usuario.id).filter(Usuario.email == email).scalar()
    finally:
        db.close()


def _login(email, password="secreto123"):
    resp = client.post(
        "/api/auth/login",
        json={"email": email, "password": password},
    )
    assert resp.status_code == 200, resp.text
    return resp.json()


@pytest.fixture
def admin_nuevo():
    """Administrador con sesión propia.

    El fixture `admin_session` es de módulo y su token deja de servir cuando
    otro test cambia la contraseña de ese usuario (el JWT lleva la huella de la
    contraseña). Estos tests necesitan un token intacto.
    """
    from datetime import datetime

    email = f"admin.deuda.{datetime.utcnow().timestamp()}@test.com"
    admin_id = _crear_admin_directo(email, "Admin Deuda")
    session = _login(email)
    return session


def _abrir_ruta_para(session, clave="diarios", valor_base=0):
    from app.core.database import SessionLocal
    from app.models import AperturaRuta
    from app.utils.tiempo import hoy_colombia

    db = SessionLocal()
    try:
        existe = (
            db.query(AperturaRuta)
            .filter(
                AperturaRuta.ruta == clave,
                AperturaRuta.fecha == hoy_colombia(),
                AperturaRuta.cerrada == False,
            )
            .first()
        )
        if existe:
            existe.cerrada = True
            db.commit()
    finally:
        db.close()

    resp = client.post(
        f"/api/rutas/{clave}/abrir",
        headers=auth_headers(session),
        params={"trabajador_id": "", "valor_base": valor_base},
    )
    assert resp.status_code == 200, resp.text


def test_admin_no_accede_datos_de_otra_cuenta(admin_session):
    admin2_id = _crear_admin_directo("admin2@test.com", "Admin Dos")
    cliente_id, prestamo_id, cuota_id = _crear_cliente_con_prestamo(
        admin2_id, "002-0000000-2"
    )
    headers = auth_headers(admin_session)

    assert client.get(f"/api/reportes/cliente/{cliente_id}", headers=headers).status_code == 403
    assert client.get(f"/api/prestamos/{prestamo_id}", headers=headers).status_code == 403
    assert client.get(f"/api/clientes/{cliente_id}", headers=headers).status_code == 403
    assert client.post(
        "/api/cobros/registrar-pago",
        headers=headers,
        json={"cuota_id": cuota_id, "cantidad_pagada": 100.0},
    ).status_code == 403
    assert client.post(
        "/api/cobros/gestionar-cuota",
        headers=headers,
        params={"cuota_id": cuota_id, "accion": "aplazar"},
    ).status_code == 403


def test_historial_cierres_solo_de_la_cuenta(admin_session):
    admin3_id = _crear_admin_directo("admin3@test.com", "Admin Tres")
    cierre_id = _crear_cierre(admin3_id)

    resp = client.get(
        "/api/cierre-dia/historial",
        headers=auth_headers(admin_session),
    )
    assert resp.status_code == 200
    assert all(c["usuario_id"] == admin_session["usuario_id"] for c in resp.json())
    assert cierre_id not in [c["id"] for c in resp.json()]


def test_historial_cierres_incluye_campos_del_resumen(admin_session):
    """El historial debe traer los campos que la pantalla Resumen muestra.

    Antes no devolvía ruta/base_total/base_final/prestamos_total y la UI
    los pintaba como "$0".
    """
    cierre_id = _crear_cierre(admin_session["usuario_id"])

    resp = client.get(
        "/api/cierre-dia/historial",
        headers=auth_headers(admin_session),
    )
    assert resp.status_code == 200
    cierre = next(c for c in resp.json() if c["id"] == cierre_id)
    for campo in ("ruta", "base_total", "base_final", "prestamos_total", "nota"):
        assert campo in cierre


def test_trabajador_solo_clientes_de_su_cuenta_y_dia(admin_session):
    trabajador_id = _trabajador_id("trabajador@test.com")
    assert trabajador_id is not None
    resp = client.post(
        "/api/admin/asignar-trabajador-dia",
        headers=auth_headers(admin_session),
        params={"trabajador_id": trabajador_id, "dia": "lunes"},
    )
    assert resp.status_code == 200, resp.text
    worker_headers = auth_headers(_login("trabajador@test.com"))

    # Cliente propio del admin en un día asignado: permitido.
    assert client.get("/api/clientes/1", headers=worker_headers).status_code == 200

    # Cliente de otro admin en el mismo día asignado: prohibido.
    admin4_id = _crear_admin_directo("admin4@test.com", "Admin Cuatro")
    cliente_id, prestamo_id, cuota_id = _crear_cliente_con_prestamo(
        admin4_id, "004-0000000-4", dia="lunes"
    )
    assert client.get(f"/api/clientes/{cliente_id}", headers=worker_headers).status_code == 403
    assert client.get(f"/api/reportes/cliente/{cliente_id}", headers=worker_headers).status_code == 403
    assert client.get(f"/api/prestamos/{prestamo_id}", headers=worker_headers).status_code == 403
    assert client.post(
        "/api/cobros/registrar-pago",
        headers=worker_headers,
        json={"cuota_id": cuota_id, "cantidad_pagada": 50.0},
    ).status_code == 403


def test_admin_puede_renovar_prestamo(admin_session):
    resp = client.post(
        "/api/prestamos/renovar",
        headers=auth_headers(admin_session),
        json={
            "cliente_id": 1,
            "monto_prestado": 1000.0,
            "interes_porcentaje": 20.0,
            "numero_cuotas": 4,
            "frecuencia": "semanal",
            "cobrar_cartulina": True,
        },
    )
    assert resp.status_code == 200, resp.text
    assert resp.json()["status"] == "success"


def test_forgot_password_respuesta_generica():
    resp = client.post(
        "/api/auth/forgot-password",
        json={"email": "no-existe@test.com"},
    )
    assert resp.status_code == 200
    assert "Si el correo" in resp.json()["mensaje"]


def test_recuperacion_flujo_completo(admin_session, monkeypatch):
    import app.routers.auth as auth_module

    enviados = []

    def fake_enviar(destino, nombre, codigo, minutos):
        enviados.append(
            {
                "destino": destino,
                "nombre": nombre,
                "codigo": codigo,
                "minutos": minutos,
            }
        )

    monkeypatch.setattr(auth_module, "enviar_codigo_recuperacion", fake_enviar)

    resp = client.post(
        "/api/auth/forgot-password",
        json={"email": "Admin@Test.com"},
    )
    assert resp.status_code == 200
    assert len(enviados) == 1
    assert enviados[0]["destino"] == "admin@test.com"
    assert enviados[0]["minutos"] == 15

    codigo = enviados[0]["codigo"]
    assert len(codigo) == 6 and codigo.isdigit()

    incorrecto = "000000" if codigo != "000000" else "111111"
    bad = client.post(
        "/api/auth/reset-password",
        json={
            "email": "admin@test.com",
            "codigo": incorrecto,
            "nueva_password": "nueva123",
        },
    )
    assert bad.status_code == 400

    ok = client.post(
        "/api/auth/reset-password",
        json={
            "email": "admin@test.com",
            "codigo": codigo,
            "nueva_password": "nueva123",
        },
    )
    assert ok.status_code == 200

    login = client.post(
        "/api/auth/login",
        json={"email": "admin@test.com", "password": "nueva123"},
    )
    assert login.status_code == 200

    reutilizado = client.post(
        "/api/auth/reset-password",
        json={
            "email": "admin@test.com",
            "codigo": codigo,
            "nueva_password": "otra123",
        },
    )
    assert reutilizado.status_code == 400

    # B1: el token emitido antes del cambio deja de ser válido.
    viejo = client.get(
        "/api/auth/verificar-activo",
        headers=auth_headers(admin_session),
    )
    assert viejo.status_code == 401


def test_password_rechaza_mas_de_72_bytes():
    from app.core.security import hash_password, verify_password

    with pytest.raises(ValueError):
        hash_password("a" * 73)

    hashed = hash_password("clave-segura")
    assert verify_password("clave-segura", hashed) is True
    assert verify_password("otra-clave", hashed) is False
    assert verify_password("a" * 73, hashed) is False


def test_plantilla_correo_html():
    from app.services.email import _texto_plano, render_password_reset

    html = render_password_reset("Ana <Pérez>", "123456", 15)
    assert "123456" in html
    assert "Ana &lt;Pérez&gt;" in html
    assert "15 minutos" in html
    assert "$" not in html

    texto = _texto_plano("Ana", "123456", 15)
    assert "123456" in texto
    assert "15 minutos" in texto


def test_envio_correo_usa_api_brevo(monkeypatch):
    import app.services.email as email_module

    capturadas = {}

    class _Respuesta:
        status = 201

        def read(self):
            return b'{"messageId":"<abc@brevo>"}'

        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

    def _fake_urlopen(peticion, timeout=None):
        capturadas["url"] = peticion.full_url
        capturadas["headers"] = {k.lower(): v for k, v in peticion.headers.items()}
        capturadas["payload"] = json.loads(peticion.data.decode("utf-8"))
        return _Respuesta()

    monkeypatch.setattr(email_module, "BREVO_API_KEY", "clave-de-prueba")
    monkeypatch.setattr(email_module, "BREVO_SMTP_USER", "")
    monkeypatch.setattr(email_module, "BREVO_SMTP_PASSWORD", "")
    monkeypatch.setattr(email_module, "EMAIL_FROM", "remitente@example.com")
    monkeypatch.setattr(email_module, "urlopen", _fake_urlopen)

    email_module.enviar_correo(
        "destino@example.com", "Asunto", "texto plano", "<p>html</p>"
    )

    assert capturadas["url"].startswith("https://api.brevo.com")
    assert capturadas["headers"]["api-key"] == "clave-de-prueba"
    assert capturadas["payload"]["to"][0]["email"] == "destino@example.com"
    assert capturadas["payload"]["sender"]["email"] == "remitente@example.com"
    assert capturadas["payload"]["subject"] == "Asunto"
    assert capturadas["payload"]["textContent"] == "texto plano"
    assert capturadas["payload"]["htmlContent"] == "<p>html</p>"


def test_envio_correo_api_falla_no_cae_a_smtp(monkeypatch):
    import app.services.email as email_module

    def _api_falla(peticion, timeout=None):
        raise RuntimeError("Brevo API respondió 400")

    def _smtp_no_deberia(*args, **kwargs):
        raise AssertionError("no debe intentarse el envio por SMTP")

    monkeypatch.setattr(email_module, "BREVO_API_KEY", "clave-de-prueba")
    monkeypatch.setattr(email_module, "BREVO_SMTP_USER", "usuario")
    monkeypatch.setattr(email_module, "BREVO_SMTP_PASSWORD", "clave")
    monkeypatch.setattr(email_module, "EMAIL_FROM", "remitente@example.com")
    monkeypatch.setattr(email_module, "urlopen", _api_falla)
    monkeypatch.setattr(email_module, "_enviar_por_smtp", _smtp_no_deberia)

    with pytest.raises(RuntimeError):
        email_module.enviar_correo("destino@example.com", "Asunto", "texto")


def test_envio_correo_sin_configuracion(monkeypatch):
    import app.services.email as email_module

    monkeypatch.setattr(email_module, "BREVO_API_KEY", "")
    monkeypatch.setattr(email_module, "BREVO_SMTP_USER", "")
    monkeypatch.setattr(email_module, "BREVO_SMTP_PASSWORD", "")
    monkeypatch.setattr(email_module, "EMAIL_FROM", "remitente@example.com")

    with pytest.raises(email_module.EmailConfigurationError):
        email_module.enviar_correo("destino@example.com", "Asunto", "texto")


def test_envio_correo_sin_remitente(monkeypatch):
    import app.services.email as email_module

    monkeypatch.setattr(email_module, "BREVO_API_KEY", "clave-de-prueba")
    monkeypatch.setattr(email_module, "EMAIL_FROM", "")

    with pytest.raises(email_module.EmailConfigurationError):
        email_module.enviar_correo("destino@example.com", "Asunto", "texto")


def test_ping_responde_ok():
    resp = client.get("/ping")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"


def _prestamo_con_cuotas(admin_id, cedula, numero_cuotas=3, valor_cuota=100.0):
    """Crea un cliente con un préstamo pagable cuota a cuota."""
    from datetime import date, timedelta

    from app.core.database import SessionLocal
    from app.models import Cliente, Cuota, Prestamo

    db = SessionLocal()
    try:
        cliente = Cliente(
            nombres="Cliente Deuda",
            cedula=cedula,
            telefono="8092222222",
            usuario_id=admin_id,
            dia_cobro="lunes",
        )
        db.add(cliente)
        db.commit()
        db.refresh(cliente)

        total = valor_cuota * numero_cuotas
        prestamo = Prestamo(
            cliente_id=cliente.id,
            usuario_id=admin_id,
            monto_prestado=total,
            total_deuda=total,
            deuda_restante=total,
            interes_porcentaje=0.0,
            valor_cartulina=0.0,
            frecuencia="semanal",
        )
        db.add(prestamo)
        db.commit()
        db.refresh(prestamo)

        for i in range(1, numero_cuotas + 1):
            db.add(
                Cuota(
                    prestamo_id=prestamo.id,
                    numero_cuota=i,
                    valor_cuota=valor_cuota,
                    fecha_vencimiento=date.today() + timedelta(days=7 * i),
                    valor_pendiente=valor_cuota,
                )
            )
        db.commit()
        return cliente.id, prestamo.id
    finally:
        db.close()


def test_pagar_todas_las_cuotas_cierra_el_prestamo(admin_nuevo):
    """Regresión: pagar todo debe dejar el préstamo sin deuda y no activo.

    Antes el recálculo usaba un SUM sobre la BD con autoflush=False, así que
    leía el estado previo al pago y el préstamo quedaba con deuda y activo.
    """
    from app.core.database import SessionLocal
    from app.models import Cuota, Prestamo

    cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "900001", numero_cuotas=3, valor_cuota=100.0
    )

    db = SessionLocal()
    try:
        cuotas = (
            db.query(Cuota)
            .filter(Cuota.prestamo_id == prestamo_id)
            .order_by(Cuota.numero_cuota)
            .all()
        )
        ids = [c.id for c in cuotas]
    finally:
        db.close()

    _abrir_ruta_para(admin_nuevo)
    for cuota_id in ids:
        resp = client.post(
            "/api/cobros/registrar-pago",
            headers=auth_headers(admin_nuevo),
            json={"cuota_id": cuota_id, "cantidad_pagada": 100.0},
        )
        assert resp.status_code == 200, resp.text

    db = SessionLocal()
    try:
        prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
        assert prestamo.deuda_restante == 0
        assert prestamo.pagado is True
        assert prestamo.fecha_finalizacion is not None
    finally:
        db.close()

    # El reporte del cliente tampoco debe mostrar deuda ni préstamos activos.
    reporte = client.get(
        f"/api/reportes/cliente/{cliente_id}",
        headers=auth_headers(admin_nuevo),
    )
    assert reporte.status_code == 200
    resumen = reporte.json()["resumen"]
    assert resumen["deuda_total"] == 0
    assert resumen["prestamos_completos"] == resumen["total_prestamos"]


def test_reporte_ignora_flag_desfasado(admin_nuevo):
    """El reporte se calcula desde las cuotas, no desde un flag desactualizado."""
    from app.core.database import SessionLocal
    from app.models import Prestamo

    cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "900002", numero_cuotas=2, valor_cuota=100.0
    )

    db = SessionLocal()
    try:
        prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
        prestamo.pagado = False
        prestamo.deuda_restante = 999.0
        db.commit()
    finally:
        db.close()

    reporte = client.get(
        f"/api/reportes/cliente/{cliente_id}",
        headers=auth_headers(admin_nuevo),
    )
    assert reporte.status_code == 200
    resumen = reporte.json()["resumen"]
    assert resumen["deuda_total"] == 200.0
    assert resumen["prestamos_completos"] == 0


def test_renovar_cierra_las_cuotas_del_prestamo_anterior(admin_nuevo):
    """Al renovar, el préstamo anterior no debe quedar con cuotas pendientes."""
    from app.core.database import SessionLocal
    from app.models import Cuota, Prestamo

    cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "900003", numero_cuotas=2, valor_cuota=100.0
    )

    # Sin ruta abierta no se puede renovar ni crear crédito.
    sin_ruta = client.post(
        "/api/prestamos/renovar",
        headers=auth_headers(admin_nuevo),
        json={
            "cliente_id": cliente_id,
            "monto_prestado": 500.0,
            "interes_porcentaje": 0.0,
            "numero_cuotas": 2,
            "frecuencia": "semanal",
            "cobrar_cartulina": False,
        },
    )
    assert sin_ruta.status_code == 400

    _abrir_ruta_para(admin_nuevo)
    resp = client.post(
        "/api/prestamos/renovar",
        headers=auth_headers(admin_nuevo),
        json={
            "cliente_id": cliente_id,
            "monto_prestado": 500.0,
            "interes_porcentaje": 0.0,
            "numero_cuotas": 2,
            "frecuencia": "semanal",
            "cobrar_cartulina": False,
        },
    )
    assert resp.status_code == 200, resp.text

    db = SessionLocal()
    try:
        pendientes = (
            db.query(Cuota)
            .filter(Cuota.prestamo_id == prestamo_id, Cuota.pagada == False)
            .count()
        )
        assert pendientes == 0
        anterior = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
        assert anterior.pagado is True
        assert anterior.deuda_restante == 0
    finally:
        db.close()


def test_simular_interes_mora_no_escribe(admin_nuevo):
    """La simulación devuelve el plan pero no modifica nada."""
    from app.core.database import SessionLocal
    from app.models import Prestamo

    _cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "910001", numero_cuotas=2, valor_cuota=100.0
    )

    resp = client.post(
        "/api/cobros/simular-interes-mora",
        headers=auth_headers(admin_nuevo),
        json={
            "prestamo_id": prestamo_id,
            "porcentaje": 20,
            "numero_cuotas": 2,
            "frecuencia": "semanal",
            "dia_semana": "lunes",
        },
    )
    assert resp.status_code == 200, resp.text
    plan = resp.json()["plan"]
    assert plan["deuda_actual"] == 200.0
    assert plan["monto_interes"] == 40.0
    assert plan["deuda_nueva"] == 240.0
    assert len(plan["plan"]) == 2

    db = SessionLocal()
    try:
        prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
        assert prestamo.deuda_restante == 200.0
        assert prestamo.total_deuda == 200.0
    finally:
        db.close()


def test_aplicar_interes_mora_replanifica(admin_nuevo):
    """Aplicar el interés reemplaza las cuotas pendientes por el plan."""
    from datetime import date

    from app.core.database import SessionLocal
    from app.models import Cuota, InteresMora, Prestamo

    _cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "910002", numero_cuotas=3, valor_cuota=100.0
    )

    resp = client.post(
        "/api/cobros/aplicar-interes-mora",
        headers=auth_headers(admin_nuevo),
        json={
            "prestamo_id": prestamo_id,
            "porcentaje": 20,
            "numero_cuotas": 2,
            "frecuencia": "semanal",
            "dia_semana": "lunes",
        },
    )
    assert resp.status_code == 200, resp.text
    plan = resp.json()["plan"]
    assert plan["deuda_nueva"] == 360.0
    assert plan["monto_interes"] == 60.0

    db = SessionLocal()
    try:
        prestamo = db.query(Prestamo).filter(Prestamo.id == prestamo_id).first()
        # Las cuotas viejas quedan sustituidas y las nuevas son las vigentes.
        sustituidas = (
            db.query(Cuota)
            .filter(Cuota.prestamo_id == prestamo_id, Cuota.estado == "sustituida")
            .count()
        )
        vigentes = (
            db.query(Cuota)
            .filter(
                Cuota.prestamo_id == prestamo_id,
                Cuota.estado == "vigente",
                Cuota.pagada == False,
            )
            .all()
        )
        assert sustituidas == 3
        assert len(vigentes) == 2
        assert sum(c.valor_cuota for c in vigentes) == 360.0
        assert prestamo.deuda_restante == 360.0
        assert prestamo.total_deuda == 360.0
        assert prestamo.pagado is False

        # La primera cuota vence en el próximo lunes.
        primera = min(vigentes, key=lambda c: c.numero_cuota)
        assert primera.fecha_vencimiento.weekday() == 0
        assert primera.fecha_vencimiento >= date.today()

        # Queda registrado el movimiento.
        registro = (
            db.query(InteresMora).filter(InteresMora.prestamo_id == prestamo_id).first()
        )
        assert registro is not None
        assert registro.porcentaje == 20
        assert registro.monto_interes == 60.0
        assert registro.dia_semana == "lunes"
        assert registro.numero_cuotas == 2
    finally:
        db.close()


def test_reporte_incluye_detalle_por_prestamo(admin_nuevo):
    """El reporte trae el detalle de cada préstamo (para el historial)."""
    from datetime import date, timedelta

    from app.core.database import SessionLocal
    from app.models import Cuota, Prestamo

    cliente_id, prestamo_id = _prestamo_con_cuotas(
        admin_nuevo["usuario_id"], "910003", numero_cuotas=2, valor_cuota=100.0
    )

    # Una cuota vencida por fecha (sin marcarla atrasada).
    db = SessionLocal()
    try:
        cuota = (
            db.query(Cuota)
            .filter(Cuota.prestamo_id == prestamo_id)
            .order_by(Cuota.numero_cuota)
            .first()
        )
        cuota.fecha_vencimiento = date.today() - timedelta(days=10)
        db.commit()
    finally:
        db.close()

    resp = client.get(
        f"/api/reportes/cliente/{cliente_id}",
        headers=auth_headers(admin_nuevo),
    )
    assert resp.status_code == 200, resp.text
    historial = resp.json()["historial_prestamos"]
    prestamo = next(p for p in historial if p["prestamo_id"] == prestamo_id)
    assert prestamo["total_cuotas"] == 2
    assert prestamo["cuotas_pendientes"] == 2
    assert prestamo["cuotas_atrasadas"] == 1
    assert prestamo["progreso"] == 0
    assert prestamo["estado"] if "estado" in prestamo else True
    assert prestamo["cuotas"][0]["atrasada"] is True
    assert prestamo["cuotas"][0]["estado"] == "vigente"
    assert prestamo["intereses"] == []


def test_credito_y_cartulina_requieren_ruta_abierta_y_suman_en_ruta(admin_nuevo):
    """Crear crédito y registrar cartulina exigen ruta abierta y suman en el cuadre."""
    from app.utils.tiempo import hoy_colombia

    dias = [
        "lunes",
        "martes",
        "miercoles",
        "jueves",
        "viernes",
        "sabado",
        "domingo",
    ]
    hoy_clave = dias[hoy_colombia().weekday()]

    # Registrar cliente primero
    rc = client.post(
        "/api/clientes/registrar-rapido",
        headers=auth_headers(admin_nuevo),
        json={
            "nombres": "Cliente Ruta Hoy",
            "cedula": "920001",
            "telefono": "3001234567",
            "frecuencia": "semanal",
            "dia_cobro": hoy_clave,
        },
    )
    assert rc.status_code == 200, rc.text
    cid = rc.json()["cliente_id"]

    # Sin ruta abierta, crear crédito falla con 400
    fail_loan = client.post(
        "/api/prestamos/crear",
        headers=auth_headers(admin_nuevo),
        json={
            "cliente_id": cid,
            "monto_prestado": 100000.0,
            "interes_porcentaje": 20.0,
            "numero_cuotas": 10,
            "frecuencia": "semanal",
            "cobrar_cartulina": True,
        },
    )
    assert fail_loan.status_code == 400

    # Abrir la ruta de hoy
    _abrir_ruta_para(admin_nuevo, clave=hoy_clave, valor_base=200000)

    # Crear crédito ahora sí funciona y suma prestado + cartulina en la ruta de hoy
    ok_loan = client.post(
        "/api/prestamos/crear",
        headers=auth_headers(admin_nuevo),
        json={
            "cliente_id": cid,
            "monto_prestado": 100000.0,
            "interes_porcentaje": 20.0,
            "numero_cuotas": 10,
            "frecuencia": "semanal",
            "cobrar_cartulina": True,
        },
    )
    assert ok_loan.status_code == 200, ok_loan.text
    assert ok_loan.json()["valor_cartulina"] == 5000.0

    rutas = client.get("/api/rutas", headers=auth_headers(admin_nuevo)).json()
    ruta_hoy = next(r for r in rutas if r["clave"] == hoy_clave)
    assert ruta_hoy["puede_abrirse_hoy"] is True
    assert ruta_hoy["abierta"] is True
    assert ruta_hoy["totales"]["prestamos_total"] >= 100000.0
    assert ruta_hoy["totales"]["cartulinas_total"] >= 5000.0


def test_gastos_en_ruta_y_eliminacion(admin_nuevo):
    """Los gastos registrados aparecen en totales_ruta y se pueden eliminar."""
    from app.utils.tiempo import hoy_colombia

    _abrir_ruta_para(admin_nuevo, clave="diarios", valor_base=100000)

    reg = client.post(
        "/api/gastos/registrar",
        headers=auth_headers(admin_nuevo),
        json={
            "concepto": "Gasolina moto",
            "valor": 15000,
            "categoria": "Combustible",
            "ruta": "diarios",
            "fecha": hoy_colombia().isoformat(),
        },
    )
    assert reg.status_code == 200, reg.text
    gasto_id = reg.json()["gasto_id"]

    rutas = client.get(
        "/api/rutas",
        headers=auth_headers(admin_nuevo),
        params={"fecha": hoy_colombia().isoformat()},
    ).json()
    diarios = next(r for r in rutas if r["clave"] == "diarios")
    assert diarios["totales"]["gastos_total"] >= 15000
    assert any(g["id"] == gasto_id for g in diarios["totales"]["gastos"])

    dele = client.post(
        f"/api/gastos/{gasto_id}/eliminar",
        headers=auth_headers(admin_nuevo),
    )
    assert dele.status_code == 200, dele.text

    rutas2 = client.get(
        "/api/rutas",
        headers=auth_headers(admin_nuevo),
        params={"fecha": hoy_colombia().isoformat()},
    ).json()
    diarios2 = next(r for r in rutas2 if r["clave"] == "diarios")
    assert all(g["id"] != gasto_id for g in diarios2["totales"]["gastos"])
