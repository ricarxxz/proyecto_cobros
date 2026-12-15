import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'colors.dart';
import 'app_styles.dart';
import 'api_client.dart';
import 'theme.dart';
import 'widgets.dart';
import 'dart:convert';
import 'dart:async';
import 'cierre_dia_service.dart';
import 'biometric_service.dart';

String formatearDinero(dynamic valor) {
  if (valor == null) return '\$0';
  double cantidad = (valor is num) ? valor.toDouble() : double.tryParse(valor.toString()) ?? 0;
  bool negativo = cantidad < 0;
  if (negativo) cantidad = cantidad.abs();
  List<String> parts = cantidad.toStringAsFixed(0).split('');
  StringBuffer buf = StringBuffer();
  int cnt = 0;
  for (int i = parts.length - 1; i >= 0; i--) {
    if (cnt > 0 && cnt % 3 == 0) buf.write('.');
    buf.write(parts[i]);
    cnt++;
  }
  return '${negativo ? '-' : ''}\$${buf.toString().split('').reversed.join()}';
}

String _formatWithDots(String digits) {
  StringBuffer buf = StringBuffer();
  int cnt = 0;
  for (int i = digits.length - 1; i >= 0; i--) {
    if (cnt > 0 && cnt % 3 == 0) buf.write('.');
    buf.write(digits[i]);
    cnt++;
  }
  return buf.toString().split('').reversed.join();
}

void _onMontoChanged(TextEditingController ctrl) {
  String digits = ctrl.text.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.isEmpty) {
    if (ctrl.text.isNotEmpty) ctrl.text = '';
    return;
  }
  String formatted = _formatWithDots(digits);
  if (formatted != ctrl.text) {
    ctrl.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

double parseMonto(String text) {
  return double.tryParse(text.replaceAll('.', '')) ?? 0;
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
bool _authRedirecting = false;

void _handleUnauthorized() {
  if (_authRedirecting) return;
  _authRedirecting = true;
  SessionGlobal.usuarioId = null;
  SessionGlobal.nombreUsuario = null;
  SessionGlobal.rol = null;
  ApiSession.token = null;

  final navigator = appNavigatorKey.currentState;
  if (navigator == null) {
    _authRedirecting = false;
    return;
  }

  navigator.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const LoginScreen()),
    (route) => false,
  );
}

void main() {
  ApiSession.onUnauthorized = _handleUnauthorized;
  runApp(
    MaterialApp(
      navigatorKey: appNavigatorKey,
      home: const LoginScreen(),
      theme: AppTheme.light(),
      debugShowCheckedModeBanner: false,
    ),
  );
}

// ============= SESIÓN GLOBAL =============
class SessionGlobal {
  static int? usuarioId;
  static String? nombreUsuario;
  static String? rol;
}

String obtenerTextoVistaClientes(bool esAdmin, String diaSeleccionado) {
  if (esAdmin) {
    return 'Vista general de todos los días';
  }
  final dia = diaSeleccionado[0].toUpperCase() + diaSeleccionado.substring(1);
  return 'Clientes del día $dia';
}

String diaActualEspanol() {
  const dias = {
    DateTime.monday: 'lunes',
    DateTime.tuesday: 'martes',
    DateTime.wednesday: 'miércoles',
    DateTime.thursday: 'jueves',
    DateTime.friday: 'viernes',
    DateTime.saturday: 'sábado',
    DateTime.sunday: 'domingo',
  };
  return dias[DateTime.now().weekday] ?? 'lunes';
}

Future<bool> verificarBloqueo(BuildContext context, {String? mensaje}) async {
  final bloqueado = await CierreDiaService.isBlockedNow();
  if (bloqueado) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mensaje ?? 'El cierre del día está activo hasta las 23:59.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    }
    return true;
  }
  return false;
}

// ============= PANTALLA DE LOGIN =============
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _biometricAvailable = false;
  bool _hasBiometricCredentials = false;

  @override
  void initState() {
    super.initState();
    _checkBiometric();
  }

  Future<void> _checkBiometric() async {
    final available = await BiometricService.isAvailable();
    final hasCreds = await BiometricService.hasCredentials();
    if (mounted) {
      setState(() {
        _biometricAvailable = available;
        _hasBiometricCredentials = hasCreds;
      });
    }
  }

  Future<void> _login({bool biometrico = false}) async {
    String email;
    String password;

    if (biometrico) {
      final error = await BiometricService.authenticate();
      if (error != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error)),
          );
        }
        return;
      }
      final creds = await BiometricService.getCredentials();
      if (creds == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No hay credenciales guardadas')),
          );
        }
        return;
      }
      email = creds['email']!;
      password = creds['password']!;
    } else {
      email = _emailController.text.trim();
      password = _passwordController.text;
      if (email.isEmpty || password.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Complete todos los campos")),
        );
        return;
      }
    }

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse('$apiBaseUrl/api/auth/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'password': password}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        SessionGlobal.usuarioId = data['usuario_id'];
        SessionGlobal.nombreUsuario = data['nombre'];
        SessionGlobal.rol = data['rol'];
        ApiSession.token = data['access_token'];
        _authRedirecting = false;

        if (!biometrico && _biometricAvailable) {
          await _preguntarGuardarBiometrico(email, password);
        }

        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const MenuPrincipal()),
          );
        }
      } else {
        final error = jsonDecode(response.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error['detail'] ?? 'Error en login')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error de conexión: $e")),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _preguntarGuardarBiometrico(String email, String password) async {
    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Activar huella digital?'),
        content: const Text(
          '¿Quieres iniciar sesión con tu huella la próxima vez?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí')),
        ],
      ),
    );
    if (guardar == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Confirma tu identidad con tu huella')),
        );
      }
      final error = await BiometricService.authenticate(reason: 'Confirma tu identidad para guardar tu huella');
      if (error == null) {
        await BiometricService.saveCredentials(email, password);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Huella guardada correctamente'), backgroundColor: Colors.green),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No se guardó: $error')),
          );
        }
      }
    }
  }

  Widget _circulo(double size, Color color) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }

  Widget _feature(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panelMarca(ColorScheme scheme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primary, const Color(0xFF1E3A8A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -70,
            top: -40,
            child: _circulo(280, Colors.white.withValues(alpha: 0.05)),
          ),
          Positioned(
            left: -80,
            bottom: 60,
            child: _circulo(220, Colors.white.withValues(alpha: 0.04)),
          ),
          Positioned(
            right: -10,
            bottom: -40,
            child: Text(
              'SC',
              style: TextStyle(
                fontSize: 240,
                fontWeight: FontWeight.w900,
                height: 1,
                color: Colors.white.withValues(alpha: 0.05),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(56),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        Icons.account_balance_wallet_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      'SISTEMA DE COBROS',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 11,
                        letterSpacing: 2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Cobra mejor,\ntrabaja más ligero.',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 40,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Tus clientes, préstamos y pagos en un solo lugar.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontSize: 15,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
                Column(
                  children: [
                    _feature(Icons.people_alt_outlined, 'Clientes y rutas del día'),
                    _feature(Icons.payments_outlined, 'Préstamos y cuotas claras'),
                    _feature(Icons.insights_outlined, 'Resumen de cobros al instante'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _encabezadoMovil(ColorScheme scheme) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        24,
        MediaQuery.paddingOf(context).top + 24,
        24,
        34,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primary, const Color(0xFF1E3A8A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(40)),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -50,
            top: -60,
            child: _circulo(170, Colors.white.withValues(alpha: 0.07)),
          ),
          Positioned(
            left: -40,
            bottom: -70,
            child: _circulo(140, Colors.white.withValues(alpha: 0.05)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.account_balance_wallet_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'SISTEMA DE COBROS',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 10,
                      letterSpacing: 2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              const Text(
                'Cobra mejor,\ntrabaja más ligero.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 29,
                  height: 1.12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tus clientes, préstamos y pagos en un solo lugar.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _formulario(ColorScheme scheme) {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Inicia sesión',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Accede para continuar con tus cobros del día.',
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'Email',
              hintText: 'correo@ejemplo.com',
              prefixIcon: Icon(Icons.email_outlined),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) {
              if (!_isLoading) _login();
            },
            decoration: InputDecoration(
              labelText: 'Contraseña',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                onPressed: () => setState(
                  () => _obscurePassword = !_obscurePassword,
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const RecuperarPasswordScreen(),
                  ),
                );
              },
              child: Text(
                'Olvidé mi contraseña',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          ElevatedButton(
            onPressed: _isLoading ? null : _login,
            child: _isLoading
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: scheme.onPrimary,
                    ),
                  )
                : const Text('Ingresar'),
          ),
          if (_hasBiometricCredentials) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'o',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: _isLoading ? null : () => _login(biometrico: true),
              icon: const Icon(Icons.fingerprint),
              label: const Text('Usar huella digital'),
            ),
          ],
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '¿No tienes cuenta?',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              TextButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroUsuarioScreen(),
                    ),
                  );
                },
                child: const Text('Regístrate'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final ancho = constraints.maxWidth >= 900;
          if (ancho) {
            return Row(
              children: [
                Expanded(flex: 5, child: _panelMarca(scheme)),
                Expanded(
                  flex: 4,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 56,
                        vertical: 40,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: _formulario(scheme),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _encabezadoMovil(scheme),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
                  child: _formulario(scheme),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ============= RECUPERACIÓN DE CONTRASEÑA =============
class RecuperarPasswordScreen extends StatefulWidget {
  const RecuperarPasswordScreen({super.key});

  @override
  State<RecuperarPasswordScreen> createState() =>
      _RecuperarPasswordScreenState();
}

class _RecuperarPasswordScreenState extends State<RecuperarPasswordScreen> {
  static const _resetEmailKey = 'reset_email_pendiente';
  static const _resetEnviadoKey = 'reset_enviado_en';
  static const _resetTtl = Duration(minutes: 15);

  final _emailController = TextEditingController();
  final _codigoController = TextEditingController();
  final _passwordController = TextEditingController();
  final _password2Controller = TextEditingController();
  int _paso = 0;
  bool _enviando = false;
  bool _isLoading = false;
  bool _obscure = true;
  String _email = '';
  int _segundosReenvio = 0;
  Timer? _timerReenvio;

  void _iniciarEsperaReenvio() {
    _timerReenvio?.cancel();
    setState(() => _segundosReenvio = 60);
    _timerReenvio = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _segundosReenvio -= 1;
        if (_segundosReenvio <= 0) {
          _segundosReenvio = 0;
          timer.cancel();
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _restaurarRecuperacion();
  }

  Future<void> _restaurarRecuperacion() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(_resetEmailKey) ?? '';
    final enviadoEn = DateTime.tryParse(prefs.getString(_resetEnviadoKey) ?? '');
    if (email.isEmpty || enviadoEn == null) return;

    if (DateTime.now().difference(enviadoEn) > _resetTtl) {
      await _limpiarRecuperacion();
      return;
    }

    if (!mounted) return;
    setState(() {
      _email = email;
      _emailController.text = email;
      _paso = 1;
    });
    _iniciarEsperaReenvio();
  }

  Future<void> _guardarRecuperacion(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_resetEmailKey, email);
    await prefs.setString(_resetEnviadoKey, DateTime.now().toIso8601String());
  }

  Future<void> _limpiarRecuperacion() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_resetEmailKey);
    await prefs.remove(_resetEnviadoKey);
  }

  @override
  void dispose() {
    _timerReenvio?.cancel();
    _emailController.dispose();
    _codigoController.dispose();
    _passwordController.dispose();
    _password2Controller.dispose();
    super.dispose();
  }

  void _mostrar(String mensaje, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: error ? Colors.red.shade700 : null,
      ),
    );
  }

  String _detalleError(dynamic body, String porDefecto) {
    try {
      final data = jsonDecode(body);
      final detail = data['detail'];
      if (detail is String) return detail;
      if (detail is List && detail.isNotEmpty) {
        return detail.map((e) => e['msg']).join(' | ');
      }
    } catch (_) {}
    return porDefecto;
  }

  Future<void> _enviarCodigo() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _mostrar('Ingresa un correo válido', error: true);
      return;
    }

    setState(() => _enviando = true);
    try {
      final response = await apiPost(
        Uri.parse('$apiBaseUrl/api/auth/forgot-password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email}),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        await _guardarRecuperacion(email);
        if (!mounted) return;
        setState(() {
          _email = email;
          _paso = 1;
        });
        _iniciarEsperaReenvio();
        _mostrar('Si el correo está registrado, recibirás un código.');
      } else {
        _mostrar(
          _detalleError(response.body, 'No se pudo enviar el código'),
          error: true,
        );
      }
    } catch (e) {
      _mostrar('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  Future<void> _cambiarPassword() async {
    final codigo = _codigoController.text.trim();
    final password = _passwordController.text;

    if (codigo.length != 6) {
      _mostrar('El código debe tener 6 dígitos', error: true);
      return;
    }
    if (password.isEmpty) {
      _mostrar('Ingresa la nueva contraseña', error: true);
      return;
    }
    if (password.length > 72) {
      _mostrar(
        'La contraseña no puede tener más de 72 caracteres.',
        error: true,
      );
      return;
    }
    if (password != _password2Controller.text) {
      _mostrar('Las contraseñas no coinciden', error: true);
      return;
    }

    setState(() => _isLoading = true);
    try {
      final response = await apiPost(
        Uri.parse('$apiBaseUrl/api/auth/reset-password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': _email.isNotEmpty ? _email : _emailController.text.trim(),
          'codigo': codigo,
          'nueva_password': password,
        }),
      );
      if (!mounted) return;
      if (response.statusCode == 200) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(
              Icons.check_circle_outline,
              color: Colors.green,
              size: 40,
            ),
            title: const Text('Contraseña actualizada'),
            content: const Text(
              'Ya puedes iniciar sesión con tu nueva contraseña.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Aceptar'),
              ),
            ],
          ),
        );
        await _limpiarRecuperacion();
        if (mounted) Navigator.pop(context);
      } else {
        _mostrar(
          _detalleError(response.body, 'Código inválido o vencido'),
          error: true,
        );
      }
    } catch (e) {
      _mostrar('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Recuperar contraseña')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.lock_reset_rounded,
                    size: 56,
                    color: scheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _paso == 0
                        ? '¿Olvidaste tu contraseña?'
                        : 'Revisa tu correo',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _paso == 0
                        ? 'Escribe tu correo y te enviaremos un código de 6 dígitos.'
                        : 'Enviamos un código a $_email. Ingrésalo junto con tu nueva contraseña. '
                            'Si no lo ves, revisa la carpeta de spam. Solo es válido el último código recibido.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: _paso == 0
                          ? _buildPasoEmail()
                          : _buildPasoReset(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPasoEmail() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_enviando) _enviarCodigo();
          },
          decoration: const InputDecoration(
            labelText: 'Correo electrónico',
            hintText: 'correo@ejemplo.com',
            prefixIcon: Icon(Icons.email_outlined),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          height: 50,
          child: FilledButton.icon(
            onPressed: _enviando ? null : _enviarCodigo,
            icon: _enviando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.send_outlined),
            label: Text(_enviando ? 'Enviando...' : 'Enviar código'),
          ),
        ),
      ],
    );
  }

  Widget _buildPasoReset() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _codigoController,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: 8,
          ),
          decoration: const InputDecoration(
            labelText: 'Código de 6 dígitos',
            counterText: '',
            prefixIcon: Icon(Icons.pin_outlined),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _passwordController,
          obscureText: _obscure,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'Nueva contraseña',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(
                _obscure
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _password2Controller,
          obscureText: _obscure,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) {
            if (!_isLoading) _cambiarPassword();
          },
          decoration: const InputDecoration(
            labelText: 'Confirmar contraseña',
            prefixIcon: Icon(Icons.lock_reset_outlined),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          height: 50,
          child: FilledButton.icon(
            onPressed: _isLoading ? null : _cambiarPassword,
            icon: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(
              _isLoading ? 'Procesando...' : 'Cambiar contraseña',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: (_enviando || _segundosReenvio > 0)
                  ? null
                  : _enviarCodigo,
              child: Text(
                _segundosReenvio > 0
                    ? 'Reenviar en ${_segundosReenvio}s'
                    : 'Reenviar código',
              ),
            ),
            TextButton(
              onPressed: _isLoading
                  ? null
                  : () async {
                      await _limpiarRecuperacion();
                      if (!mounted) return;
                      setState(() {
                        _paso = 0;
                        _email = '';
                        _emailController.clear();
                        _codigoController.clear();
                        _passwordController.clear();
                        _password2Controller.clear();
                      });
                    },
              child: const Text('Usar otro correo'),
            ),
          ],
        ),
      ],
    );
  }
}

// ============= PANTALLA DE REGISTRO DE USUARIO =============
class RegistroUsuarioScreen extends StatefulWidget {
  const RegistroUsuarioScreen({super.key});

  @override
  _RegistroUsuarioScreenState createState() => _RegistroUsuarioScreenState();
}

class _RegistroUsuarioScreenState extends State<RegistroUsuarioScreen> {
  final _nombreController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _mensajeController = TextEditingController();
  bool _isLoading = false;

