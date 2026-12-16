# Sistema de Cobros

Aplicación para la gestión de cobros: **backend** en Python (FastAPI + SQLAlchemy + PostgreSQL) y **frontend** en Flutter.

## Estructura del proyecto

```
proyecto_cobros/
├── backend_cobros/            # API REST (Python / FastAPI)
│   ├── main.py                # Shim de compatibilidad (uvicorn main:app)
│   ├── app/                   # Aplicación modular
│   │   ├── main.py            # create_app()
│   │   ├── core/             # config, database, security (JWT)
│   │   ├── models/           # Modelos SQLAlchemy
│   │   ├── schemas/          # Esquemas Pydantic
│   │   ├── routers/          # Endpoints por dominio
│   │   └── utils/            # Helpers de cálculo
│   ├── tests/                 # Pruebas con pytest
│   ├── alembic/               # Migraciones de base de datos
│   ├── requirements.txt       # Dependencias de producción
│   ├── requirements-dev.txt   # Dependencias de desarrollo (pytest/httpx)
│   ├── .env.example           # Variables de entorno de ejemplo
│   └── runtime.txt
├── frontend_cobros/
│   └── app_cobros/            # App Flutter (Android / iOS / Web / Desktop)
│       └── lib/               # Código Dart
├── Procfile                   # Comando de arranque para Render
└── runtime.txt
```

## Requisitos y herramientas

| Herramienta | Versión / uso |
| --- | --- |
| **Python** | 3.12 (backend) |
| **Flutter SDK** | 3.41 o superior (Dart 3.11+) |
| **JDK** | 17 o superior (Gradle compila con Java 17) |
| **Android SDK** | platform-tools, emulator, platforms y build-tools |
| **PostgreSQL** | Base de datos (el proyecto usa Neon) |
| **Git** | Control de versiones |
| **PowerShell** | 5.1+ (comandos de esta guía) |
| **Brevo (SMTP)** | Opcional: envío del correo de recuperación de contraseña |
| **Render** | Opcional: despliegue del backend |

Editor recomendado: VS Code o Android Studio (Android Studio no es obligatorio; el emulador se puede crear por línea de comandos).

---

## Backend

```powershell
cd backend_cobros

# 1. Crear y activar el entorno virtual
python -m venv venv
.\venv\Scripts\Activate.ps1

# 2. Instalar dependencias
pip install -r requirements.txt

# 3. Configurar variables de entorno
Copy-Item .env.example .env
# Edita .env y coloca tu DATABASE_URL real
```

Contenido del `.env`:

```
DATABASE_URL=postgresql://usuario:password@host:puerto/database
SECRET_KEY=una-clave-larga-y-aleatoria
ACCESS_TOKEN_EXPIRE_MINUTES=480
CORS_ORIGINS=*
```

Arrancar el servidor:

```powershell
uvicorn main:app --reload --host 0.0.0.0 --port 8001
```

- API: http://localhost:8001
- Documentación interactiva (Swagger): http://localhost:8001/docs

> La variable `DATABASE_URL` es obligatoria; el backend no arranca si no está definida.

### Seguridad (JWT)

`POST /api/auth/login` devuelve un `access_token`. Todos los demás endpoints requieren el header:

```
Authorization: Bearer <access_token>
```

El frontend ya envía este header automáticamente (`lib/api_client.dart`).

### Pruebas

```powershell
pip install -r requirements-dev.txt
python -m pytest tests -q
```

### Migraciones de base de datos (Alembic)

Alembic mantiene un historial versionado del esquema. No usa `makemigrations` (eso es Django);
el equivalente es `revision --autogenerate`, que compara tus modelos con la base de datos real.

**Dónde va cada cosa**

- Modelos (tablas): `backend_cobros/app/models/__init__.py` (cada clase que herede de `Base`).
- Migraciones generadas: `backend_cobros/alembic/versions/` (no renombres los archivos).
- Configuración: `backend_cobros/alembic.ini` y `backend_cobros/alembic/env.py`.
- La URL se toma de `DATABASE_URL` (tu `.env`), no se escribe en `alembic.ini`.

**Requisitos**

```powershell
cd backend_cobros
.\venv\Scripts\Activate.ps1
```

> Si no activas el venv, usa `.\venv\Scripts\python.exe -m alembic ...` en lugar de `alembic ...`.

**Flujo típico al cambiar el esquema**