  Future<void> _registro() async {
    if (_nombreController.text.isEmpty ||
        _emailController.text.isEmpty ||
        _passwordController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Complete todos los campos")),
      );
      return;
    }
    if (_passwordController.text.length > 72) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("La contraseña no puede tener más de 72 caracteres."),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse('$apiBaseUrl/api/auth/registro'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': _nombreController.text,
          'email': _emailController.text,
          'password': _passwordController.text,
          'rol': 'administrador',
          'mensaje': _mensajeController.text,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == 'solicitud_creada') {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "Solicitud enviada. Espera a que el desarrollador la apruebe.",
              ),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Administrador registrado exitosamente"),
            ),
          );
        }
        Navigator.pop(context);
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error en registro')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Registrar Administrador")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            children: [
              const Icon(
                Icons.admin_panel_settings,
                size: 80,
                color: Colors.blue,
              ),
              const SizedBox(height: 20),
              const Text(
                "Registro de Administrador",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _nombreController,
                decoration: const InputDecoration(
                  labelText: "Nombre Completo",
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _emailController,
                decoration: const InputDecoration(
                  labelText: "Email",
                  prefixIcon: Icon(Icons.email),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: "Contraseña",
                  prefixIcon: Icon(Icons.lock),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _mensajeController,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: "Mensaje para el desarrollador (opcional)",
                  prefixIcon: Icon(Icons.message),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                "Tu solicitud será enviada al desarrollador para aprobación.",
                style: TextStyle(color: Colors.grey, fontSize: 12),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 15),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _registro,
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.blue),
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text("Solicitar Registro"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============= MENÚ PRINCIPAL =============
class MenuPrincipal extends StatefulWidget {
  const MenuPrincipal({super.key});

  @override
  _MenuPrincipalState createState() => _MenuPrincipalState();
}

class _MenuPrincipalState extends State<MenuPrincipal> {
  String _diaSeleccionado = diaActualEspanol();
  List<dynamic> _clientes = [];
  List<dynamic> _alertasCuotas = [];
  bool _cargandoClientes = false;
  bool _cargandoAlertas = false;
  final Map<int, TextEditingController> _controladoresPorcentaje = {};

  // Search
  final _busquedaController = TextEditingController();
  List<dynamic> _sugerencias = [];
  bool _buscando = false;
  Timer? _debounce;

  // Filters (admin)
  String? _filtroDia = diaActualEspanol();
  String? _filtroFrecuencia;

  // Bottom navigation
  int _tabIndex = 0;

  final List<String> _diasSemana = [
    'lunes',
    'martes',
    'miércoles',
    'jueves',
    'viernes',
    'sábado',
    'domingo',
  ];

  bool get _esAdmin => SessionGlobal.rol == 'administrador';
  bool get _esDesarrollador => SessionGlobal.rol == 'desarrollador';

  // Developer panel state
  List _devAdmins = [];
  List _solicitudes = [];
  bool _isLoadingDev = true;

  @override
  void initState() {
    super.initState();
    if (_esDesarrollador) {
      _cargarDevUsuarios();
    } else {
      _cargarClientesPorDia();
      if (_esAdmin) {
        _cargarAlertasCuotasVencidas();
      }
    }
    _busquedaController.addListener(_onSearchChanged);
    _verificarSesionPeriodicamente();
  }

  Timer? _checkTimer;

  void _verificarSesionPeriodicamente() {
    _checkTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (mounted) await verificarCuentaActiva(context);
    });
  }

  @override
  void dispose() {
    _busquedaController.removeListener(_onSearchChanged);
    _busquedaController.dispose();
    _debounce?.cancel();
    _checkTimer?.cancel();
    super.dispose();
  }

  Future<void> _cargarClientesPorDia() async {
    if (!mounted) return;
    setState(() => _cargandoClientes = true);
    try {
      final uid = SessionGlobal.usuarioId;
      String url;
      if (_esAdmin) {
        url =
            '$apiBaseUrl/api/admin/listar-clientes?admin_id=$uid';
        if (_filtroDia != null) {
          url += '&dia=$_filtroDia';
        }
        if (_filtroFrecuencia != null && _filtroFrecuencia!.isNotEmpty) {
          url += '&frecuencia=$_filtroFrecuencia';
        }
      } else {
        url =
            '$apiBaseUrl/api/clientes/dia/$_diaSeleccionado?usuario_id=$uid';
      }
      final response = await apiGet(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        setState(() {
          _clientes = jsonDecode(response.body);
        });
      } else if (mounted) {
        setState(() {
          _clientes = [];
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _clientes = [];
        });
      }
    } finally {
      if (mounted) {
        setState(() => _cargandoClientes = false);
      }
    }
  }

  Future<void> _guardarOrdenClientes() async {
    if (!_esAdmin) return;
    final ordenes = _clientes.asMap().entries.map((entry) => {
      'id': entry.value['id'],
      'orden': entry.key,
    }).toList();
    try {
      await apiPost(
        Uri.parse('$apiBaseUrl/api/admin/reordenar-clientes?admin_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'ordenes': ordenes}),
      );
    } catch (_) {}
  }

  // ===== Developer methods =====
  Future<void> _cargarDevUsuarios() async {
    setState(() => _isLoadingDev = true);
    try {
      final response = await apiGet(Uri.parse(
        '$apiBaseUrl/api/desarrollador/listar-usuarios?usuario_id=${SessionGlobal.usuarioId}',
      ));
      if (response.statusCode == 200) {
        final admins = jsonDecode(response.body) as List;
        for (var admin in admins) {
          admin['_dias'] = <String>[];
          admin['_loadingDias'] = false;
        }
        setState(() => _devAdmins = admins);
      }
    } catch (_) {}
    setState(() => _isLoadingDev = false);
    _cargarDevSolicitudes();
  }

  Future<void> _cargarDevSolicitudes() async {
    try {
      final response = await apiGet(Uri.parse(
        '$apiBaseUrl/api/desarrollador/solicitudes?usuario_id=${SessionGlobal.usuarioId}',
      ));
      if (response.statusCode == 200) {
        setState(() => _solicitudes = jsonDecode(response.body) as List);
      }
    } catch (_) {}
  }

  Future<void> _procesarSolicitudDev(int solicitudId, String accion) async {
    try {
      final response = await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/aprobar-solicitud?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'solicitud_id': solicitudId, 'accion': accion}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data['mensaje'] ?? 'Solicitud procesada'), backgroundColor: accion == 'aprobar' ? Colors.green : Colors.orange),
          );
        }
        _cargarDevSolicitudes();
        _cargarDevUsuarios();
      } else {
        final err = jsonDecode(response.body);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err['detail'] ?? 'Error')));
      }
    } catch (_) {}
  }

  Future<void> _cargarDiasAdmin(dynamic admin) async {
    admin['_loadingDias'] = true;
    setState(() {});
    try {
      final response = await apiGet(Uri.parse(
        '$apiBaseUrl/api/desarrollador/dias-registro?usuario_id=${SessionGlobal.usuarioId}&admin_id=${admin['id']}',
      ));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        admin['_dias'] = List<String>.from(data['dias'] ?? []);
      }
    } catch (_) {}
    admin['_loadingDias'] = false;
    setState(() {});
  }

  Future<void> _toggleDiaAdmin(dynamic admin, String dia) async {
    final dias = List<String>.from(admin['_dias'] ?? []);
    final updated = dias.contains(dia) ? dias.where((d) => d != dia).toList() : [...dias, dia];
    admin['_dias'] = updated;
    setState(() {});
    try {
      await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/dias-registro?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'admin_id': admin['id'], 'dias': updated}),
      );
    } catch (_) {}
  }

  Future<void> _desactivar(int userId, String nombre) async {
    await apiPost(Uri.parse(
      '$apiBaseUrl/api/desarrollador/desactivar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
    ));
    _cargarDevUsuarios();
  }

  Future<void> _activar(int userId, String nombre) async {
    await apiPost(Uri.parse(
      '$apiBaseUrl/api/desarrollador/activar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
    ));
    _cargarDevUsuarios();
  }

  Future<void> _eliminar(int userId, String nombre) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmar'),
        content: Text('¿Eliminar a $nombre permanentemente?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok == true) {
      await apiPost(Uri.parse(
        '$apiBaseUrl/api/desarrollador/eliminar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
      ));
      _cargarDevUsuarios();
    }
  }

  Future<void> _mostrarOpcionesUsuario(int id, String nombre, String email, bool activo) async {
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(nombre),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Email: $email', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 8),
            Text('Estado: ${activo ? "Activo" : "Inactivo"}',
                style: TextStyle(color: activo ? Colors.green : Colors.red)),
            const Divider(),
            _opcionDialog(ctx, 'Cambiar email', Icons.email, Colors.blue, 'cambiar_email'),
            _opcionDialog(ctx, 'Cambiar contraseña', Icons.lock_reset, Colors.purple, 'cambiar_pass'),
            _opcionDialog(ctx, activo ? 'Desactivar' : 'Activar', Icons.block, Colors.orange, 'toggle_activo'),
            _opcionDialog(ctx, 'Eliminar permanentemente', Icons.delete_forever, Colors.red, 'eliminar'),
          ],
        ),
      ),
    );
    if (accion == null) return;
    switch (accion) {
      case 'cambiar_email':
        await _cambiarEmail(id, nombre);
        break;
      case 'cambiar_pass':
        await _cambiarContrasena(id, nombre);
        break;
      case 'toggle_activo':
        activo ? _desactivar(id, nombre) : _activar(id, nombre);
        break;
      case 'eliminar':
        _eliminar(id, nombre);
        break;
    }
  }

  Widget _opcionDialog(BuildContext ctx, String texto, IconData icono, Color color, String valor) {
    return InkWell(
      onTap: () => Navigator.pop(ctx, valor),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icono, color: color, size: 22),
            const SizedBox(width: 12),
            Text(texto, style: const TextStyle(fontSize: 15)),
          ],
        ),
      ),
    );
  }

  Future<void> _cambiarEmail(int userId, String nombre) async {
    final controller = TextEditingController();
    final nuevoEmail = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cambiar email de $nombre'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Nuevo email'),
          keyboardType: TextInputType.emailAddress,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Guardar')),
        ],
      ),
    );
    if (nuevoEmail == null || nuevoEmail.isEmpty) return;
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/cambiar-email?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'target_id': userId, 'nuevo_email': nuevoEmail}),
      );
      if (resp.statusCode == 200 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Email actualizado'), backgroundColor: Colors.green));
        _cargarDevUsuarios();
      } else {
        final err = jsonDecode(resp.body);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err['detail'] ?? 'Error')));
      }
    } catch (_) {}
  }

  Future<void> _cambiarContrasena(int userId, String nombre) async {
    final controller = TextEditingController();
    final nuevaPass = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cambiar contraseña de $nombre'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Nueva contraseña'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Guardar')),
        ],
      ),
    );
    if (nuevaPass == null || nuevaPass.isEmpty) return;
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/cambiar-contrasena?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'target_id': userId, 'nueva_contrasena': nuevaPass}),
      );
      if (resp.statusCode == 200 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Contraseña actualizada'), backgroundColor: Colors.green));
      } else {
        final err = jsonDecode(resp.body);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err['detail'] ?? 'Error')));
      }
    } catch (_) {}
  }

  Future<void> _cargarAlertasCuotasVencidas() async {
    if (!mounted) return;
    setState(() => _cargandoAlertas = true);
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/admin/alertas-cuotas-vencidas?admin_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200 && mounted) {
        setState(() {
          _alertasCuotas = jsonDecode(response.body);
        });
      } else if (mounted) {
        setState(() {
          _alertasCuotas = [];
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _alertasCuotas = [];
        });
      }
    } finally {
      if (mounted) {
        setState(() => _cargandoAlertas = false);
      }
    }
  }

  Future<void> _gestionarCuotaVencida(
    int cuotaId,
    String accion, {
    double? nuevoPorcentaje,
    String? frecuencia,
  }) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/gestionar-cuota-vencida?admin_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'cuota_id': cuotaId,
          'accion': accion,
          if (nuevoPorcentaje != null) 'nuevo_porcentaje': nuevoPorcentaje,
          if (frecuencia != null) 'frecuencia': frecuencia,
        }),
      );
      if (response.statusCode == 200 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Acción aplicada correctamente')),
        );
        await _cargarAlertasCuotasVencidas();
      } else if (mounted) {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'No se pudo procesar')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al procesar la cuota: $e')),
        );
      }
    }
  }

  Future<void> _mostrarDialogoRodarCuota(int cuotaId) async {
    String frecuencia = 'semanal';
    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Rodar cuota'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('¿Por cuánto tiempo se rodará la cuota?'),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: frecuencia,
                decoration: const InputDecoration(
                  labelText: 'Frecuencia',
                ),
                items: const [
                  DropdownMenuItem(value: 'semanal', child: Text('Semanal (7 días)')),
                  DropdownMenuItem(value: 'quincenal', child: Text('Quincenal (15 días)')),
                  DropdownMenuItem(value: 'mensual', child: Text('Mensual (30 días)')),
                ],
                onChanged: (value) => setDialogState(() => frecuencia = value ?? 'semanal'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _gestionarCuotaVencida(
                  cuotaId,
                  'rodar_cuota',
                  frecuencia: frecuencia,
                );
              },
              child: const Text('Rodar'),
            ),
          ],
        ),
      ),
    );
  }

  // ===== SEARCH & CLIENT INFO =====
  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _buscarSugerencias();
    });
  }

  Future<void> _buscarSugerencias() async {
    final texto = _busquedaController.text.trim();
    if (texto.isEmpty) {
      if (mounted) setState(() => _sugerencias = []);
      return;
    }

    setState(() => _buscando = true);
    try {
      final uid = SessionGlobal.usuarioId;
      final esNumero = RegExp(r'^\d+$').hasMatch(texto);
      final url = esNumero
          ? '$apiBaseUrl/api/clientes/buscar?cedula=$texto&usuario_id=$uid'
          : '$apiBaseUrl/api/clientes/buscar?nombre=$texto&usuario_id=$uid';

      final response = await apiGet(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        setState(() => _sugerencias = jsonDecode(response.body) as List);
      } else if (mounted) {
        setState(() => _sugerencias = []);
      }
    } catch (e) {
      if (mounted) setState(() => _sugerencias = []);
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  List<Widget> _buildUltimasCuotasAtrasadas(List historial, dynamic cliente, BuildContext ctx) {
    List<Widget> widgets = [];
    for (var p in historial) {
      if (p['pagado'] == true) continue;
      var cuotas = (p['cuotas'] as List).where((c) => c['pagada'] != true).toList();
      if (cuotas.isEmpty) continue;
      var ultima = cuotas.reduce((a, b) => (a['numero'] ?? 0) > (b['numero'] ?? 0) ? a : b);
      if (ultima['atrasada'] != true) continue;
      widgets.add(const Divider());
      widgets.add(Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.red.shade200),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Última cuota vencida', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
            Text('Cuota #${ultima['numero']} - ${formatearDinero(ultima['valor'])}'),
            Text('Vence: ${ultima['vencimiento']}'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _gestionarCuotaDesdeDialog(ultima['id'], 'aplazar', null, cliente);
                      },
                      icon: const Icon(Icons.date_range, size: 14),
                      label: const Text('Aplazar', style: TextStyle(fontSize: 11)),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _mostrarDialogoAplazarConInteres(ultima['id'], cliente);
                      },
                      icon: const Icon(Icons.percent, size: 14),
                      label: const Text('+ Interés', style: TextStyle(fontSize: 11)),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.deepOrange),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ));
    }
    return widgets;
  }

  Future<void> _gestionarCuotaDesdeDialog(int cuotaId, String accion, double? porcentaje, dynamic cliente) async {
    try {
      String url = '$apiBaseUrl/api/cobros/gestionar-cuota?cuota_id=$cuotaId&accion=$accion&usuario_id=${SessionGlobal.usuarioId}';
      if (porcentaje != null) url += '&nuevo_porcentaje=$porcentaje';
      final response = await apiPost(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        final data = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['mensaje'] ?? 'Cuota gestionada'), backgroundColor: Colors.green),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Error al gestionar cuota')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _mostrarDialogoAplazarConInteres(int cuotaId, dynamic cliente) async {
    final porcentajeController = TextEditingController(text: '20');
    final aplicar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aplazar con interés'),
        content: TextField(
          controller: porcentajeController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Porcentaje de interés'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aplicar')),
        ],
      ),
    );
    if (aplicar == true) {
      final pct = double.tryParse(porcentajeController.text.trim());
      if (pct == null || pct <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ingrese un porcentaje válido')));
        return;
      }
      await _gestionarCuotaDesdeDialog(cuotaId, 'aplazar_con_interes', pct, cliente);
    }
  }

  Future<void> _mostrarInfoCliente(dynamic cliente) async {
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/reportes/cliente/${cliente['id']}',
        ),
      );
      if (response.statusCode != 200 || !mounted) return;
      final data = jsonDecode(response.body);
      final historial = data['historial_prestamos'] as List;
      final cuotasPendientes = historial.expand((p) => (p['cuotas'] as List)
          .where((c) => !(c['pagada'] ?? false))).toList();

      // Count remaining periods grouped by frequency
      String infoPeriodos = '';
      String infoFechaPrestamo = '';
      for (var p in historial) {
        if (!(p['pagado'] ?? false)) {
          final freq = p['frecuencia'] ?? 'semanal';
          final cuotas = (p['cuotas'] as List).where(
            (c) => !(c['pagada'] ?? false)
          ).length;
          if (cuotas > 0) {
            infoPeriodos += '• ${cuotas} ${freq}(es) restantes\n';
          }
          // Show fecha_prestamo of the active loan
          if (p['fecha_prestamo'] != null) {
            final fp = p['fecha_prestamo'].toString();
            try {
              final dt = DateTime.parse(fp);
              infoFechaPrestamo =
                  'Préstamo del: ${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
            } catch (_) {
              infoFechaPrestamo = 'Préstamo del: $fp';
            }
          }
        }
      }

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(cliente['nombres'] ?? ''),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cédula: ${cliente['cedula'] ?? ''}'),
              Text('Tel: ${cliente['telefono'] ?? ''}'),
              Text('Día de cobro: ${cliente['dia_cobro'] ?? ''}'),
              const Divider(),
              Text(
                'Deuda Total: ${formatearDinero(data['resumen']['deuda_total'])}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                  color: Colors.red,
                ),
              ),
              const SizedBox(height: 4),
              Text('Préstamos activos: ${data['resumen']['total_prestamos'] - data['resumen']['prestamos_completos']}'),
              if (infoPeriodos.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Periodos restantes:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(infoPeriodos),
              ],
              if (infoFechaPrestamo.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  infoFechaPrestamo,
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    color: Colors.blueGrey,
                  ),
                ),
              ],
              if (cuotasPendientes.isNotEmpty) ...[
                const Divider(),
                const Text(
                  'Próxima cuota:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Text('Cuota #${cuotasPendientes[0]['numero']} - ${formatearDinero(cuotasPendientes[0]['valor'])}'),
                Text('Vence: ${cuotasPendientes[0]['vencimiento']}'),
              ],
              // Últimas cuotas atrasadas de cada préstamo
              ..._buildUltimasCuotasAtrasadas(historial, cliente, ctx),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RegistroCobrosScreen(clienteId: cliente['id'], clienteNombre: cliente['nombres']),
                  ),
                );
              },
              child: const Text('Registrar Cobro'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }

  Widget _buildVencidasTab() {
    if (_cargandoAlertas) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _cargarAlertasCuotasVencidas,
      child: _alertasCuotas.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                EmptyState(
                  icon: Icons.task_alt,
                  title: 'Sin cuotas vencidas',
                  message:
                      'Aquí aparecerán las cuotas atrasadas para rodarlas o aplicarles interés.',
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [_buildAlertasCuotasSection()],
            ),
    );
  }

  Widget _buildAlertasCuotasSection() {
    if (!_esAdmin) {
      return const SizedBox.shrink();
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Alertas de cuotas vencidas',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            if (_cargandoAlertas)
              const Center(child: CircularProgressIndicator())
            else if (_alertasCuotas.isEmpty)
              const Text('No hay cuotas vencidas por revisar')
            else
              ..._alertasCuotas.map((alerta) {
                final controller = _controladoresPorcentaje.putIfAbsent(
                  alerta['cuota_id'],
                  () => TextEditingController(text: '20'),
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10.0),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.orange.shade200),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${alerta['cliente_nombre']} • Cuota ${alerta['numero_cuota']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Vencida hace ${alerta['dias_atrasados']} días • Pendiente: ${formatearDinero(alerta['pendiente'])}',
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: controller,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Porcentaje',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ElevatedButton.icon(
                              onPressed: () =>
                                  _mostrarDialogoRodarCuota(alerta['cuota_id']),
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                visualDensity: VisualDensity.compact,
                                textStyle: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(Icons.date_range, size: 16),
                              label: const Text('Rodar cuota'),
                            ),
                            ElevatedButton.icon(
                              onPressed: () => _gestionarCuotaVencida(
                                alerta['cuota_id'],
                                'aplicar_interes',
                                nuevoPorcentaje: double.tryParse(
                                  controller.text,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                visualDensity: VisualDensity.compact,
                                textStyle: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              icon: const Icon(Icons.percent, size: 16),
                              label: const Text('Aplicar interés'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
          ],
        ),
      ),
    );
  }

  Widget _buildDevPanel() {
    final List<String> _todosDias = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    return _isLoadingDev
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: () async { await _cargarDevUsuarios(); },
            child: ListView.builder(
              itemCount: _devAdmins.length + (_solicitudes.isNotEmpty ? 1 : 0),
              itemBuilder: (_, i) {
                if (_solicitudes.isNotEmpty && i == 0) {
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    color: Colors.orange.shade50,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.pending_actions, color: Colors.orange.shade700, size: 22),
                              const SizedBox(width: 8),
                              Text('Solicitudes Pendientes (${_solicitudes.length})',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.orange.shade800)),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ..._solicitudes.map((s) => Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(s['nombres'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  Text(s['email'] ?? '', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                                  if ((s['mensaje'] ?? '').isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Icon(Icons.message, size: 14, color: Colors.grey.shade600),
                                          const SizedBox(width: 6),
                                          Expanded(child: Text(s['mensaje'], style: const TextStyle(fontSize: 12))),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton.icon(
                                        onPressed: () => _procesarSolicitudDev(s['id'], 'aprobar'),
                                        icon: const Icon(Icons.check_circle, color: Colors.green, size: 18),
                                        label: const Text('Aprobar', style: TextStyle(color: Colors.green)),
                                      ),
                                      const SizedBox(width: 4),
                                      TextButton.icon(
                                        onPressed: () => _procesarSolicitudDev(s['id'], 'rechazar'),
                                        icon: const Icon(Icons.cancel, color: Colors.red, size: 18),
                                        label: const Text('Rechazar', style: TextStyle(color: Colors.red)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          )),
                        ],
                      ),
                    ),
                  );
                }
                final adminIndex = _solicitudes.isNotEmpty ? i - 1 : i;
                final admin = _devAdmins[adminIndex];
                final workers = admin['trabajadores'] as List;
                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: ExpansionTile(
                    leading: Icon(
                      admin['activo'] ? Icons.check_circle : Icons.cancel,
                      color: admin['activo'] ? Colors.green : Colors.red,
                    ),
                    title: Text(admin['nombre'], style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text('${admin['email']} — Clientes: ${admin['clientes_count']}'),
                    onExpansionChanged: (expanded) {
                      if (expanded) _cargarDiasAdmin(admin);
                    },
                    children: [
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.settings, color: Colors.grey),
                        title: const Text('Opciones del administrador', style: TextStyle(fontSize: 13)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _mostrarOpcionesUsuario(admin['id'], admin['nombre'], admin['email'], admin['activo']),
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Días bloqueados para registrar:', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13)),
                            const SizedBox(height: 8),
                            if (admin['_loadingDias'])
                              const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2))
                            else
                              Wrap(
                                spacing: 6, runSpacing: 6,
                                children: _todosDias.map((dia) {
                                  final selected = (admin['_dias'] as List).contains(dia);
                                  return FilterChip(
                                    label: Text(dia[0].toUpperCase() + dia.substring(1), style: const TextStyle(fontSize: 12)),
                                    selected: selected,
                                    selectedColor: Colors.red.shade100,
                                    checkmarkColor: Colors.red,
                                    visualDensity: VisualDensity.compact,
                                    onSelected: (_) => _toggleDiaAdmin(admin, dia),
                                  );
                                }).toList(),
                              ),
                            if (!admin['_loadingDias'] && (admin['_dias'] as List).isEmpty)
                              const Padding(padding: EdgeInsets.only(top: 4),
                                child: Text('Ningún día bloqueado', style: TextStyle(fontSize: 11, color: Colors.green, fontStyle: FontStyle.italic))),
                          ],
                        ),
                      ),
                      const Divider(),
                      if (workers.isEmpty)
                        const Padding(padding: EdgeInsets.all(8), child: Text('Sin trabajadores', style: TextStyle(color: Colors.grey)))
                      else
                        ...workers.map((w) => ListTile(
                              leading: Icon(w['activo'] ? Icons.person : Icons.person_off, color: w['activo'] ? Colors.blue : Colors.red),
                              title: Text(w['nombre']),
                              subtitle: Text(w['email']),
                            )),
                    ],
                  ),
                );
              },
            ),
          );
  }

  Widget _filtroPill<T>({
    required T value,
    required IconData icon,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 42,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.7),
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                value: value,
                isExpanded: true,
                isDense: true,
                borderRadius: BorderRadius.circular(16),
                icon: Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
                items: items,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text("Bienvenido, " + (SessionGlobal.nombreUsuario ?? '')),
        backgroundColor: Colors.blueAccent,
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
            onPressed: () {
              if (_esDesarrollador) {
                _cargarDevUsuarios();
              } else {
                _cargarClientesPorDia();
                if (_esAdmin) _cargarAlertasCuotasVencidas();
              }
            },
          ),
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Theme.of(context).colorScheme.primary,
                    Theme.of(context).colorScheme.primary.withValues(alpha: 0.78),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.account_circle,
                    size: 60,
                    color: Colors.white,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    SessionGlobal.nombreUsuario != null
                        ? 'Usuario: ${SessionGlobal.nombreUsuario}'
                        : 'Usuario',
                    style: const TextStyle(color: Colors.white, fontSize: 18),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Rol: ${SessionGlobal.rol}',
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                ],
              ),
            ),
            // MENÚ SOLO PARA ADMINISTRADOR
            if (SessionGlobal.rol == 'administrador') ...[
              ListTile(
                leading: const Icon(
                  Icons.person_add_alt_1,
                  color: Colors.purple,
                ),
                title: const Text('Registrar Trabajador'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroTrabajadorScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.manage_accounts,
                  color: Colors.blueGrey,
                ),
                title: const Text('Administrar Trabajadores'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GestionTrabajadoresScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.calendar_month, color: Colors.orange),
                title: const Text('Asignar Días'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AsignarDiasScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.person_add, color: Colors.green),
                title: const Text('Registrar Cliente'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroClienteScreen(),
                    ),
                  ).then((_) => _cargarClientesPorDia());
                },
              ),
              ListTile(
                leading: const Icon(Icons.group, color: Colors.teal),
                title: const Text('Administrar Clientes'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GestionClientesScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.book, color: Colors.brown),
                title: const Text('Cliente Anterior (Libro)'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroClienteAnteriorScreen(),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.attach_money, color: Colors.blue),
                title: const Text('Registrar Cobro'),
                onTap: () async {
                  Navigator.pop(context);
                  if (await verificarBloqueo(context)) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroCobrosScreen(),
                    ),
                  );
                  _cargarClientesPorDia();
                },
              ),
              ListTile(
                leading: const Icon(Icons.add_card, color: Colors.orange),
                title: const Text('Nuevo Préstamo'),
                onTap: () async {
                  Navigator.pop(context);
                  if (await verificarBloqueo(context)) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const NuevoPrestamoScreen(),
                    ),
                  );
                  _cargarClientesPorDia();
                },
              ),
              const Divider(),
            ],
            // MENÚ PARA TRABAJADOR
            if (SessionGlobal.rol == 'trabajador') ...[
              ListTile(
                leading: const Icon(Icons.attach_money, color: Colors.blue),
                title: const Text('Registrar Cobro'),
                onTap: () async {
                  Navigator.pop(context);
                  if (await verificarBloqueo(context)) return;
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const RegistroCobrosScreen(),
                    ),
                  );
                  _cargarClientesPorDia();
                },
              ),
              ListTile(
                leading: const Icon(Icons.search, color: Colors.purple),
                title: const Text('Buscar Cliente'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const BuscarClienteScreen(),
                    ),
                  );
                },
              ),
              const Divider(),
            ],
            // OPCIONES COMUNES
            if (SessionGlobal.rol != 'desarrollador')
              ListTile(
                leading: const Icon(Icons.bar_chart, color: Colors.teal),
                title: const Text('Resumen del Día'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ResumenDiaScreen()),
                  );
                },
              ),
            const Divider(),
            ListTile(
              leading: Icon(Icons.logout, color: Colors.red.shade600),
              title: Text(
                'Cerrar sesión',
                style: TextStyle(
                  color: Colors.red.shade600,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: () {
                Navigator.pop(context);
                SessionGlobal.usuarioId = null;
                ApiSession.token = null;
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                );
              },
            ),
          ],
        ),
      ),
      body: _esDesarrollador
          ? _buildDevPanel()
          : _tabIndex == 1
              ? const RegistroCobrosScreen(embedded: true)
              : _tabIndex == 2
                  ? (_esAdmin
                      ? _buildVencidasTab()
                      : const ResumenDiaScreen(embedded: true))
                  : _tabIndex == 3
                      ? const ResumenDiaScreen(embedded: true)
                      : Column(
        children: [
          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.06),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: TextField(
                controller: _busquedaController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Buscar cliente por nombre o cédula',
                  hintStyle: TextStyle(
                    fontSize: 14,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: scheme.primary,
                  ),
                  suffixIcon: _buscando
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.transparent,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide(
                      color: scheme.primary.withValues(alpha: 0.55),
                      width: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Suggestions
          if (_sugerencias.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              constraints: const BoxConstraints(maxHeight: 200),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _sugerencias.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final c = _sugerencias[i];
                  return ListTile(
                    leading: InitialsAvatar(name: c['nombres'] ?? ''),
                    title: Text(c['nombres'] ?? ''),
                    subtitle: Text('${c['cedula']} · ${c['dia_cobro'] ?? ''}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      setState(() {
                        _busquedaController.clear();
                        _sugerencias = [];
                      });
                      _mostrarInfoCliente(c);
                    },
                  );
                },
              ),
            ),
          // Filters
          if (_esAdmin) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: _filtroPill<String?>(
                      value: _filtroDia,
                      icon: Icons.calendar_today_rounded,
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Todos'),
                        ),
                        ..._diasSemana.map(
                          (dia) => DropdownMenuItem(
                            value: dia,
                            child: Text(
                              dia[0].toUpperCase() + dia.substring(1),
                            ),
                          ),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() => _filtroDia = v);
                        _cargarClientesPorDia();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _filtroPill<String?>(
                      value: _filtroFrecuencia,
                      icon: Icons.repeat_rounded,
                      items: const [
                        DropdownMenuItem(value: null, child: Text('Todas')),
                        DropdownMenuItem(
                          value: 'semanal',
                          child: Text('Semanal'),
                        ),
                        DropdownMenuItem(
                          value: 'quincenal',
                          child: Text('Quincenal'),
                        ),
                        DropdownMenuItem(
                          value: 'mensual',
                          child: Text('Mensual'),
                        ),
                      ],
                      onChanged: (v) {
                        setState(() => _filtroFrecuencia = v);
                        _cargarClientesPorDia();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          // Worker day selector
          if (!_esAdmin)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: _filtroPill<String?>(
                value: _diaSeleccionado,
                icon: Icons.calendar_today_rounded,
                items: _diasSemana
                    .map(
                      (dia) => DropdownMenuItem<String?>(
                        value: dia,
                        child: Text(dia[0].toUpperCase() + dia.substring(1)),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  setState(() => _diaSeleccionado = v ?? diaActualEspanol());
                  _cargarClientesPorDia();
                },
              ),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: _cargandoClientes
                ? const Center(child: CircularProgressIndicator())
                : _clientes.isEmpty
                    ? ListView(
                        children: [
                          EmptyState(
                            icon: Icons.people_outline,
                            title: _esAdmin
                                ? (_filtroDia == null
                                    ? 'Aún no hay clientes'
                                    : 'Sin clientes para este día')
                                : 'Sin clientes para este día',
                            message: _esAdmin
                                ? 'Cambia el filtro de día o registra un cliente desde el menú lateral.'
                                : 'Elige otro día en el selector para ver tus cobros.',
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(
                            child: ReorderableListView(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              onReorder: (oldIndex, newIndex) {
                                setState(() {
                                  if (newIndex > oldIndex) newIndex--;
                                  final cliente = _clientes.removeAt(oldIndex);
                                  _clientes.insert(newIndex, cliente);
                                });
                                _guardarOrdenClientes();
                              },
                              buildDefaultDragHandles: false,
                              children: _clientes.asMap().entries.map((entry) {
                                final i = entry.key;
                                final cliente = entry.value;
                                return Card(
                                  key: ValueKey(cliente['id']),
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(18),
                                    onTap: () => _mostrarInfoCliente(cliente),
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
                                      child: Row(
                                        children: [
                                          ReorderableDragStartListener(
                                            index: i,
                                            child: Padding(
                                              padding: const EdgeInsets.symmetric(horizontal: 6),
                                              child: Icon(
                                                Icons.drag_indicator,
                                                color: Colors.grey.shade400,
                                              ),
                                            ),
                                          ),
                                          InitialsAvatar(
                                            name: cliente['nombres'] ?? '',
                                            radius: 20,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        '${i + 1}. ${cliente['nombres'] ?? ''}',
                                                        style: const TextStyle(
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 15,
                                                        ),
                                                        overflow: TextOverflow.ellipsis,
                                                      ),
                                                    ),
                                                    if (cliente['deuda_total'] != null)
                                                      Container(
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                          vertical: 3,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: Colors.red.shade50,
                                                          borderRadius: BorderRadius.circular(8),
                                                        ),
                                                        child: Text(
                                                          formatearDinero(cliente['deuda_total']),
                                                          style: TextStyle(
                                                            color: Colors.red.shade700,
                                                            fontWeight: FontWeight.w700,
                                                            fontSize: 12,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 5),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: [
                                                    MetaChip(
                                                      icon: Icons.badge_outlined,
                                                      label: '${cliente['cedula'] ?? ''}',
                                                    ),
                                                    MetaChip(
                                                      icon: Icons.phone_outlined,
                                                      label: '${cliente['telefono'] ?? ''}',
                                                    ),
                                                    MetaChip(
                                                      icon: Icons.event_outlined,
                                                      label: '${cliente['dia_cobro'] ?? _diaSeleccionado}',
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const Icon(Icons.chevron_right),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
          ),
        ],
      ),
      bottomNavigationBar: _esDesarrollador
          ? null
          : NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (index) {
                setState(() => _tabIndex = index);
                if (index == 0) _cargarClientesPorDia();
                if (index == 2 && _esAdmin) _cargarAlertasCuotasVencidas();
              },
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.people_outline),
                  selectedIcon: Icon(Icons.people),
                  label: 'Clientes',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale),
                  label: 'Cobros',
                ),
                if (_esAdmin)
                  const NavigationDestination(
                    icon: Icon(Icons.warning_amber_outlined),
                    selectedIcon: Icon(Icons.warning_amber_rounded),
                    label: 'Vencidas',
                  ),
                const NavigationDestination(
                  icon: Icon(Icons.insights_outlined),
                  selectedIcon: Icon(Icons.insights),
                  label: 'Resumen',
                ),
              ],
            ),
    );
  }
}

// ============= REGISTRO DE TRABAJADOR (SOLO ADMIN) =============
class RegistroTrabajadorScreen extends StatefulWidget {
  const RegistroTrabajadorScreen({super.key});

  @override
  _RegistroTrabajadorScreenState createState() =>
      _RegistroTrabajadorScreenState();
}

class _RegistroTrabajadorScreenState extends State<RegistroTrabajadorScreen> {
  final _nombreController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;

  Future<void> _registrarTrabajador() async {
    if (_nombreController.text.isEmpty ||
        _emailController.text.isEmpty ||
        _passwordController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Complete todos los campos")),
      );
      return;
    }

    if (_passwordController.text.length > 72) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("La contraseña no puede tener más de 72 caracteres."),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/registrar-trabajador?admin_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': _nombreController.text,
          'email': _emailController.text,
          'password': _passwordController.text,
          'rol': 'trabajador',
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['mensaje'] ?? 'Trabajador registrado')),
        );
        _nombreController.clear();
        _emailController.clear();
        _passwordController.clear();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error en registro')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error de conexión: $e")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Registrar Trabajador"),
        backgroundColor: Colors.purple,
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            children: [
              const Icon(
                Icons.person_add_alt_1,
                size: 80,
                color: Colors.purple,
              ),
              const SizedBox(height: 20),
              const Text(
                "Registrar Nuevo Trabajador",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _nombreController,
                decoration: const InputDecoration(
                  labelText: "Nombre Completo",
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _emailController,
                decoration: const InputDecoration(
                  labelText: "Email",
                  prefixIcon: Icon(Icons.email),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: "Contraseña",
                  prefixIcon: Icon(Icons.lock),
                ),
              ),
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _registrarTrabajador,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.purple,
                  ),
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text("Registrar Trabajador"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============= ASIGNAR DÍAS A TRABAJADORES =============
class AsignarDiasScreen extends StatefulWidget {
  const AsignarDiasScreen({super.key});

  @override
  _AsignarDiasScreenState createState() => _AsignarDiasScreenState();
}

class _AsignarDiasScreenState extends State<AsignarDiasScreen> {
  List<dynamic> _trabajadores = [];
  List<dynamic> _asignaciones = [];
  int? _trabajadorSeleccionado;
  String _diaSeleccionado = 'lunes';
  bool _cargando = false;

  final List<String> _diasSemana = [
    'lunes',
    'martes',
    'miércoles',
    'jueves',
    'viernes',
    'sábado',
    'domingo',
  ];

  @override
  void initState() {
    super.initState();
    _cargarDatos();
  }

  Future<void> _cargarDatos() async {
    setState(() => _cargando = true);
    try {
      final resTrabajadores = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/admin/listar-trabajadores?admin_id=${SessionGlobal.usuarioId}',
        ),
      );
      final resAsignaciones = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/admin/listar-asignaciones?admin_id=${SessionGlobal.usuarioId}',
        ),
      );

      if (resTrabajadores.statusCode == 200 &&
          resAsignaciones.statusCode == 200) {
        setState(() {
          _trabajadores = jsonDecode(resTrabajadores.body);
          _asignaciones = jsonDecode(resAsignaciones.body);
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error al cargar datos: $e")));
    } finally {
      setState(() => _cargando = false);
    }
  }

  Future<void> _asignarDia() async {
    if (_trabajadorSeleccionado == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Seleccione un trabajador")));
      return;
    }

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/asignar-trabajador-dia?admin_id=${SessionGlobal.usuarioId}&trabajador_id=$_trabajadorSeleccionado&dia=$_diaSeleccionado',
        ),
      );

      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Día asignado correctamente")),
        );
        _cargarDatos();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al asignar día')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    }
  }

  Future<void> _desasignar(int asignacionId) async {
    try {
      final asignacion = _asignaciones.firstWhere(
        (a) => a['id'] == asignacionId,
      );
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/desasignar-trabajador-dia?admin_id=${SessionGlobal.usuarioId}&trabajador_id=${asignacion['trabajador_id']}&dia=${asignacion['dia']}',
        ),
      );
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("Asignación eliminada")));
        _cargarDatos();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al desasignar')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Asignar Días"),
        backgroundColor: Colors.orange,
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Asignar día a trabajador',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 15),
                    DropdownButtonFormField<int>(
                      decoration: const InputDecoration(
                        labelText: 'Trabajador',
                      ),
                      items: _trabajadores
                          .map<DropdownMenuItem<int>>(
                            (t) => DropdownMenuItem<int>(
                              value: t['id'],
                              child: Text(t['nombre']),
                            ),
                          )
                          .toList(),
                      value: _trabajadorSeleccionado,
                      onChanged: (value) =>
                          setState(() => _trabajadorSeleccionado = value),
                    ),
                    const SizedBox(height: 15),
                    DropdownButtonFormField<String>(
                      decoration: const InputDecoration(
                        labelText: 'Día',
                      ),
                      items: _diasSemana
                          .map(
                            (dia) => DropdownMenuItem<String>(
                              value: dia,
                              child: Text(
                                dia[0].toUpperCase() + dia.substring(1),
                              ),
                            ),
                          )
                          .toList(),
                      value: _diaSeleccionado,
                      onChanged: (value) =>
                          setState(() => _diaSeleccionado = value ?? 'lunes'),
                    ),
                    const SizedBox(height: 15),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: _asignarDia,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                        ),
                        child: const Text('Asignar Día'),
                      ),
                    ),
                    const SizedBox(height: 25),
                    const Text(
                      'Asignaciones actuales',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _asignaciones.isEmpty
                        ? const Text('No hay asignaciones')
                        : ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _asignaciones.length,
                            itemBuilder: (context, idx) {
                              final asignacion = _asignaciones[idx];
                              return Card(
                                child: ListTile(
                                  title: Text(
                                    '${asignacion['trabajador_nombre']}',
                                  ),
                                  subtitle: Text('Día: ${asignacion['dia']}'),
                                  trailing: IconButton(
                                    icon: const Icon(
                                      Icons.delete,
                                      color: Colors.red,
                                    ),
                                    onPressed: () =>
                                        _desasignar(asignacion['id']),
                                  ),
                                ),
                              );
                            },
                          ),
                  ],
                ),
              ),
            ),
    );
  }
}

// ============= ADMINISTRAR TRABAJADORES =============
class GestionTrabajadoresScreen extends StatefulWidget {
  const GestionTrabajadoresScreen({super.key});

  @override
  _GestionTrabajadoresScreenState createState() =>
      _GestionTrabajadoresScreenState();
}

class _GestionTrabajadoresScreenState extends State<GestionTrabajadoresScreen> {
  List<dynamic> _trabajadores = [];
  bool _cargando = false;

  @override
  void initState() {
    super.initState();
    _cargarTrabajadores();
  }

  Future<void> _cargarTrabajadores() async {
    setState(() => _cargando = true);
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/admin/listar-trabajadores?admin_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200) {
        setState(() => _trabajadores = jsonDecode(response.body));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      setState(() => _cargando = false);
    }
  }

  Future<void> _confirmarEliminar(Map<String, dynamic> trabajador) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar Trabajador'),
        content: Text(
          '¿Estás seguro de desactivar a "${trabajador['nombre']}"?\n\n'
          'El trabajador dejará de tener acceso al sistema. '
          'Esta acción puede revertirse desde la edición.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/eliminar-trabajador?admin_id=${SessionGlobal.usuarioId}&trabajador_id=${trabajador['id']}',
        ),
      );
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Trabajador desactivado')));
        _cargarTrabajadores();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error['detail'] ?? 'Error al eliminar trabajador'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _editarTrabajadorDialog(Map<String, dynamic> trabajador) async {
    final nombreController = TextEditingController(text: trabajador['nombre']);
    final emailController = TextEditingController(text: trabajador['email']);
    bool activo = trabajador['activo'] ?? true;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Editar Trabajador'),
          content: SingleChildScrollView(
            child: Column(
              children: [
                TextField(
                  controller: nombreController,
                  decoration: const InputDecoration(labelText: 'Nombre'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: emailController,
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  title: const Text('Activo'),
                  value: activo,
                  onChanged: (value) => setDialogState(() => activo = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(context);
                await _editarTrabajador(
                  trabajador['id'],
                  nombreController.text,
                  emailController.text,
                  activo,
                );
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editarTrabajador(
    int id,
    String nombre,
    String email,
    bool activo,
  ) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/editar-trabajador?admin_id=${SessionGlobal.usuarioId}&trabajador_id=$id',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'nombres': nombre, 'email': email, 'activo': activo}),
      );
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Trabajador actualizado')));
        _cargarTrabajadores();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error['detail'] ?? 'Error al editar trabajador'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administrar Trabajadores'),
        backgroundColor: Colors.blueGrey,
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              itemCount: _trabajadores.length,
              itemBuilder: (context, index) {
                final trabajador = _trabajadores[index];
                final activo = trabajador['activo'] ?? true;
                return Card(
                  color: activo ? null : Colors.grey.shade100,
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: activo ? Colors.green : Colors.grey,
                      child: Icon(
                        activo ? Icons.person : Icons.person_off,
                        color: Colors.white,
                      ),
                    ),
                    title: Text(
                      trabajador['nombre'] ?? '',
                      style: TextStyle(
                        color: activo ? null : Colors.grey,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Email: ${trabajador['email'] ?? ''}'),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: activo ? Colors.green.shade50 : Colors.red.shade50,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                activo ? 'Activo' : 'Inactivo',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: activo ? Colors.green.shade800 : Colors.red.shade800,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${trabajador['dias_asignados']?.length ?? 0} días',
                              style: const TextStyle(fontSize: 11, color: Colors.grey),
                            ),
                            if ((trabajador['clientes_asignados'] ?? 0) > 0)
                              Text(
                                ' • ${trabajador['clientes_asignados']} clientes',
                                style: const TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                          ],
                        ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit, color: Colors.green),
                          onPressed: () => _editarTrabajadorDialog(trabajador),
                        ),
                        IconButton(
                          icon: Icon(
                            activo ? Icons.delete : Icons.restore,
                            color: activo ? Colors.red : Colors.orange,
                          ),
                          onPressed: () {
                            if (activo) {
                              _confirmarEliminar(trabajador);
                            } else {
                              _editarTrabajadorDialog(trabajador);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

// ============= ADMINISTRAR CLIENTES =============
class GestionClientesScreen extends StatefulWidget {
  const GestionClientesScreen({super.key});

  @override
  _GestionClientesScreenState createState() => _GestionClientesScreenState();
}

class _GestionClientesScreenState extends State<GestionClientesScreen> {
  List<dynamic> _clientes = [];
  bool _cargando = false;

  @override
  void initState() {
    super.initState();
    _cargarClientes();
  }

  Future<void> _cargarClientes() async {
    setState(() => _cargando = true);
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/admin/listar-clientes?admin_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200) {
        setState(() => _clientes = jsonDecode(response.body));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      setState(() => _cargando = false);
    }
  }

  Future<void> _eliminarCliente(int id) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/eliminar-cliente?admin_id=${SessionGlobal.usuarioId}&cliente_id=$id',
        ),
      );
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Cliente eliminado permanentemente')));
        _cargarClientes();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error['detail'] ?? 'Error al eliminar cliente'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _mostrarDetallesClienteAdmin(
    Map<String, dynamic> cliente,
  ) async {
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/reportes/cliente/${cliente['id']}',
        ),
      );

      if (response.statusCode != 200) {
        throw Exception('No se pudo cargar el reporte');
      }

      final data = jsonDecode(response.body);
      final historial = data['historial_prestamos'] as List;

      if (!mounted) return;

      // Collect all pagos from all prestamos
      List<Map<String, dynamic>> todosLosPagos = [];
      for (var prestamo in historial) {
        final pagos = prestamo['pagos'] as List? ?? [];
        for (var p in pagos) {
          todosLosPagos.add({
            ...p,
            'prestamo_id': prestamo['prestamo_id'],
            'monto_prestado': prestamo['monto_prestado'],
          });
        }
      }
      todosLosPagos.sort(
        (a, b) => (b['fecha_pago'] ?? '').toString().compareTo(
          (a['fecha_pago'] ?? '').toString(),
        ),
      );

      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(cliente['nombres'] ?? 'Cliente'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Deuda total: ${formatearDinero(data['resumen']['deuda_total'])}'),
                Text('Préstamos totales: ${data['resumen']['total_prestamos']}'),
                Text('Préstamos completos: ${data['resumen']['prestamos_completos']}'),
                Text('Préstamos atrasados: ${data['resumen']['prestamos_atrasados']}'),
                const Divider(height: 20),
                const Text(
                  'Historial de Pagos',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                if (todosLosPagos.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(8.0),
                    child: Text('No hay pagos registrados'),
                  )
                else
                  ...todosLosPagos.map((p) {
                    String estado = 'Pagada';
                    int? numeroCuota;
                    for (var prestamo in historial) {
                      for (var c in (prestamo['cuotas'] as List)) {
                        if (c['id'] == p['cuota_id']) {
                          numeroCuota = c['numero'];
                          if (c['pagada'] == true && (c['valor_pagado'] ?? 0) < (c['valor'] ?? 0)) {
                            estado = 'Pagada parcialmente';
                          }
                          break;
                        }
                      }
                    }
                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Cuota #${numeroCuota ?? p['cuota_id']} - $estado',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            Text('Monto: ${formatearDinero(p['cantidad_pagada'])}'),
                            Text('Fecha: ${p['fecha_pago']}'),
                          ],
                        ),
                      ),
                    );
                  }),
                const Divider(height: 20),
                const Text(
                  'Cuotas',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
                ...historial.expand((prestamo) {
                  final cuotas = prestamo['cuotas'] as List;
                  return cuotas.map<Widget>((cuota) {
                    final pagada = cuota['pagada'] ?? false;
                    final vencimiento = DateTime.tryParse(
                      cuota['vencimiento'].toString(),
                    );
                    final atrasada =
                        vencimiento != null &&
                        !vencimiento.isAfter(DateTime.now()) &&
                        !pagada;
                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Cuota #${cuota['numero']}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    decoration: pagada
                                        ? TextDecoration.lineThrough
                                        : null,
                                    color: pagada ? Colors.grey : null,
                                  ),
                                ),
                                if (pagada)
                                  const Icon(Icons.check_circle,
                                      color: Colors.green, size: 20)
                                else if (atrasada)
                                  const Icon(Icons.warning,
                                      color: Colors.red, size: 20),
                              ],
                            ),
                            Text('Valor: ${formatearDinero(cuota['valor'])}'),
                            Text('Vence: ${cuota['vencimiento']}'),
                            Text(
                              pagada
                                  ? 'Pagado: ${formatearDinero(cuota['valor_pagado'])}'
                                  : 'Pendiente: ${formatearDinero(cuota['pendiente'])}',
                            ),
                            if (atrasada)
                              Padding(
                                padding: const EdgeInsets.only(top: 8.0),
                                child: ElevatedButton.icon(
                                  onPressed: () async {
                                    final montoController =
                                        TextEditingController();
                                    final aplicar = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text(
                                          'Aumentar interés de mora',
                                        ),
                                        content: TextField(
                                          controller: montoController,
                                          keyboardType:
                                              TextInputType.number,
                                          decoration: const InputDecoration(
                                            labelText: 'Monto de interés',
                                          ),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(
                                              context,
                                              false,
                                            ),
                                            child: const Text('Cancelar'),
                                          ),
                                          ElevatedButton(
                                            onPressed: () => Navigator.pop(
                                              context,
                                              true,
                                            ),
                                            child: const Text('Aplicar'),
                                          ),
                                        ],
                                      ),
                                    );

                                    if (aplicar == true) {
                                      final monto = double.tryParse(
                                        montoController.text.trim(),
                                      );
                                      if (monto == null || monto <= 0) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Ingrese un monto válido',
                                            ),
                                          ),
                                        );
                                        return;
                                      }
                                      await _aplicarInteresCuota(
                                        cuota['id'],
                                        monto,
                                      );
                                      Navigator.pop(context);
                                    }
                                  },
                                  icon: const Icon(
                                    Icons.warning_amber_rounded,
                                  ),
                                  label: const Text('Aumentar interés'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }).toList();
                }),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _aplicarInteresCuota(int cuotaId, double monto) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/agregar-interes-mora?admin_id=${SessionGlobal.usuarioId}&cuota_id=$cuotaId&monto_interes=$monto',
        ),
      );

      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Interés agregado correctamente'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        final body = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(body['detail'] ?? 'No se pudo aplicar el interés'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _editarClienteDialog(Map<String, dynamic> cliente) async {
    final nombresController = TextEditingController(text: cliente['nombres']);
    final telefonoController = TextEditingController(text: cliente['telefono']);
    String diaCobro = cliente['dia_cobro'] ?? 'lunes';
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Editar Cliente'),
        content: SingleChildScrollView(
          child: Column(
            children: [
              TextField(
                controller: nombresController,
                decoration: const InputDecoration(labelText: 'Nombres'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: telefonoController,
                decoration: const InputDecoration(labelText: 'Teléfono'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: diaCobro,
                decoration: const InputDecoration(labelText: 'Día de cobro'),
                items:
                    [
                          'lunes',
                          'martes',
                          'miércoles',
                          'jueves',
                          'viernes',
                          'sábado',
                          'domingo',
                        ]
                        .map(
                          (dia) => DropdownMenuItem(
                            value: dia,
                            child: Text(
                              dia[0].toUpperCase() + dia.substring(1),
                            ),
                          ),
                        )
                        .toList(),
                onChanged: (value) => diaCobro = value ?? 'lunes',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(context);
              await _editarCliente(
                cliente['id'],
                nombresController.text,
                telefonoController.text,
                diaCobro,
              );
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  Future<void> _editarCliente(
    int id,
    String nombres,
    String telefono,
    String diaCobro,
  ) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/editar-cliente?admin_id=${SessionGlobal.usuarioId}&cliente_id=$id',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': nombres,
          'telefono': telefono,
          'dia_cobro': diaCobro,
        }),
      );
      if (response.statusCode == 200) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Cliente actualizado')));
        _cargarClientes();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al editar cliente')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administrar Clientes'),
        backgroundColor: Colors.teal,
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _clientes.isEmpty
              ? const EmptyState(
                  icon: Icons.people_outline,
                  title: 'Sin clientes',
                  message: 'No hay clientes registrados todavía.',
                )
              : ListView.builder(
                  itemCount: _clientes.length,
                  itemBuilder: (context, index) {
                    final cliente = _clientes[index];
                    return Card(
                      child: ListTile(
                        leading: InitialsAvatar(name: cliente['nombres'] ?? ''),
                        title: Text(cliente['nombres'] ?? ''),
                    subtitle: Text(
                      'Día: ${cliente['dia_cobro'] ?? ''} | Tel: ${cliente['telefono'] ?? ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(
                            Icons.receipt_long,
                            color: Colors.orange,
                          ),
                          onPressed: () =>
                              _mostrarDetallesClienteAdmin(cliente),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit, color: Colors.green),
                          onPressed: () => _editarClienteDialog(cliente),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          onPressed: () => _eliminarCliente(cliente['id']),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _MenuCard extends StatelessWidget {
  final IconData icon;
  final String titulo;
  final VoidCallback onTap;

  const _MenuCard({
    required this.icon,
    required this.titulo,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Card(
        elevation: 5,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 50, color: Colors.blue),
            const SizedBox(height: 10),
            Text(
              titulo,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }
}

// ============= REGISTRO DE CLIENTE =============
class RegistroClienteScreen extends StatefulWidget {
  const RegistroClienteScreen({super.key});

  @override
  _RegistroClienteScreenState createState() => _RegistroClienteScreenState();
}

class _RegistroClienteScreenState extends State<RegistroClienteScreen> {
  final _nombresController = TextEditingController();
  final _cedulaController = TextEditingController();
  final _telefonoController = TextEditingController();
  final _montoController = TextEditingController();
  final _cuotasController = TextEditingController();
  String _diaCobro = 'lunes';
  String _frecuencia = 'mensual';
  double _interes = 20.0;
  bool _isLoading = false;
  bool _bloqueado = false;
  bool _diaDisponible = true;
  List<String> _diasBloqueados = [];
  final List<String> _todosDias = [
    'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo',
  ];

  @override
  void initState() {
    super.initState();
    _verificarBloqueo();
  }

  List<String> get _diasDisponibles =>
      _todosDias.where((d) => !_diasBloqueados.contains(d)).toList();

  Future<void> _verificarBloqueo() async {
    final bloqueado = await CierreDiaService.isBlockedNow();
    bool disponible = true;
    List<String> diasBloqueados = [];
    try {
      final resp = await apiGet(Uri.parse(
        '$apiBaseUrl/api/clientes/verificar-dia?usuario_id=${SessionGlobal.usuarioId}',
      ));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        disponible = data['disponible'] ?? true;
        diasBloqueados = List<String>.from(data['dias_bloqueados'] ?? []);
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _bloqueado = bloqueado;
        _diaDisponible = disponible;
        _diasBloqueados = diasBloqueados;
        if (_diasBloqueados.contains(_diaCobro)) {
          _diaCobro = _diasDisponibles.isNotEmpty ? _diasDisponibles.first : 'lunes';
        }
      });
    }
  }

  Future<void> _registrarCliente() async {
    if (await verificarBloqueo(context)) return;

    if (_nombresController.text.isEmpty ||
        _cedulaController.text.isEmpty ||
        _telefonoController.text.isEmpty ||
        _montoController.text.isEmpty ||
        _cuotasController.text.isEmpty ||
        _diaCobro.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Complete todos los campos")),
      );
      return;
    }

    final cobrarCartulina = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cobrar cartulina?'),
        content: const Text('¿Desea cobrar el valor de la cartulina en este préstamo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí')),
        ],
      ),
    );
    if (cobrarCartulina == null) return;

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/clientes/registrar-con-prestamo?admin_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': _nombresController.text,
          'cedula': _cedulaController.text,
          'telefono': _telefonoController.text,
          'dia_cobro': _diaCobro,
          'monto_prestado': parseMonto(_montoController.text),
          'interes_porcentaje': _interes,
          'numero_cuotas': int.parse(_cuotasController.text),
          'frecuencia': _frecuencia,
          'cobrar_cartulina': cobrarCartulina,
        }),
      );

      if (response.statusCode == 200) {
        if (mounted) {
          final d = jsonDecode(response.body);
          final montoPrestado = d['monto_prestado'] ?? 0;
          final cartulina = d['valor_cartulina'] ?? 0;
          final totalEntregado = d['total_entregado'] ?? 0;
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Préstamo Registrado'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Cliente: ${_nombresController.text}'),
                  const SizedBox(height: 8),
                  Text('Valor prestado: ${formatearDinero(montoPrestado)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('Cartulina: -${formatearDinero(cartulina)}', style: TextStyle(color: Colors.grey.shade600)),
                  const Divider(),
                  Text('Total a pagar: ${formatearDinero(d['total_deuda'])}'),
                  Text('Cuotas: ${d['numero_cuotas']} de ${formatearDinero(d['valor_cuota'])}'),
                  const SizedBox(height: 8),
                  Text('Valor recibido: ${formatearDinero(totalEntregado)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Aceptar')),
              ],
            ),
          );
        }
        _nombresController.clear();
        _cedulaController.clear();
        _telefonoController.clear();
        _montoController.clear();
        _cuotasController.clear();
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error['detail'] ?? 'Error')));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Registrar Cliente")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            children: [
              TextField(
                controller: _nombresController,
                decoration: const InputDecoration(
                  labelText: "Nombres y Apellidos",
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _cedulaController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: "Cédula",
                  prefixIcon: Icon(Icons.badge),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _telefonoController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: "Teléfono",
                  prefixIcon: Icon(Icons.phone),
                ),
              ),
              const SizedBox(height: 15),
              DropdownButtonFormField<String>(
                value: _diaCobro,
                decoration: const InputDecoration(
                  labelText: "Día de cobro",
                  prefixIcon: Icon(Icons.calendar_today),
                ),
                items: _diasDisponibles
                    .map(
                      (dia) => DropdownMenuItem(
                        value: dia,
                        child: Text(
                          dia[0].toUpperCase() + dia.substring(1),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    _diaCobro = value ?? _diasDisponibles.first;
                  });
                },
              ),
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.attach_money, color: Colors.black54, size: 20),
                    SizedBox(width: 8),
                    Text(
                      "Datos del Préstamo",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.calendar_today, size: 18, color: Colors.grey),
                  const SizedBox(width: 8),
                  Text(
                    'Fecha del préstamo: ${DateTime.now().day.toString().padLeft(2, '0')}/${DateTime.now().month.toString().padLeft(2, '0')}/${DateTime.now().year}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _montoController,
                keyboardType: TextInputType.number,
                onChanged: (_) => _onMontoChanged(_montoController),
                decoration: const InputDecoration(
                  labelText: "Monto a prestar",
                  prefixIcon: Icon(Icons.attach_money),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _cuotasController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: "Número de cuotas",
                  prefixIcon: Icon(Icons.numbers),
                ),
              ),
              const SizedBox(height: 15),
              DropdownButtonFormField<String>(
                value: _frecuencia,
                decoration: const InputDecoration(
                  labelText: "Frecuencia",
                  prefixIcon: Icon(Icons.schedule),
                ),
                items: ['semanal', 'quincenal', 'mensual']
                    .map(
                      (f) => DropdownMenuItem(
                        value: f,
                        child: Text(f[0].toUpperCase() + f.substring(1)),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  setState(() {
                    _frecuencia = value ?? 'mensual';
                  });
                },
              ),
              const SizedBox(height: 15),
              Text("Interés: ${_interes.toStringAsFixed(1)}%"),
              Slider(
                value: _interes,
                min: 0,
                max: 50,
                divisions: 50,
                label: "${_interes.toStringAsFixed(1)}%",
                onChanged: (value) {
                  setState(() {
                    _interes = value;
                  });
                },
              ),
              const SizedBox(height: 30),
              if (_bloqueado)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange[100],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'El cierre del día está activo hasta las 23:59. No se permiten préstamos ni cobros.',
                    style: TextStyle(
                      color: Colors.orange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: (_isLoading || _bloqueado)
                      ? null
                      : _registrarCliente,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                  ),
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text("Registrar Cliente y Préstamo"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============= REGISTRO DE CLIENTE ANTERIOR (DESDE LIBRO) =============
class RegistroClienteAnteriorScreen extends StatefulWidget {
  const RegistroClienteAnteriorScreen({super.key});

  @override
  _RegistroClienteAnteriorScreenState createState() =>
      _RegistroClienteAnteriorScreenState();
}

class _RegistroClienteAnteriorScreenState
    extends State<RegistroClienteAnteriorScreen> {
  final _nombresController = TextEditingController();
  final _cedulaController = TextEditingController();
  final _telefonoController = TextEditingController();
  final _montoController = TextEditingController();
  final _cuotasCountController = TextEditingController();
  String _diaCobro = 'lunes';
  String _frecuencia = 'semanal';
  double _interes = 20.0;
  DateTime _fechaPrestamo = DateTime.now();
  bool _isLoading = false;
  bool _diaDisponible = true;
  List<String> _diasBloqueados = [];
  final List<String> _todosDias = [
    'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo',
  ];

  List<_CuotaAnteriorState> _cuotas = [];

  @override
  void initState() {
    super.initState();
    _verificarDia();
  }

  List<String> get _diasDisponibles =>
      _todosDias.where((d) => !_diasBloqueados.contains(d)).toList();

  Future<void> _verificarDia() async {
    try {
      final resp = await apiGet(Uri.parse(
        '$apiBaseUrl/api/clientes/verificar-dia?usuario_id=${SessionGlobal.usuarioId}',
      ));
      if (resp.statusCode == 200 && mounted) {
        final data = jsonDecode(resp.body);
        final diasBloqueados = List<String>.from(data['dias_bloqueados'] ?? []);
        setState(() {
          _diaDisponible = data['disponible'] ?? true;
          _diasBloqueados = diasBloqueados;
          if (_diasBloqueados.contains(_diaCobro)) {
            _diaCobro = _diasDisponibles.isNotEmpty ? _diasDisponibles.first : 'lunes';
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nombresController.dispose();
    _cedulaController.dispose();
    _telefonoController.dispose();
    _montoController.dispose();
    _cuotasCountController.dispose();
    for (var c in _cuotas) {
      c.valorController.dispose();
      c.pagadoController.dispose();
      c.pagosController.dispose();
    }
    super.dispose();
  }

  void _generarCuotas() {
    final count = int.tryParse(_cuotasCountController.text) ?? 0;
    if (count <= 0) return;
    final monto = parseMonto(_montoController.text);
    final interes = monto * (_interes / 100);
    final totalDeuda = monto + interes;
    final valorBase = totalDeuda / count;

    setState(() {
      for (var c in _cuotas) {
        c.valorController.dispose();
        c.pagadoController.dispose();
        c.pagosController.dispose();
      }
      _cuotas = List.generate(count, (i) {
        return _CuotaAnteriorState(
          numero: i + 1,
          valorBase: valorBase,
        );
      });
    });
  }

  void _detectarFrecuencia() {
    final fechas = _cuotas
        .where((c) => c.pagada && c.fechaPago != null)
        .map((c) => c.fechaPago!)
        .toList()
      ..sort();
    if (fechas.length < 2) return;

    double totalDiff = 0;
    for (int i = 1; i < fechas.length; i++) {
      totalDiff += fechas[i].difference(fechas[i - 1]).inDays.abs();
    }
    final avgGap = totalDiff / (fechas.length - 1);

    String nuevaFrecuencia;
    if (avgGap <= 10) {
      nuevaFrecuencia = 'semanal';
    } else if (avgGap <= 20) {
      nuevaFrecuencia = 'quincenal';
    } else {
      nuevaFrecuencia = 'mensual';
    }

    if (_frecuencia != nuevaFrecuencia) {
      setState(() => _frecuencia = nuevaFrecuencia);
    }
  }

  Future<void> _registrar() async {
    if (_nombresController.text.isEmpty ||
        _cedulaController.text.isEmpty ||
        _telefonoController.text.isEmpty ||
        _montoController.text.isEmpty ||
        _cuotasCountController.text.isEmpty ||
        _cuotas.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Complete todos los campos")),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final cuotasData = _cuotas.map((c) => {
        'numero_cuota': c.numero,
        'valor_cuota': parseMonto(c.valorController.text),
        'pagada': c.pagada,
        'valor_pagado': c.pagada ? parseMonto(c.pagadoController.text) : 0.0,
        'numero_pagos': c.pagada ? (int.tryParse(c.pagosController.text) ?? 1) : 0,
        if (c.fechaPago != null)
          'fecha_pago': c.fechaPago!.toIso8601String().split('T')[0],
      }).toList();

      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/registrar-cliente-anterior?admin_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': _nombresController.text,
          'cedula': _cedulaController.text,
          'telefono': _telefonoController.text,
          'dia_cobro': _diaCobro,
          'monto_prestado': parseMonto(_montoController.text),
          'interes_porcentaje': _interes,
          'frecuencia': _frecuencia,
          'fecha_prestamo': _fechaPrestamo.toIso8601String(),
          'cuotas': cuotasData,
        }),
      );

      if (response.statusCode == 200 && mounted) {
        final d = jsonDecode(response.body);
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Cliente Anterior Registrado'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Cliente: ${_nombresController.text}'),
                const SizedBox(height: 8),
                Text('Total deuda: ${formatearDinero(d['total_deuda'])}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('Total pagado: ${formatearDinero(d['total_pagado'])}',
                    style: const TextStyle(color: Colors.green)),
                Text('Deuda restante: ${formatearDinero(d['deuda_restante'])}',
                    style: TextStyle(
                        color: d['deuda_restante'] > 0
                            ? Colors.red
                            : Colors.green)),
                Text('Cuotas creadas: ${d['cuotas_creadas']}'),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Aceptar')),
            ],
          ),
        );
        _nombresController.clear();
        _cedulaController.clear();
        _telefonoController.clear();
        _montoController.clear();
        _cuotasCountController.clear();
        for (var c in _cuotas) {
          c.valorController.dispose();
          c.pagadoController.dispose();
          c.pagosController.dispose();
        }
        setState(() => _cuotas = []);
      } else if (mounted) {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al registrar')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e")),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final monto = parseMonto(_montoController.text);
    final interesCalc = monto * (_interes / 100);
    final totalDeuda = monto + interesCalc;
    final cuotasCount = int.tryParse(_cuotasCountController.text) ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text("Cliente Anterior (Libro)"),
        backgroundColor: Colors.brown,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.person, color: Colors.black54, size: 20),
                  SizedBox(width: 8),
                  Text(
                    "Datos del Cliente",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nombresController,
              decoration: const InputDecoration(
                labelText: "Nombres y Apellidos",
                prefixIcon: Icon(Icons.person),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cedulaController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: "Cédula",
                prefixIcon: Icon(Icons.badge),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _telefonoController,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: "Teléfono",
                prefixIcon: Icon(Icons.phone),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _diaCobro,
              decoration: const InputDecoration(
                labelText: "Día de cobro",
                prefixIcon: Icon(Icons.calendar_today),
              ),
              items: _diasDisponibles
                  .map((dia) => DropdownMenuItem(
                        value: dia,
                        child: Text(dia[0].toUpperCase() + dia.substring(1)),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _diaCobro = v ?? (_diasDisponibles.isNotEmpty ? _diasDisponibles.first : 'lunes')),
            ),
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: const Row(
                children: [
Icon(Icons.attach_money, color: Colors.black54, size: 20),
                    SizedBox(width: 8),
                    Text(
                      "Datos del Préstamo",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.black,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _montoController,
              keyboardType: TextInputType.number,
              onChanged: (_) {
                _onMontoChanged(_montoController);
                setState(() {});
              },
              decoration: const InputDecoration(
                labelText: "Monto prestado",
                prefixIcon: Icon(Icons.attach_money),
              ),
            ),
            const SizedBox(height: 12),
            Text("Interés: ${_interes.toStringAsFixed(1)}%"),
            Slider(
              value: _interes,
              min: 0,
              max: 50,
              divisions: 50,
              label: "${_interes.toStringAsFixed(1)}%",
              onChanged: (v) => setState(() => _interes = v),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _frecuencia,
              decoration: InputDecoration(
                labelText: "Frecuencia",
                prefixIcon: const Icon(Icons.schedule),
                helperText: _cuotas.any((c) => c.pagada && c.fechaPago != null)
                    ? 'Detectada automáticamente de las fechas'
                    : null,
                helperStyle: const TextStyle(fontSize: 11, color: Colors.green),
              ),
              items: ['semanal', 'quincenal', 'mensual']
                  .map((f) => DropdownMenuItem(
                        value: f,
                        child: Text(f[0].toUpperCase() + f.substring(1)),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _frecuencia = v ?? 'semanal'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_month, size: 18),
              label: Text(
                'Fecha del préstamo: ${_fechaPrestamo.day.toString().padLeft(2, '0')}/${_fechaPrestamo.month.toString().padLeft(2, '0')}/${_fechaPrestamo.year}',
                style: const TextStyle(fontSize: 13),
              ),
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _fechaPrestamo,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                );
                if (picked != null) {
                  setState(() => _fechaPrestamo = picked);
                }
              },
            ),
            if (monto > 0) ...[
              const SizedBox(height: 8),
              Text(
                "Total deuda (con interés): ${formatearDinero(totalDeuda)}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.purple.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.purple.shade200),
              ),
              child: const Row(
                children: [
                  Icon(Icons.calendar_view_week, color: Colors.black54, size: 20),
                  SizedBox(width: 8),
                  Text(
                    "Configurar Cuotas",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cuotasCountController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: "Número de cuotas",
                      prefixIcon: Icon(Icons.numbers),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ElevatedButton(
                  onPressed: _generarCuotas,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.brown,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 16),
                  ),
                  child: const Text("Generar"),
                ),
              ],
            ),
            if (_cuotas.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                "Total deuda: ${formatearDinero(totalDeuda)} | "
                "Valor base por cuota: ${formatearDinero(cuotasCount > 0 ? totalDeuda / cuotasCount : 0)}",
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              ..._cuotas.asMap().entries.map((entry) {
                final i = entry.key;
                final c = entry.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              "Cuota #${c.numero}",
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                            const Spacer(),
                            Checkbox(
                              value: c.pagada,
                              onChanged: (v) {
                                setState(() => c.pagada = v ?? false);
                                if (!c.pagada) {
                                  c.pagadoController.clear();
                                  c.pagosController.text = '1';
                                }
                              },
                            ),
                            Text(
                              c.pagada ? "Pagada" : "Pendiente",
                              style: TextStyle(
                                color: c.pagada ? Colors.green : Colors.red,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: c.valorController,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => _onMontoChanged(c.valorController),
                          decoration: const InputDecoration(
                            labelText: "Valor de la cuota",
                            isDense: true,
                          ),
                        ),
                        if (c.pagada) ...[
                          const SizedBox(height: 8),
                          TextField(
                            controller: c.pagadoController,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => _onMontoChanged(c.pagadoController),
                            decoration: const InputDecoration(
                              labelText: "¿Cuánto pagó?",
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: c.pagosController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: "¿Cuántos pagos hizo?",
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            icon: Icon(Icons.calendar_today, size: 18),
                            label: Text(
                              c.fechaPago != null
                                  ? 'Pagado: ${c.fechaPago!.day}/${c.fechaPago!.month}/${c.fechaPago!.year}'
                                  : 'Seleccionar fecha de pago',
                              style: const TextStyle(fontSize: 13),
                            ),
                            onPressed: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: c.fechaPago ?? DateTime.now(),
                                firstDate: DateTime(2000),
                                lastDate: DateTime.now(),
                              );
                              if (picked != null) {
                                setState(() {
                                  c.fechaPago = picked;
                                });
                                _detectarFrecuencia();
                              }
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ],
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _registrar,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.brown,
                ),
                child: _isLoading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text("Registrar Cliente Anterior",
                        style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }
}

class _CuotaAnteriorState {
  final int numero;
  final TextEditingController valorController;
  final TextEditingController pagadoController;
  final TextEditingController pagosController;
  bool pagada;
  DateTime? fechaPago;

  _CuotaAnteriorState({
    required this.numero,
    required double valorBase,
  })  : valorController = TextEditingController(
          text: valorBase > 0 ? valorBase.toStringAsFixed(0) : ''),
        pagadoController = TextEditingController(),
        pagosController = TextEditingController(text: '1'),
        pagada = false;
}

// ============= NUEVO PRÉSTAMO =============
class NuevoPrestamoScreen extends StatefulWidget {
  const NuevoPrestamoScreen({super.key});

  @override
  _NuevoPrestamoScreenState createState() => _NuevoPrestamoScreenState();
}

class _NuevoPrestamoScreenState extends State<NuevoPrestamoScreen> {
  final _busquedaController = TextEditingController();
  final _montoController = TextEditingController();
  final _cuotasController = TextEditingController();
  final _interesController = TextEditingController(text: '20.0');
  List<dynamic> _sugerencias = [];
  String _frecuencia = "semanal";
  double _interes = 20.0;
  int? _clienteId;
  String? _nombreCliente;
  bool _isLoading = false;
  bool _buscando = false;
  bool _bloqueado = false;
  bool _diaDisponible = true;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _verificarBloqueo();
    _busquedaController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _busquedaController.removeListener(_onSearchChanged);
    _busquedaController.dispose();
    _montoController.dispose();
    _cuotasController.dispose();
    _interesController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _buscarSugerencias();
    });
  }

  Future<void> _buscarSugerencias() async {
    final texto = _busquedaController.text.trim();
    if (texto.isEmpty) {
      if (mounted) setState(() => _sugerencias = []);
      return;
    }

    setState(() => _buscando = true);
    try {
      final uid = SessionGlobal.usuarioId;
      final esNumero = RegExp(r'^\d+$').hasMatch(texto);
      final url = esNumero
          ? '$apiBaseUrl/api/clientes/buscar?cedula=$texto&usuario_id=$uid'
          : '$apiBaseUrl/api/clientes/buscar?nombre=$texto&usuario_id=$uid';

      final response = await apiGet(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        setState(() => _sugerencias = jsonDecode(response.body) as List);
      } else if (mounted) {
        setState(() => _sugerencias = []);
      }
    } catch (e) {
      if (mounted) setState(() => _sugerencias = []);
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  void _seleccionarCliente(Map<String, dynamic> cliente) {
    setState(() {
      _clienteId = cliente['id'];
      _nombreCliente = cliente['nombres'];
      _busquedaController.text = cliente['nombres'] ?? '';
      _sugerencias = [];
    });
  }

  Future<void> _verificarBloqueo() async {
    final bloqueado = await CierreDiaService.isBlockedNow();
    bool disponible = true;
    try {
      final resp = await apiGet(Uri.parse(
        '$apiBaseUrl/api/clientes/verificar-dia?usuario_id=${SessionGlobal.usuarioId}',
      ));
      if (resp.statusCode == 200) {
        disponible = jsonDecode(resp.body)['disponible'] ?? true;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _bloqueado = bloqueado;
        _diaDisponible = disponible;
      });
    }
  }

  Future<void> _crearPrestamo() async {
    if (await verificarBloqueo(context)) return;

    if (_clienteId == null ||
        _montoController.text.isEmpty ||
        _cuotasController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Complete todos los campos")),
      );
      return;
    }

    final cobrarCartulina = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cobrar cartulina?'),
        content: const Text('¿Desea cobrar el valor de la cartulina en este préstamo?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí')),
        ],
      ),
    );
    if (cobrarCartulina == null) return;

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/prestamos/crear?usuario_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'cliente_id': _clienteId,
          'monto_prestado': parseMonto(_montoController.text),
          'interes_porcentaje': _interes,
          'numero_cuotas': int.parse(_cuotasController.text),
          'frecuencia': _frecuencia,
          'cobrar_cartulina': cobrarCartulina,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final montoPrestado = data['monto_prestado'] ?? 0;
        final deudaAnterior = data['deuda_anterior'] ?? 0;
        final cartulina = data['valor_cartulina'] ?? 0;
        final valorEntregado = data['valor_entregado'] ?? 0;
        final totalEntregado = data['total_entregado'] ?? 0;
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Préstamo Registrado'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Cliente: $_nombreCliente'),
                  const SizedBox(height: 8),
                  Text('Valor prestado: ${formatearDinero(montoPrestado)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (deudaAnterior > 0 && totalEntregado < valorEntregado) ...[
                    Text('Deuda anterior cancelada: -${formatearDinero(deudaAnterior)}', style: const TextStyle(color: Colors.red)),
                  ] else if (deudaAnterior > 0) ...[
                    Text('Deuda anterior: ${formatearDinero(deudaAnterior)} (se suma)', style: const TextStyle(color: Colors.orange)),
                  ],
                  Text('Cartulina: -${formatearDinero(cartulina)}', style: TextStyle(color: Colors.grey.shade600)),
                  const Divider(),
                  Text('Total a pagar: ${formatearDinero(data['total_deuda'])}'),
                  Text('Cuotas: ${data['numero_cuotas']} de ${formatearDinero(data['valor_cuota'])}'),
                  const SizedBox(height: 8),
                  Text('Valor recibido: ${formatearDinero(totalEntregado)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Aceptar')),
              ],
            ),
          );
        }
        _busquedaController.clear();
        _montoController.clear();
        _cuotasController.clear();
        setState(() {
          _clienteId = null;
          _nombreCliente = null;
        });
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error['detail'] ?? 'Error')));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Nuevo Préstamo")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            children: [
              TextField(
                controller: _busquedaController,
                decoration: InputDecoration(
                  labelText: "Buscar cliente (nombre o cédula)",
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _buscando
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
              ),
              if (_sugerencias.isNotEmpty)
                Container(
                  constraints: const BoxConstraints(maxHeight: 200),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(4),
                    color: Colors.white,
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _sugerencias.length,
                    itemBuilder: (context, i) {
                      final c = _sugerencias[i];
                      return ListTile(
                        dense: true,
                        title: Text(c['nombres'] ?? ''),
                        subtitle: Text('Cédula: ${c['cedula']} | Tel: ${c['telefono']}'),
                        onTap: () => _seleccionarCliente(c),
                      );
                    },
                  ),
                ),
              if (_nombreCliente != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  color: Colors.green[100],
                  child: Text(
                    "Cliente: $_nombreCliente",
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
              const SizedBox(height: 15),
              TextField(
                controller: _montoController,
                keyboardType: TextInputType.number,
                onChanged: (_) => _onMontoChanged(_montoController),
                decoration: const InputDecoration(
                  labelText: "Monto a Prestar",
                  prefixIcon: Icon(Icons.attach_money),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _interesController,
                keyboardType: TextInputType.number,
                onChanged: (value) => _interes = double.tryParse(value) ?? 20.0,
                decoration: const InputDecoration(
                  labelText: "Interés (%)",
                  prefixIcon: Icon(Icons.percent),
                ),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: _cuotasController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: "Número de Cuotas",
                  prefixIcon: Icon(Icons.numbers),
                ),
              ),
              const SizedBox(height: 15),
              DropdownButtonFormField<String>(
                value: _frecuencia,
                decoration: const InputDecoration(
                  labelText: "Frecuencia de Pago",
                ),
                items: const [
                  DropdownMenuItem(value: "semanal", child: Text("Semanal")),
                  DropdownMenuItem(
                    value: "quincenal",
                    child: Text("Quincenal"),
                  ),
                  DropdownMenuItem(value: "mensual", child: Text("Mensual")),
                ],
                onChanged: (value) {
                  setState(() => _frecuencia = value ?? "semanal");
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.calendar_today, size: 18, color: Colors.grey),
                  const SizedBox(width: 8),
                  Text(
                    'Fecha del préstamo: ${DateTime.now().day.toString().padLeft(2, '0')}/${DateTime.now().month.toString().padLeft(2, '0')}/${DateTime.now().year}',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                ],
              ),
              if (_bloqueado)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange[100],
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'El cierre del día está activo hasta las 23:59. No se permiten préstamos ni cobros.',
                    style: TextStyle(
                      color: Colors.orange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: (_clienteId == null || _isLoading || _bloqueado)
                      ? null
                      : _crearPrestamo,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                  ),
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text("Crear Préstamo"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============= REGISTRO DE COBROS =============
class RegistroCobrosScreen extends StatefulWidget {
  final int? clienteId;
  final String? clienteNombre;
  final bool embedded;
  const RegistroCobrosScreen({
    super.key,
    this.clienteId,
    this.clienteNombre,
    this.embedded = false,
  });

  @override
  _RegistroCobrosScreenState createState() => _RegistroCobrosScreenState();
}

class _RegistroCobrosScreenState extends State<RegistroCobrosScreen> {
  final _busquedaController = TextEditingController();
  final _pagoController = TextEditingController();
  Map<String, dynamic>? _clienteInfo;
  List<dynamic> _cuotasPendientes = [];
  List<dynamic> _sugerencias = [];
  int? _clienteId;
  String? _nombreCliente;
  bool _isLoading = false;
  bool _buscando = false;
  bool _bloqueado = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _verificarBloqueo();
    _busquedaController.addListener(_onSearchChanged);
    if (widget.clienteId != null) {
      _cargarClientePorId(widget.clienteId!);
    }
  }

  Future<void> _cargarClientePorId(int clienteId) async {
    final nombre = widget.clienteNombre ?? 'Cliente';
    if (mounted) {
      setState(() {
        _isLoading = true;
        _clienteId = clienteId;
        _nombreCliente = nombre;
      });
    }
    await _seleccionarCliente({'id': clienteId, 'nombres': nombre});
  }

  @override
  void dispose() {
    _busquedaController.removeListener(_onSearchChanged);
    _busquedaController.dispose();
    _pagoController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _verificarBloqueo() async {
    final bloqueado = await CierreDiaService.isBlockedNow();
    if (mounted) {
      setState(() => _bloqueado = bloqueado);
    }
  }

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _buscarSugerencias();
    });
  }

  Future<void> _buscarSugerencias() async {
    final texto = _busquedaController.text.trim();
    if (texto.isEmpty) {
      if (mounted) setState(() => _sugerencias = []);
      return;
    }

    setState(() => _buscando = true);
    try {
      final uid = SessionGlobal.usuarioId;
      final esNumero = RegExp(r'^\d+$').hasMatch(texto);
      final url = esNumero
          ? '$apiBaseUrl/api/clientes/buscar?cedula=$texto&usuario_id=$uid'
          : '$apiBaseUrl/api/clientes/buscar?nombre=$texto&usuario_id=$uid';

      final response = await apiGet(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        setState(() => _sugerencias = jsonDecode(response.body) as List);
      } else if (mounted) {
        setState(() => _sugerencias = []);
      }
    } catch (e) {
      if (mounted) setState(() => _sugerencias = []);
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  Future<void> _seleccionarCliente(Map<String, dynamic> cliente) async {
    setState(() {
      _clienteId = cliente['id'];
      _nombreCliente = cliente['nombres'];
      _busquedaController.text = cliente['nombres'] ?? '';
      _sugerencias = [];
      _isLoading = true;
    });

    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/reportes/cliente/${cliente['id']}',
        ),
      );

      if (response.statusCode == 200 && mounted) {
        final reportData = jsonDecode(response.body);
        final historial = reportData['historial_prestamos'] as List;

        List<dynamic> cuotas = [];
        for (var prestamo in historial) {
          for (var cuota in prestamo['cuotas']) {
            if (!(cuota['pagada'] ?? false)) {
              cuotas.add({...cuota, 'prestamo_id': prestamo['prestamo_id']});
            }
          }
        }

        cuotas.sort(
          (a, b) => DateTime.parse(
            a['vencimiento'].toString(),
          ).compareTo(DateTime.parse(b['vencimiento'].toString())),
        );

        if (mounted) {
          setState(() {
            _clienteInfo = reportData;
            _cuotasPendientes = cuotas;
            _isLoading = false;
          });
        }
      } else if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("Error: $e")),
        );
      }
    }
  }

  List<Map<String, dynamic>> _obtenerUltimasCuotasAtrasadas() {
    if (_clienteInfo == null) return [];
    final historial = _clienteInfo!['historial_prestamos'] as List? ?? [];
    List<Map<String, dynamic>> resultado = [];

    for (var prestamo in historial) {
      if (prestamo['pagado'] == true) continue;
      final cuotas = prestamo['cuotas'] as List? ?? [];
      // Última cuota no pagada (mayor número)
      Map<String, dynamic>? ultima;
      for (var c in cuotas) {
        if (c['pagada'] == true) continue;
        if (ultima == null || (c['numero'] ?? 0) > (ultima['numero'] ?? 0)) {
          ultima = c;
        }
      }
      if (ultima != null && ultima['atrasada'] == true) {
        resultado.add({
          'cuota': ultima,
          'monto_prestado': prestamo['monto_prestado'],
          'prestamo_id': prestamo['prestamo_id'],
        });
      }
    }
    return resultado;
  }

  Future<void> _aplazarCuota(int cuotaId, String accion, double? porcentaje) async {
    if (await verificarBloqueo(context)) return;
    try {
      String url = '$apiBaseUrl/api/cobros/gestionar-cuota?cuota_id=$cuotaId&accion=$accion&usuario_id=${SessionGlobal.usuarioId}';
      if (porcentaje != null) {
        url += '&nuevo_porcentaje=$porcentaje';
      }
      final response = await apiPost(Uri.parse(url));
      if (response.statusCode == 200 && mounted) {
        final data = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(data['mensaje'] ?? 'Cuota gestionada'), backgroundColor: Colors.green),
        );
        // Recargar info del cliente
        if (_clienteId != null) {
          final r = await apiGet(Uri.parse(
            '$apiBaseUrl/api/reportes/cliente/$_clienteId',
          ));
          if (r.statusCode == 200 && mounted) {
            final reportData = jsonDecode(r.body);
            final historial = reportData['historial_prestamos'] as List;
            List<dynamic> cuotas = [];
            for (var prestamo in historial) {
              for (var cuota in prestamo['cuotas']) {
                if (!(cuota['pagada'] ?? false)) {
                  cuotas.add({...cuota, 'prestamo_id': prestamo['prestamo_id']});
                }
              }
            }
            cuotas.sort((a, b) => DateTime.parse(a['vencimiento'].toString()).compareTo(DateTime.parse(b['vencimiento'].toString())));
            if (mounted) setState(() { _clienteInfo = reportData; _cuotasPendientes = cuotas; });
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error al procesar')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _mostrarDialogoAplazarConInteres(int cuotaId) async {
    final porcentajeController = TextEditingController(text: '20');
    final aplicar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aplazar con interés'),
        content: TextField(
          controller: porcentajeController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Porcentaje de interés'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aplicar')),
        ],
      ),
    );
    if (aplicar == true) {
      final pct = double.tryParse(porcentajeController.text.trim());
      if (pct == null || pct <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ingrese un porcentaje válido')));
        return;
      }
      await _aplazarCuota(cuotaId, 'aplazar_con_interes', pct);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final contenido = SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _busquedaController,
            decoration: InputDecoration(
              labelText: 'Buscar cliente (nombre o cédula)',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _buscando
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : null,
            ),
          ),
          if (_sugerencias.isNotEmpty)
            Card(
              margin: const EdgeInsets.only(top: 8),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _sugerencias.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final c = _sugerencias[i];
                    return ListTile(
                      leading: InitialsAvatar(name: c['nombres'] ?? ''),
                      title: Text(c['nombres'] ?? ''),
                      subtitle: Text(
                        'Cédula: ${c['cedula']} · Tel: ${c['telefono'] ?? '-'}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _seleccionarCliente(c),
                    );
                  },
                ),
              ),
            ),
          if (_nombreCliente == null && _sugerencias.isEmpty)
            const EmptyState(
              icon: Icons.point_of_sale,
              title: 'Selecciona un cliente',
              message: 'Busca por nombre o cédula para registrar su cobro.',
            ),
          if (_nombreCliente != null && _clienteInfo != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    InitialsAvatar(name: _nombreCliente!, radius: 26),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _nombreCliente!,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Cuotas pendientes: ${_cuotasPendientes.length}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Deuda total',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          formatearDinero(
                            _clienteInfo!['resumen']['deuda_total'],
                          ),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Colors.red.shade700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_cuotasPendientes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Próxima cuota a vencer',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Card(
                color: Colors.green.withValues(alpha: 0.06),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Cuota #${_cuotasPendientes[0]['numero']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          Text(
                            'Vence: ${_cuotasPendientes[0]['vencimiento']}',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _montoColumna(
                            'Valor cuota',
                            formatearDinero(_cuotasPendientes[0]['valor']),
                            scheme.onSurface,
                          ),
                          if ((_cuotasPendientes[0]['valor_pagado'] ?? 0) >
                              0)
                            _montoColumna(
                              'Pagado',
                              formatearDinero(
                                _cuotasPendientes[0]['valor_pagado'],
                              ),
                              Colors.green.shade700,
                            ),
                          _montoColumna(
                            'Pendiente',
                            formatearDinero(
                              _cuotasPendientes[0]['pendiente'],
                            ),
                            (_cuotasPendientes[0]['pendiente'] ?? 0) >
                                    (_cuotasPendientes[0]['valor'] ?? 0)
                                ? Colors.red.shade700
                                : Colors.orange.shade800,
                          ),
                        ],
                      ),
                      if (_cuotasPendientes.length > 1) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () =>
                                _pasarCuota(_cuotasPendientes[0]['id']),
                            icon: const Icon(Icons.skip_next, size: 18),
                            label: const Text('Pasar a la siguiente cuota'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ],
          if (_clienteInfo != null)
            ..._obtenerUltimasCuotasAtrasadas().map(
              (item) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Card(
                  color: Colors.red.shade50,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: Colors.red.shade700,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Última cuota vencida · Préstamo ${formatearDinero(item['monto_prestado'])}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Colors.red.shade700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Cuota #${item['cuota']['numero']} - ${formatearDinero(item['cuota']['valor'])}',
                        ),
                        Text('Vence: ${item['cuota']['vencimiento']}'),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _aplazarCuota(
                                  item['cuota']['id'],
                                  'aplazar',
                                  null,
                                ),
                                icon: const Icon(Icons.date_range, size: 16),
                                label: const Text(
                                  'Aplazar',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () => _mostrarDialogoAplazarConInteres(
                                  item['cuota']['id'],
                                ),
                                icon: const Icon(Icons.percent, size: 16),
                                label: const Text(
                                  'Aplazar + interés',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 8),
          const Text(
            'Registrar pago',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pagoController,
            keyboardType: TextInputType.number,
            onChanged: (_) => _onMontoChanged(_pagoController),
            decoration: const InputDecoration(
              labelText: 'Valor a cobrar',
              prefixIcon: Icon(Icons.payments_outlined),
            ),
          ),
          const SizedBox(height: 16),
          if (_bloqueado)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lock_clock,
                    color: Colors.orange.shade800,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'El cierre del día está activo hasta las 23:59. No se permiten préstamos ni cobros.',
                      style: TextStyle(
                        color: Colors.orange,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              onPressed: _isLoading || _clienteInfo == null || _bloqueado
                  ? null
                  : _registrarPago,
              icon: _isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.check_circle_outline),
              label: Text(_isLoading ? 'Procesando...' : 'Registrar pago'),
            ),
          ),
        ],
      ),
    );

    if (widget.embedded) {
      return SafeArea(child: contenido);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Registrar Cobro')),
      body: contenido,
    );
  }

  Widget _montoColumna(String titulo, String valor, Color color) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titulo,
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            valor,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }


  Future<void> _registrarPago() async {
    if (await verificarBloqueo(context)) return;

    if (_pagoController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Ingrese el valor a cobrar")),
      );
      return;
    }

    if (_cuotasPendientes.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("No hay cuotas pendientes")));
      return;
    }

    setState(() => _isLoading = true);

    try {
      final montoPagado = parseMonto(_pagoController.text);
      final cuotaId = int.parse(_cuotasPendientes[0]['id'].toString());

      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/cobros/registrar-pago?usuario_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'cuota_id': cuotaId, 'cantidad_pagada': montoPagado}),
      );

      if (response.statusCode == 200) {
        final result = jsonDecode(response.body);
        final montoCuota = _cuotasPendientes[0]['valor'];
        final cuotaPagada = result['cuota_pagada'] ?? false;

        // Recargar datos del cliente para obtener la deuda total real
        _pagoController.clear();
        Map<String, dynamic>? reportData;
        if (_clienteId != null) {
          final r = await apiGet(Uri.parse(
            '$apiBaseUrl/api/reportes/cliente/$_clienteId',
          ));
          if (r.statusCode == 200) {
            reportData = jsonDecode(r.body) as Map<String, dynamic>;
            final historial = reportData['historial_prestamos'] as List;
            List<dynamic> cuotas = [];
            for (var prestamo in historial) {
              for (var cuota in prestamo['cuotas']) {
                if (!(cuota['pagada'] ?? false)) {
                  cuotas.add({...cuota, 'prestamo_id': prestamo['prestamo_id']});
                }
              }
            }
            cuotas.sort((a, b) => DateTime.parse(a['vencimiento'].toString())
                .compareTo(DateTime.parse(b['vencimiento'].toString())));
            if (mounted) {
              setState(() {
                _clienteInfo = reportData;
                _cuotasPendientes = cuotas;
              });
            }
          }
        }

        final deudaTotal = reportData?['resumen']?['deuda_total'] ?? result['deuda_restante'] ?? 0;

        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Pago Registrado'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Cliente: $_nombreCliente'),
                  const SizedBox(height: 8),
                  Text('Monto pagado: ${formatearDinero(montoPagado)}'),
                  Text('Valor cuota: ${formatearDinero(montoCuota)}'),
                  const SizedBox(height: 8),
                  Text(
                    cuotaPagada
                        ? 'Cuota #${_cuotasPendientes.isNotEmpty ? _cuotasPendientes[0]['numero'] : ''} pagada completamente'
                        : 'Pago parcial registrado',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: cuotaPagada ? Colors.green : Colors.orange,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Deuda restante total: ${formatearDinero(deudaTotal)}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: Colors.red,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Aceptar'),
                ),
              ],
            ),
          );
        }
      } else {
        final error = jsonDecode(response.body);
        var mensajeError = 'Error al registrar pago';
        if (error['detail'] != null) {
          if (error['detail'] is List) {
            // FastAPI 422: lista de errores
            mensajeError = error['detail'].map((e) => e['msg']).join(' | ');
          } else if (error['detail'] is String) {
            mensajeError = error['detail'];
          }
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(mensajeError)));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _pasarCuota(int cuotaId) async {
    setState(() => _isLoading = true);
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/cobros/gestionar-cuota?cuota_id=$cuotaId&accion=pasar&usuario_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200) {
        final result = jsonDecode(response.body);
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Cuota Pasada'),
              content: Text(result['mensaje'] ?? 'Cuota pasada a la siguiente'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Aceptar'),
                ),
              ],
            ),
          );
          _pagoController.clear();
          _cargarClientePorId(_clienteId!);
        }
      } else {
        final error = jsonDecode(response.body);
        var msg = 'Error al pasar cuota';
        if (error['detail'] is String) msg = error['detail'];
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}