1. Edita/crea el modelo en `app/models/__init__.py`:

   ```python
   class Nota(Base):
       __tablename__ = "notas"
       id = Column(Integer, primary_key=True, index=True)
       cliente_id = Column(Integer, index=True)
       texto = Column(String)
       fecha_creacion = Column(DateTime, default=datetime.utcnow)
   ```

2. Genera la migración comparando modelos vs BD:

   ```powershell
   alembic revision --autogenerate -m "tabla notas"
   ```

3. Revisa el archivo creado en `alembic/versions/<hash>_tabla_notas.py`
   (comprueba que el `upgrade()` haga lo esperado).

4. Aplica la migración:

   ```powershell
   alembic upgrade head
   ```

**Comandos útiles**

```powershell
alembic current            # versión aplicada actualmente
alembic history            # historial de migraciones
alembic upgrade head       # aplicar todas las pendientes
alembic upgrade +1         # aplicar solo la siguiente
alembic downgrade -1       # revertir la última
alembic downgrade base     # revertir todo (¡borra tablas!)
alembic revision -m "..."  # crear migración vacía para escribirla a mano
```

**Estado actual (importante)**

- La migración inicial `650c869a91f5_initial_schema.py` crea las 12 tablas existentes.
- La base de producción ya fue marcada con `alembic stamp head`, así que **no** vuelvas a ejecutar
  `stamp` ni `upgrade` sobre ella salvo que crees migraciones nuevas.
- `init_db()` todavía hace `create_all` al arrancar. Con la BD ya migrada no estorba, pero si creas
  una BD vacía aplica solo `alembic upgrade head` y conviene quitar ese `create_all` de
  `app/core/database.py`.

### Rutas de cobro (abrir y cerrar)

El cobro se organiza por **rutas**: un día de la semana (lunes…domingo) o un flujo
(diarios, quincenales, mensuales).

- **Abrir** (menú "Rutas: Abrir y Cerrar"): se elige la ruta, el trabajador y la **base en
  efectivo** con la que se sale. Una ruta de día solo se puede abrir **ese día** (la del lunes, los
  lunes); las de flujo se abren cualquier día. La base queda guardada por **ruta y fecha**.
- **Cobrar** (pestaña "Mis Cobros"): solo se puede cobrar si el trabajador tiene una ruta abierta
  ese día. Los tipos de cobro son **Cuota** (o pago parcial) y **Liquidar** (saldar el préstamo).
  Si se cobra menos de la cuota, lo que falta se traslada a la cuota siguiente; si se cobra de más,
  el excedente salda las cuotas siguientes.
- **Cerrar**: por cada ruta abierta se ve el cuadre (base, prestado, cuotas, cartulina, gastos) y el
  **Total de base = base + cobrado − prestado − gastos**. Al confirmar se guarda el cierre del día
  para esa ruta y la ruta queda cerrada.

Endpoints: `GET /api/rutas`, `POST /api/rutas/{clave}/abrir`, `POST /api/rutas/{clave}/cerrar`,
`GET /api/rutas/estado-cobro`, `GET /api/clientes/por-ruta`.

### Estructura del frontend

| Archivo | Contenido |
| --- | --- |
| `lib/shell.dart` | Sidebar de escritorio, drawer en móvil y 3 pestañas (Clientes, Vencidas, Resumen) |
| `lib/home_screen.dart` | Pantalla principal por rol + registro de cliente en 2 pasos (cliente → préstamo) |
| `lib/rutas_widgets.dart` | Abrir y cerrar rutas, con el cuadre del día |
| `lib/clientes_widgets.dart` | Lista de clientes de la ruta, filtros, reordenamiento y cobro |
| `lib/vencidas_widgets.dart` | Vencidas con WhatsApp y "Resolver" (liquidar, extender, interés) |
| `lib/resumen_widgets.dart` | Resumen por ruta e historial de cierres |
| `lib/trabajadores_widgets.dart` | Trabajadores con sus rutas y base, y la pantalla de perfil |
| `lib/administrar_clientes_widgets.dart` | Administrar clientes: lista, edición e historial |
| `lib/prestamos_widgets.dart` | Historial por cliente, detalle de préstamo e interés de mora |

### Deuda de los préstamos

La deuda se calcula desde las cuotas (`app/core/prestamos.py`), no desde un `SUM` sobre la base de
datos: la sesión usa `autoflush=False`, así que un agregado leería el estado anterior al pago y
dejaría el préstamo con deuda aunque estuviera pagado.

Si sospechas datos desfasados (un préstamo pagado que aún muestra deuda), ejecuta:

```powershell
cd backend_cobros
.\venv\Scripts\python.exe scripts\recalcular_deudas.py            # dry-run: solo muestra
.\venv\Scripts\python.exe scripts\recalcular_deudas.py --aplicar  # escribe los cambios
```

El script recalcula cada préstamo desde sus cuotas y cierra las cuotas huérfanas de los préstamos
renovados o refinanciados.

### Interés de mora y plan de pagos

Cuando una cuota está vencida hay dos acciones (pestaña "Vencidas"):

- **Rodar cuota**: solo mueve la fecha de vencimiento, **no cobra interés**.
- **Aplicar interés**: aplica el porcentaje indicado (20% por defecto) **sobre todo lo que el
  cliente debe hasta el momento** y después pregunta **en cuántas cuotas, con qué frecuencia y
  qué día de la semana** va a pagar. Ejemplo: debe 100.000, se aplica 20% → debe 120.000, en 2
  cuotas semanales los lunes.

Las cuotas pendientes que se reemplazan quedan con `estado='sustituida'` (no se borran, para no
perder pagos parciales) y cada aplicación queda registrada en la tabla `intereses_mora`.

Endpoints:

| Método | Ruta | Qué hace |
| --- | --- | --- |
| POST | `/api/cobros/simular-interes-mora` | Devuelve el plan (deuda actual, interés, nuevo total y fechas) sin escribir nada |
| POST | `/api/cobros/aplicar-interes-mora` | Aplica el interés y reemplaza las cuotas pendientes por el plan |

### Historial de préstamos por cliente

En "Administrar Clientes" el botón de color papel abre el historial del cliente: la lista de sus
préstamos con su deuda y progreso, y desde ahí se entra al detalle de cada préstamo (cuotas,
pagos e intereses aplicados). El backend ya devuelve ese detalle en
`GET /api/reportes/cliente/{id}` (`historial_prestamos[]` con `cuotas[]` y `pagos[]` por préstamo).

---

## Frontend

```powershell
cd frontend_cobros/app_cobros

# 1. Instalar dependencias
flutter pub get

# 2. Ejecutar la app
flutter run
```

Para compilar una versión de producción:

```powershell
flutter build web        # Web
```