// ============= BÚSQUEDA DE CLIENTES =============
class BuscarClienteScreen extends StatefulWidget {
  const BuscarClienteScreen({super.key});

  @override
  _BuscarClienteScreenState createState() => _BuscarClienteScreenState();
}

class _BuscarClienteScreenState extends State<BuscarClienteScreen> {
  final _busquedaController = TextEditingController();
  List<dynamic> _clientes = [];

  Future<void> _buscar() async {
    if (_busquedaController.text.isEmpty) return;

    final busqueda = _busquedaController.text.trim();
    final uid = SessionGlobal.usuarioId;
    String url;
    if (RegExp(r'^\d+$').hasMatch(busqueda)) {
      url =
          '$apiBaseUrl/api/clientes/buscar?cedula=$busqueda&usuario_id=$uid';
    } else {
      url =
          '$apiBaseUrl/api/clientes/buscar?nombre=$busqueda&usuario_id=$uid';
    }

    try {
      final response = await apiGet(Uri.parse(url));
      if (response.statusCode == 200) {
        setState(() => _clientes = jsonDecode(response.body));
      } else {
        setState(() => _clientes = []);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("No se encontraron clientes")));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Buscar Cliente")),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            TextField(
              controller: _busquedaController,
              decoration: InputDecoration(
                labelText: "Buscar por cédula o nombre",
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: _buscar,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Expanded(
              child: _clientes.isEmpty
                  ? const EmptyState(
                      icon: Icons.search_off,
                      title: 'Sin resultados',
                      message:
                          'Ingresa una cédula o nombre y presiona buscar.',
                    )
                  : ListView.builder(
                      itemCount: _clientes.length,
                      itemBuilder: (context, index) {
                        final cliente = _clientes[index];
                        return Card(
                          child: ListTile(
                            leading: InitialsAvatar(
                              name: cliente['nombres'] ?? '',
                            ),
                            title: Text(cliente['nombres'] ?? ''),
                            subtitle: Text("Cédula: ${cliente['cedula']}"),
                            trailing: const Icon(
                              Icons.arrow_forward_ios,
                              size: 16,
                            ),
                            onTap: () async {
                              _mostrarDetallesCliente(
                                cliente['id'],
                                cliente['nombres'],
                              );
                            },
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _mostrarDetallesCliente(
    int clienteId,
    String clienteNombre,
  ) async {
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/reportes/cliente/$clienteId',
        ),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final resumen = data['resumen'];
        final historial = data['historial_prestamos'] as List;

        if (!mounted) return;

        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(clienteNombre),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Deuda Total: ${formatearDinero(resumen['deuda_total'])}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.red,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Cuotas Pendientes: ${_contarCuotasPendientes(historial)}',
                    style: const TextStyle(fontSize: 14),
                  ),
                  Text(
                    'Préstamos Activos: ${_contarPrestamosActivos(historial)}',
                    style: const TextStyle(fontSize: 14),
                  ),
                  if (resumen['prestamos_atrasados'] > 0)
                    Text(
                      'Préstamos Atrasados: ${resumen['prestamos_atrasados']}',
                      style: const TextStyle(fontSize: 14, color: Colors.red),
                    ),
                  const SizedBox(height: 15),
                  const Text(
                    'Detalles por Préstamo:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  ...historial.map((prestamo) {
                    final cuotas = prestamo['cuotas'] as List;
                    final cPendientes = cuotas
                        .where((c) => !(c['pagada'] ?? false))
                        .length;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Préstamo ${formatearDinero(prestamo['monto_prestado'])}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'Deuda: ${formatearDinero(prestamo['deuda_restante'])} | Cuotas: $cPendientes pendientes',
                            style: const TextStyle(fontSize: 12),
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: () => _mostrarCuotasDialog(prestamo),
                            child: const Text('Ver cuotas'),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cerrar'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Error: $e")));
    }
  }

  Future<void> _mostrarCuotasDialog(Map prestamo) async {
    final cuotas = prestamo['cuotas'] as List;

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cuotas del préstamo ${formatearDinero(prestamo['monto_prestado'])}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: cuotas.map<Widget>((cuota) {
              final pagada = cuota['pagada'] ?? false;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cuota #${cuota['numero']} - Valor: ${formatearDinero(cuota['valor'])}',
                      ),
                      Text('Vence: ${cuota['vencimiento']}'),
                      Text('Pagada: ${pagada ? 'Sí' : 'No'}'),
                      if (SessionGlobal.rol == 'administrador')
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () async {
                              // Pedir monto de interés
                              final montoController = TextEditingController();
                              final result = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: const Text('Agregar interés de mora'),
                                  content: TextField(
                                    controller: montoController,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Monto interés',
                                    ),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, false),
                                      child: const Text('Cancelar'),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: const Text('Aplicar'),
                                    ),
                                  ],
                                ),
                              );

                              if (result == true) {
                                final text = montoController.text.trim();
                                if (text.isEmpty) return;
                                final monto = double.tryParse(text);
                                if (monto == null) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Monto inválido'),
                                    ),
                                  );
                                  return;
                                }

                                await _aplicarInteres(cuota['id'], monto);
                                Navigator.pop(
                                  context,
                                ); // cerrar listado de cuotas
                              }
                            },
                            child: const Text('Agregar interés'),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _aplicarInteres(int cuotaId, double monto) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/agregar-interes-mora?admin_id=${SessionGlobal.usuarioId}&cuota_id=$cuotaId&monto_interes=$monto',
        ),
      );

      if (response.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Interés aplicado correctamente'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        String msg = 'Error al aplicar interés';
        try {
          final body = jsonDecode(response.body);
          if (body['detail'] != null) msg = body['detail'].toString();
        } catch (_) {}
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  int _contarCuotasPendientes(List historial) {
    int total = 0;
    for (var prestamo in historial) {
      final cuotas = prestamo['cuotas'] as List;
      total += cuotas.where((c) => !(c['pagada'] ?? false)).length;
    }
    return total;
  }

  int _contarPrestamosActivos(List historial) {
    return historial.where((p) => !(p['pagado'] ?? false)).length;
  }
}