> El APK de Android, el emulador y su instalación se explican en la sección
> [Android: emulador y APK](#android-emulador-y-apk).
>
> Actualmente el frontend apunta a la API en producción:
> `https://proyecto-cobros.onrender.com`. Para apuntar a otra URL:
> `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8001`

---

## Android: emulador y APK

### Herramientas necesarias

Además de Flutter y el JDK, necesitas estos paquetes del SDK de Android:

| Componente | Uso |
| --- | --- |
| `platform-tools` | `adb` (instalar APK, ver dispositivos) |
| `emulator` | El emulador de Android |
| `platforms;android-36` | Plataforma con la que compila Flutter |
| `build-tools;36.1.0` | Herramientas de compilación de Android |
| Imagen de sistema | Android virtual (en este proyecto: API 37, x86_64) |

En Windows la aceleración la da **AEHD** (Android Emulator Hypervisor Driver) o **WHPX**
(Windows Hypervisor Platform). Comprueba el toolchain con:

```powershell
flutter doctor -v
flutter doctor --android-licenses
```

### Crear el emulador (AVD)

```powershell
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
$sdkmanager = "$env:ANDROID_HOME\cmdline-tools\latest\bin\sdkmanager.bat"
$avdmanager = "$env:ANDROID_HOME\cmdline-tools\latest\bin\avdmanager.bat"

# Paquetes base (si ya están instalados, sdkmanager no hace nada)
& $sdkmanager "platform-tools" "emulator" "platforms;android-36" "build-tools;36.1.0"

# Imagen virtual: Android 37, Google APIs Play Store, x86_64
& $sdkmanager "system-images;android-37.0;google_apis_playstore_ps16k;x86_64"

# Aceptar licencias (responder "y" a todo)
& $sdkmanager --licenses
```

```powershell
# Crear el AVD (responder "no" a crear un perfil de hardware personalizado)
& $avdmanager create avd -n Pixel_API_37 `
  -k "system-images;android-37.0;google_apis_playstore_ps16k;x86_64" `
  -d pixel_7

# Verificar
& $avdmanager list avd
flutter emulators
```

Comprueba que la aceleración por hardware funciona:

```powershell
& "$env:ANDROID_HOME\emulator\emulator.exe" -accel-check
# Debe indicar "AEHD ... is installed and usable" o WHPX instalado
```

### Ajustes de rendimiento del AVD

Un AVD recién creado suele quedarse en 2 GB de RAM, GPU por software y 1080p, lo que lo hace
muy lento. Ajusta `config.ini` (con el emulador apagado):

```powershell
$cfg = "$env:USERPROFILE\.android\avd\Pixel_API_37.avd\config.ini"
(Get-Content $cfg) `
  -replace '^hw.ramSize=.*', 'hw.ramSize=4096' `
  -replace '^vm.heapSize=.*', 'vm.heapSize=512M' `
  -replace '^hw.gpu.enabled=.*', 'hw.gpu.enabled=yes' `
  -replace '^hw.gpu.mode=.*', 'hw.gpu.mode=angle_indirect' `
  -replace '^hw.keyboard=.*', 'hw.keyboard=yes' `
  -replace '^hw.lcd.width=.*', 'hw.lcd.width=720' `
  -replace '^hw.lcd.height=.*', 'hw.lcd.height=1600' `
  -replace '^hw.lcd.density=.*', 'hw.lcd.density=320' |
  Set-Content $cfg
```

- `angle_indirect`: acelera por Direct3D (recomendado en Windows). Si el emulador se cierra al
  arrancar, usa `swiftshader_indirect` (más lento pero estable) o `host` en equipos NVIDIA.
- `hw.keyboard=yes` permite escribir con el teclado físico.
- Si los cambios no se aplican, borra `hardware-qemu.ini` y las instantáneas y arranca en frío:

```powershell
Remove-Item "$env:USERPROFILE\.android\avd\Pixel_API_37.avd\hardware-qemu.ini" -Force
Remove-Item "$env:USERPROFILE\.android\avd\Pixel_API_37.avd\snapshots\*" -Recurse -Force
```

### Arrancar el emulador

```powershell
# Opción 1: Flutter
flutter emulators --launch Pixel_API_37

# Opción 2: emulador directo
& "$env:ANDROID_HOME\emulator\emulator.exe" -avd Pixel_API_37 `
  -gpu angle_indirect -memory 4096 -no-boot-anim

# Verificar que terminó de arrancar
& "$env:ANDROID_HOME\platform-tools\adb.exe" devices
& "$env:ANDROID_HOME\platform-tools\adb.exe" shell getprop sys.boot_completed
```

La imagen con Play Store consume mucha CPU los primeros minutos. Para un emulador de pruebas
puedes desactivar servicios que no usa la app (se pueden volver a activar con `pm enable`):

```powershell
$adb = "$env:ANDROID_HOME\platform-tools\adb.exe"
& $adb shell pm disable-user --user 0 com.android.vending
& $adb shell pm disable-user --user 0 com.google.android.as
& $adb shell pm disable-user --user 0 com.google.android.googlequicksearchbox
& $adb shell pm disable-user --user 0 com.google.android.apps.wellbeing

# Reactivar si los necesitas
# & $adb shell pm enable com.android.vending
```

### Huella digital en el emulador (opcional)

1. Ajustes → Seguridad y privacidad → Bloqueo de pantalla → **PIN** (por ejemplo `1234`).
2. Huella digital → registrar; cuando pida tocar el sensor, abre el botón `⋮`
   (**Extended Controls**) → **Fingerprint** → **Touch sensor**.
3. También puedes simularlo por consola: `adb -e emu finger touch 1`.

La app pide guardar la huella después del primer login manual; el botón de huella aparece
solo cuando ya hay credenciales guardadas.

### Ejecutar la app en el emulador (sin crear APK)

`flutter run` compila, instala y abre la app automáticamente; **no hace falta generar un APK**.
Desde el emulador, `10.0.2.2` es la PC anfitriona (no uses `localhost`):

```powershell
cd frontend_cobros/app_cobros
flutter run -d emulator-5554 --dart-define=API_BASE_URL=http://10.0.2.2:8001
```

El backend debe estar escuchando en el puerto 8001 y el manifest ya permite HTTP en claro
(`android:usesCleartextTraffic="true"`). Con la app corriendo, `r` recarga los cambios y `R`
reinicia.

### Crear el APK

El APK solo es necesario para compartir la app o instalarla sin cable. Se genera desde
`frontend_cobros/app_cobros`:

```powershell
cd frontend_cobros/app_cobros

# Pruebas (firma con la clave de debug)
flutter build apk --debug

# Producción, apuntando al backend de Render
flutter build apk --release --dart-define=API_BASE_URL=https://proyecto-cobros.onrender.com
```

Los archivos quedan en:

| Build | Ruta |
| --- | --- |
| Debug | `build\app\outputs\flutter-apk\app-debug.apk` |
| Release | `build\app\outputs\flutter-apk\app-release.apk` |
| Por arquitectura | `build\app\outputs\flutter-apk\app-<abi>-release.apk` |
| App Bundle (Play Store) | `build\app\outputs\bundle\release\app-release.aab` |

Para reducir tamaño por arquitectura:

```powershell
flutter build apk --release --split-per-abi
# app-armeabi-v7a-release.apk, app-arm64-v8a-release.apk, app-x86_64-release.apk
```

> La ruta es relativa a `frontend_cobros/app_cobros`; el APK está en
> `frontend_cobros\app_cobros\build\app\outputs\flutter-apk\`.
>
> La configuración actual firma el release con la clave de **debug**
> (`android/app/build.gradle.kts`). Antes de publicar en Play Store debes crear un keystore
> y un `signingConfig` de release.

### Instalar el APK en el emulador (opcional)

Con el emulador encendido:

```powershell
$adb = "$env:ANDROID_HOME\platform-tools\adb.exe"

& $adb install -r build\app\outputs\flutter-apk\app-release.apk

# Abrir la app por su applicationId
& $adb shell monkey -p com.example.app_cobros -c android.intent.category.LAUNCHER 1

# Alternativas: flutter install -d emulator-5554
# o arrastrar el .apk sobre la ventana del emulador
```

Si usaste `--split-per-abi`, instala el que corresponda a x86_64:
`app-x86_64-release.apk`. Para desinstalar: `adb uninstall com.example.app_cobros`.

---

## Deploy

El despliegue del backend en **Render** usa el `Procfile`. Aplica migraciones antes de arrancar:

```
web: cd backend_cobros && alembic upgrade head && uvicorn main:app --host 0.0.0.0 --port $PORT
```

Configura en el panel de Render (no subas el archivo `.env`):

- `DATABASE_URL`
- `SECRET_KEY` (clave larga y aleatoria; si falta se usa una por defecto insegura)
- `CORS_ORIGINS` (o `*`)
- `PYTHON_VERSION=3.12.9` (Render ignora `runtime.txt`; el repo incluye `.python-version`)
- `BREVO_API_KEY` (clave de la API de Brevo; **es la que funciona en Render**)
- `BREVO_SMTP_HOST=smtp-relay.brevo.com`
- `BREVO_SMTP_PORT=587`
- `BREVO_SMTP_USER` (usuario SMTP de Brevo)
- `BREVO_SMTP_PASSWORD` (clave SMTP de Brevo)
- `EMAIL_FROM` (remitente verificado en Brevo)
- `EMAIL_FROM_NAME=Sistema de Cobros`
- `RESET_CODE_TTL_MINUTES=15`

> **Render no permite conexiones SMTP salientes** (el puerto 587 da `TimeoutError`), por eso el
> backend envía por la **API HTTPS de Brevo** (`https://api.brevo.com/v3/smtp/email`, puerto 443).
> La clave se obtiene en Brevo → *SMTP & API* → *API Keys* → *v3 API key*. Si no hay
> `BREVO_API_KEY`, el código cae al envío por SMTP (útil en local, bloqueado en Render).
>
> Si el remitente de `EMAIL_FROM` es un `@gmail.com`, Gmail puede dejar el correo en spam:
> `gmail.com` publica SPF y DMARC que no incluyen a Brevo. Lo ideal es un dominio propio con
> SPF y DKIM configurados en Brevo.

Notas del driver de PostgreSQL:

- `SQLAlchemy 2.1` usa `psycopg` (versión 3) por defecto para URLs `postgresql://`; por eso
  `requirements.txt` incluye `psycopg[binary]`.
- Si prefieres `psycopg2`, cambia la URL a `postgresql+psycopg2://...`.

### Mantener el servicio encendido (plan gratuito de Render)

Render apaga las instancias gratuitas tras unos minutos sin tráfico. El backend expone un endpoint
vacío para que un cron externo lo llame cada 10 minutos:

```
https://proyecto-cobros.onrender.com/ping
```

Devuelve `{"status":"ok"}`. Configúralo en un servicio de cron gratuito (por ejemplo
[cron-job.org](https://cron-job.org)) con esta URL, cada 10 minutos.

> Nota: Render no permite usar su propio *Cron Job* en el plan gratuito; hace falta un servicio
> externo que llame a la URL.