// ============= RESUMEN DEL DÍA =============
class ResumenDiaScreen extends StatefulWidget {
  final bool embedded;
  const ResumenDiaScreen({super.key, this.embedded = false});

  @override
  _ResumenDiaScreenState createState() => _ResumenDiaScreenState();
}

class _ResumenDiaScreenState extends State<ResumenDiaScreen> {
  Map<String, dynamic>? _resumen;
  bool _isLoading = true;
  bool _bloqueado = false;
  final _conceptoController = TextEditingController();
  final _valorController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cargarResumen();
    _verificarBloqueo();
  }

  @override
  void dispose() {
    _conceptoController.dispose();
    _valorController.dispose();
    super.dispose();
  }

  Future<void> _verificarBloqueo() async {
    final bloqueado = await CierreDiaService.isBlockedNow();
    if (mounted) {
      setState(() => _bloqueado = bloqueado);
    }
  }

  Future<void> _cargarResumen() async {
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/ingresos-gastos/resumen-dia?usuario_id=${SessionGlobal.usuarioId}',
        ),
      );

      if (response.statusCode == 200 && mounted) {
        setState(() => _resumen = jsonDecode(response.body));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("Error: $e")));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _mostrarDialogoGasto() async {
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Agregar gasto del día'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _conceptoController,
              decoration: const InputDecoration(labelText: 'Concepto'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _valorController,
              keyboardType: TextInputType.number,
              onChanged: (_) => _onMontoChanged(_valorController),
              decoration: const InputDecoration(labelText: 'Valor'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () async {
              final concepto = _conceptoController.text.trim();
              final valor = _valorController.text.trim();

              if (concepto.isEmpty || valor.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Complete concepto y valor')),
                );
                return;
              }

              Navigator.pop(context);
              await _registrarGasto(concepto, valor);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  Future<void> _registrarGasto(String concepto, String valor) async {
    if (await verificarBloqueo(
      context,
      mensaje:
          'No puedes agregar gastos mientras el cierre del día está activo.',
    )) {
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/gastos/registrar?usuario_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'concepto': concepto, 'valor': parseMonto(valor)}),
      );

      if (response.statusCode == 200) {
        _conceptoController.clear();
        _valorController.clear();
        await _cargarResumen();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gasto registrado correctamente')),
        );
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error['detail'] ?? 'Error al registrar gasto'),
          ),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _hacerCierre() async {
    if (await verificarBloqueo(
      context,
      mensaje: 'El cierre del día ya está activo para este turno.',
    )) {
      return;
    }

    // Validar que es admin
    if (SessionGlobal.rol != 'administrador') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Solo administradores pueden hacer cierre del día'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final usuarioId = SessionGlobal.usuarioId;
      if (usuarioId == null) {
        throw Exception('Usuario no autenticado');
      }

      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/cierre-dia/crear?usuario_id=$usuarioId',
        ),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        await CierreDiaService.saveClosedAt(DateTime.now());
        await _verificarBloqueo();
        final data = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cierre completado\nSaldo Neto: ${formatearDinero(data['saldo_neto'])}',
            ),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al hacer cierre')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _desactivarCierre() async {
    setState(() => _isLoading = true);
    try {
      final usuarioId = SessionGlobal.usuarioId;
      if (usuarioId == null) {
        throw Exception('Usuario no autenticado');
      }

      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/cierre-dia/desactivar?usuario_id=$usuarioId',
        ),
      );

      if (response.statusCode == 200) {
        await CierreDiaService.clearClosedAt();
        await _verificarBloqueo();
        await _cargarResumen();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cierre desactivado. Los trabajadores pueden operar nuevamente.'),
            backgroundColor: Colors.orange,
          ),
        );
      } else {
        final error = jsonDecode(response.body);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error['detail'] ?? 'Error al desactivar cierre')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error: $e')));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : _resumen == null
            ? const EmptyState(
                icon: Icons.insights,
                title: 'Sin datos',
                message: 'No hay información para el resumen de hoy.',
              )
            : Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Fecha: ${_resumen!['fecha']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 15),
                            Text(
                              'Cuotas: ${formatearDinero(_resumen!['ingreso_cuotas'])}',
                              style: const TextStyle(fontSize: 16),
                            ),
                            Text(
                              'Cartulinas: ${formatearDinero(_resumen!['ingreso_cartulinas'])}',
                              style: const TextStyle(fontSize: 16),
                            ),
                            Text(
                              'Préstamos del día: ${formatearDinero(_resumen!['prestamos_hoy'])}',
                              style: const TextStyle(fontSize: 16, color: Colors.purple),
                            ),
                            const Divider(),
                            Text(
                              'Total Ingresos: ${formatearDinero(_resumen!['total_ingresos'])}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.green,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (SessionGlobal.rol == 'administrador') ...[
                      if (!_bloqueado) ...[
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isLoading ? null : _mostrarDialogoGasto,
                                icon: const Icon(Icons.receipt_long),
                                label: const Text('Agregar gasto'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isLoading ? null : _hacerCierre,
                                icon: const Icon(Icons.lock_clock),
                                label: const Text('Hacer cierre'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isLoading ? null : _mostrarDialogoGasto,
                                icon: const Icon(Icons.receipt_long),
                                label: const Text('Agregar gasto'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _isLoading ? null : _desactivarCierre,
                                icon: const Icon(Icons.lock_open),
                                label: const Text('Desactivar cierre'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.orange,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 20),
                    ],
                    const Text(
                      'Gastos:',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    ..._resumen!['gastos'].map<Widget>((gasto) {
                      return Text('${gasto['concepto']}: ${formatearDinero(gasto['valor'])}');
                    }).toList(),
                    const Divider(),
                    Text(
                      'Total Gastos: ${formatearDinero(_resumen!['total_gastos'])}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(15),
                      color: Colors.blue[100],
                      child: Text(
                        'Saldo Neto: ${formatearDinero(_resumen!['saldo_neto'])}',
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );

    if (widget.embedded) return SafeArea(child: body);
    return Scaffold(
      appBar: AppBar(title: const Text('Resumen del Día')),
      body: body,
    );
  }
}

// ============= VERIFICAR CUENTA ACTIVA =============

Future<bool> verificarCuentaActiva(BuildContext context) async {
  try {
    final response = await apiGet(
      Uri.parse(
        '$apiBaseUrl/api/auth/verificar-activo?usuario_id=${SessionGlobal.usuarioId}',
      ),
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      if (data['activo'] == false) {
        if (context.mounted) {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: const Text('Cuenta Desactivada'),
              content: const Text('No has pagado. Contacta al administrador.'),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                      (route) => false,
                    );
                  },
                  child: const Text('Cerrar Sesión'),
                ),
              ],
            ),
          );
        }
        return false;
      }
    }
  } catch (_) {}
  return true;
}

// ============= PANEL DESARROLLADOR =============

class DesarrolladorScreen extends StatefulWidget {
  const DesarrolladorScreen({super.key});
  @override
  State<DesarrolladorScreen> createState() => _DesarrolladorScreenState();
}

class _DesarrolladorScreenState extends State<DesarrolladorScreen> {
  List _admins = [];
  List _solicitudes = [];
  bool _isLoading = true;

  final List<String> _todosDias = [
    'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo',
  ];

  @override
  void initState() {
    super.initState();
    _cargarUsuarios();
    _cargarSolicitudes();
  }

  Future<void> _cargarUsuarios() async {
    setState(() => _isLoading = true);
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/desarrollador/listar-usuarios?usuario_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200) {
        final admins = jsonDecode(response.body) as List;
        for (var admin in admins) {
          admin['_dias'] = <String>[];
          admin['_loadingDias'] = false;
        }
        setState(() => _admins = admins);
      }
    } catch (_) {}
    setState(() => _isLoading = false);
    _cargarSolicitudes();
  }

  Future<void> _cargarSolicitudes() async {
    try {
      final response = await apiGet(
        Uri.parse(
          '$apiBaseUrl/api/desarrollador/solicitudes?usuario_id=${SessionGlobal.usuarioId}',
        ),
      );
      if (response.statusCode == 200) {
        setState(() => _solicitudes = jsonDecode(response.body) as List);
      }
    } catch (_) {}
  }

  Future<void> _procesarSolicitud(int solicitudId, String accion) async {
    try {
      final response = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/desarrollador/aprobar-solicitud?usuario_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'solicitud_id': solicitudId, 'accion': accion}),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(data['mensaje'] ?? 'Solicitud procesada'),
              backgroundColor: accion == 'aprobar' ? Colors.green : Colors.orange,
            ),
          );
        }
        _cargarSolicitudes();
        _cargarUsuarios();
      } else {
        final err = jsonDecode(response.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(err['detail'] ?? 'Error')),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _cargarDiasAdmin(dynamic admin) async {
    admin['_loadingDias'] = true;
    setState(() {});
    try {
      final response = await apiGet(Uri.parse(
        '$apiBaseUrl/api/desarrollador/dias-registro?usuario_id=${SessionGlobal.usuarioId}&admin_id=${admin['id']}',
      ));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        admin['_dias'] = List<String>.from(data['dias'] ?? []);
      }
    } catch (_) {}
    admin['_loadingDias'] = false;
    setState(() {});
  }

  Future<void> _toggleDiaAdmin(dynamic admin, String dia) async {
    final dias = List<String>.from(admin['_dias'] ?? []);
    final updated = dias.contains(dia)
        ? dias.where((d) => d != dia).toList()
        : [...dias, dia];
    admin['_dias'] = updated;
    setState(() {});
    try {
      await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/desarrollador/dias-registro?usuario_id=${SessionGlobal.usuarioId}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'admin_id': admin['id'], 'dias': updated}),
      );
    } catch (_) {}
  }

  Future<void> _desactivar(int userId, String nombre) async {
    await apiPost(Uri.parse(
      '$apiBaseUrl/api/desarrollador/desactivar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
    ));
    _cargarUsuarios();
  }

  Future<void> _activar(int userId, String nombre) async {
    await apiPost(Uri.parse(
      '$apiBaseUrl/api/desarrollador/activar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
    ));
    _cargarUsuarios();
  }

  Future<void> _eliminar(int userId, String nombre) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmar'),
        content: Text('¿Eliminar a $nombre permanentemente?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok == true) {
      await apiPost(Uri.parse(
        '$apiBaseUrl/api/desarrollador/eliminar-usuario?usuario_id=${SessionGlobal.usuarioId}&target_id=$userId',
      ));
      _cargarUsuarios();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Panel Desarrollador'), backgroundColor: Colors.red),
      body: RefreshIndicator(
        onRefresh: () async { await _cargarUsuarios(); await _cargarSolicitudes(); },
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : ListView.builder(
                itemCount: _admins.length + (_solicitudes.isNotEmpty ? 1 : 0),
                itemBuilder: (_, i) {
                  if (_solicitudes.isNotEmpty && i == 0) {
                    return Card(
                      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      color: Colors.orange.shade50,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.pending_actions, color: Colors.orange.shade700, size: 22),
                                const SizedBox(width: 8),
                                Text(
                                  'Solicitudes Pendientes (${_solicitudes.length})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    color: Colors.orange.shade800,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ..._solicitudes.map((s) => Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s['nombres'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                                        Text(s['email'] ?? '', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                                        if ((s['mensaje'] ?? '').isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Container(
                                            padding: const EdgeInsets.all(8),
                                            decoration: BoxDecoration(
                                              color: Colors.grey.shade100,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Row(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Icon(Icons.message, size: 14, color: Colors.grey.shade600),
                                                const SizedBox(width: 6),
                                                Expanded(child: Text(s['mensaje'], style: const TextStyle(fontSize: 12))),
                                              ],
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 8),
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          children: [
                                            TextButton.icon(
                                              onPressed: () => _procesarSolicitud(s['id'], 'aprobar'),
                                              icon: const Icon(Icons.check_circle, color: Colors.green, size: 18),
                                              label: const Text('Aprobar', style: TextStyle(color: Colors.green)),
                                            ),
                                            const SizedBox(width: 4),
                                            TextButton.icon(
                                              onPressed: () => _procesarSolicitud(s['id'], 'rechazar'),
                                              icon: const Icon(Icons.cancel, color: Colors.red, size: 18),
                                              label: const Text('Rechazar', style: TextStyle(color: Colors.red)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                )),
                          ],
                        ),
                      ),
                    );
                  }
                  final adminIndex = _solicitudes.isNotEmpty ? i - 1 : i;
                  final admin = _admins[adminIndex];
                  final workers = admin['trabajadores'] as List;
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: ExpansionTile(
                      leading: Icon(
                        admin['activo'] ? Icons.check_circle : Icons.cancel,
                        color: admin['activo'] ? Colors.green : Colors.red,
                      ),
                      title: Text(admin['nombre'], style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text('${admin['email']} — Clientes: ${admin['clientes_count']}'),
                      onExpansionChanged: (expanded) {
                        if (expanded) _cargarDiasAdmin(admin);
                      },
                      children: [
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.settings, color: Colors.grey),
                          title: const Text('Opciones del administrador', style: TextStyle(fontSize: 13)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _mostrarOpcionesUsuario(admin['id'], admin['nombre'], admin['email'], admin['activo']),
                        ),
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Días bloqueados para registrar:',
                                style: TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
                              ),
                              const SizedBox(height: 8),
                              if (admin['_loadingDias'])
                                const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              else
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: _todosDias.map((dia) {
                                    final selected = (admin['_dias'] as List).contains(dia);
                                    return FilterChip(
                                      label: Text(dia[0].toUpperCase() + dia.substring(1), style: const TextStyle(fontSize: 12)),
                                      selected: selected,
                                      selectedColor: Colors.red.shade100,
                                      checkmarkColor: Colors.red,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (_) => _toggleDiaAdmin(admin, dia),
                                    );
                                  }).toList(),
                                ),
                              if (!admin['_loadingDias'] && (admin['_dias'] as List).isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 4),
                                    child: Text(
                                      'Ningún día bloqueado',
                                      style: TextStyle(fontSize: 11, color: Colors.green, fontStyle: FontStyle.italic),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                        const Divider(),
                        if (workers.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text('Sin trabajadores', style: TextStyle(color: Colors.grey)),
                          )
                        else
                          ...workers.map((w) => ListTile(
                                leading: Icon(
                                  w['activo'] ? Icons.person : Icons.person_off,
                                  color: w['activo'] ? Colors.blue : Colors.red,
                                ),
                                title: Text(w['nombre']),
                                subtitle: Text(w['email']),
                                trailing: IconButton(
                                  icon: const Icon(Icons.settings, color: Colors.grey),
                                  onPressed: () => _mostrarOpcionesUsuario(w['id'], w['nombre'], w['email'], w['activo']),
                                ),
                              )),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _mostrarOpcionesUsuario(int id, String nombre, String email, bool activo) async {
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(nombre),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Email: $email', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 8),
            Text('Estado: ${activo ? "Activo" : "Inactivo"}',
                style: TextStyle(color: activo ? Colors.green : Colors.red)),
            const Divider(),
            _opcionDialog(ctx, 'Cambiar email', Icons.email, Colors.blue, 'cambiar_email'),
            _opcionDialog(ctx, 'Cambiar contraseña', Icons.lock_reset, Colors.purple, 'cambiar_pass'),
            _opcionDialog(ctx, activo ? 'Desactivar' : 'Activar', Icons.block, Colors.orange, 'toggle_activo'),
            _opcionDialog(ctx, 'Eliminar permanentemente', Icons.delete_forever, Colors.red, 'eliminar'),
          ],
        ),
      ),
    );
    if (accion == null) return;
    switch (accion) {
      case 'cambiar_email':
        await _cambiarEmail(id, nombre);
        break;
      case 'cambiar_pass':
        await _cambiarContrasena(id, nombre);
        break;
      case 'toggle_activo':
        activo ? _desactivar(id, nombre) : _activar(id, nombre);
        break;
      case 'eliminar':
        _eliminar(id, nombre);
        break;
    }
  }

  Widget _opcionDialog(BuildContext ctx, String texto, IconData icono, Color color, String valor) {
    return InkWell(
      onTap: () => Navigator.pop(ctx, valor),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icono, color: color, size: 22),
            const SizedBox(width: 12),
            Text(texto, style: const TextStyle(fontSize: 15)),
          ],
        ),
      ),
    );
  }

  Future<void> _cambiarEmail(int userId, String nombre) async {
    final controller = TextEditingController();
    final nuevoEmail = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cambiar email de $nombre'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Nuevo email',
          ),
          keyboardType: TextInputType.emailAddress,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (nuevoEmail == null || nuevoEmail.isEmpty) return;
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/cambiar-email?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'target_id': userId, 'nuevo_email': nuevoEmail}),
      );
      if (resp.statusCode == 200 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Email actualizado'), backgroundColor: Colors.green));
        _cargarUsuarios();
      } else {
        final err = jsonDecode(resp.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err['detail'] ?? 'Error')));
        }
      }
    } catch (_) {}
  }

  Future<void> _cambiarContrasena(int userId, String nombre) async {
    final controller = TextEditingController();
    final nuevaPass = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Cambiar contraseña de $nombre'),
        content: TextField(
          controller: controller,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Nueva contraseña',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (nuevaPass == null || nuevaPass.isEmpty) return;
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/desarrollador/cambiar-contrasena?usuario_id=${SessionGlobal.usuarioId}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'target_id': userId, 'nueva_contrasena': nuevaPass}),
      );
      if (resp.statusCode == 200 && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Contraseña actualizada'), backgroundColor: Colors.green));
      } else {
        final err = jsonDecode(resp.body);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err['detail'] ?? 'Error')));
        }
      }
    } catch (_) {}
  }
}
