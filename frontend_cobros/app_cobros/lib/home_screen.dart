import 'package:flutter/material.dart';

import 'dart:convert';
import 'dart:math' as math;

import 'administrar_clientes_widgets.dart';
import 'api_client.dart';
import 'clientes_widgets.dart';
// Dart admite imports circulares: aquí se reutilizan LoginScreen y las
// pantallas de cliente anterior que siguen en main.dart.
import 'main.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'resumen_widgets.dart';
import 'rutas_widgets.dart';
import 'session.dart';
import 'shell.dart';
import 'theme.dart';
import 'tiempo.dart';
import 'trabajadores_widgets.dart';
import 'vencidas_widgets.dart';
import 'widgets.dart';

/// Pantalla principal del administrador y del cobrador.
///
/// Usa el shell del mockup: 3 pestañas (Clientes, Vencidas, Resumen) y un menú
/// lateral que cambia según el rol.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  AppSection _seccion = AppSection.clientes;
  AppTab _tab = AppTab.clientes;
  int _vencidas = 0;
  List<String> _rutasAsignadas = const [];

  bool get _esAdmin => SessionGlobal.rol == 'administrador';

  @override
  void initState() {
    super.initState();
    _cargarVencidas();
    if (!_esAdmin) _cargarRutasAsignadas();
  }

  Future<void> _cargarRutasAsignadas() async {
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro?fecha=${fechaIsoColombia()}'),
      );
      if (!mounted || resp.statusCode != 200) return;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final lista = (data['rutas'] as List?) ?? [];
      setState(() {
        _rutasAsignadas = lista
            .map((r) => '${(r as Map)['nombre'] ?? r['clave'] ?? ''}')
            .where((s) => s.isNotEmpty)
            .toList();
      });
    } catch (_) {}
  }

  Future<void> _cargarVencidas() async {
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/alertas-cuotas-vencidas'),
      );
      if (!mounted || resp.statusCode != 200) return;
      final lista = jsonDecode(resp.body) as List;
      setState(() => _vencidas = lista.length);
    } catch (_) {}
  }

  void _irSeccion(AppSection seccion) {
    setState(() => _seccion = seccion);
  }

  void _irTab(AppTab tab) {
    setState(() {
      _tab = tab;
      if (tab == AppTab.clientes) {
        _seccion = AppSection.clientes;
      } else if (tab == AppTab.vencidas) {
        _seccion = AppSection.vencidas;
      } else {
        _seccion = AppSection.resumen;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppShell(
      userName: SessionGlobal.nombreUsuario ?? '',
      userRole: SessionGlobal.rol ?? '',
      userEmail: SessionGlobal.email,
      esAdmin: _esAdmin,
      rutasAsignadas: _rutasAsignadas,
      section: _seccion,
      tab: _tab,
      vencidasCount: _vencidas,
      onSelectSection: _irSeccion,
      onSelectTab: _irTab,
      onRefresh: () {
        _cargarVencidas();
        if (!_esAdmin) _cargarRutasAsignadas();
        setState(() {});
      },
      onAbrirCliente: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const RegistroClienteDosPasosScreen()),
      ),
      onAdministrarClientes: () => _irSeccion(AppSection.administrarClientes),
      onAbrirClienteAnterior: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const RegistroClienteAnteriorScreen()),
      ),
      onPerfil: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const PerfilScreen()),
      ),
      onCerrarSesion: () {
        SessionGlobal.usuarioId = null;
        ApiSession.token = null;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      },
      child: _contenido(),
    );
  }

  Widget _contenido() {
    switch (_seccion) {
      case AppSection.resumen:
        return ResumenScreen(
          onActualizado: () {
            _cargarVencidas();
            setState(() {});
          },
        );
      case AppSection.clientes:
        return ClientesScreen(esAdmin: _esAdmin);
      case AppSection.administrarClientes:
        return const AdministrarClientesScreen();
      case AppSection.vencidas:
        return VencidasScreen(
          onActualizado: () {
            _cargarVencidas();
            setState(() {});
          },
        );
      case AppSection.rutas:
        return RutasScreen(
          onActualizado: () {
            _cargarVencidas();
            setState(() {});
          },
        );
      case AppSection.trabajadores:
        return const TrabajadoresScreen();
    }
  }
}

/// Registro de cliente en dos pasos.
///
/// Paso 1: datos del cliente (con dirección, barrio, tipo de cobro y día).
/// Paso 2: datos del préstamo (capital, interés, cuotas y cartulina).
class RegistroClienteDosPasosScreen extends StatefulWidget {
  const RegistroClienteDosPasosScreen({super.key});

  @override
  State<RegistroClienteDosPasosScreen> createState() =>
      _RegistroClienteDosPasosScreenState();
}

class _RegistroClienteDosPasosScreenState
    extends State<RegistroClienteDosPasosScreen> {
  final _nombreCtrl = TextEditingController();
  final _cedulaCtrl = TextEditingController();
  final _telefonoCtrl = TextEditingController();
  final _direccionCtrl = TextEditingController();
  final _barrioCtrl = TextEditingController();
  final _notasCtrl = TextEditingController();

  final _montoCtrl = TextEditingController();
  final _interesCtrl = TextEditingController(text: '20');
  final _cuotasCtrl = TextEditingController(text: '10');
  final _cartulinaCtrl = TextEditingController(text: '0');

  String _frecuencia = 'semanal';
  String _dia = diaClaveColombia();
  bool _cobrarCartulina = true;
  bool _cartulinaEditadaManual = false;
  bool _cargando = false;
  bool _verificandoRuta = true;
  bool _tieneRutaAbierta = false;
  int _paso = 1;
  int? _clienteId;

  static const _frecuencias = {
    'diario': 'Diario',
    'semanal': 'Semanal',
    'quincenal': 'Quincenal',
    'mensual': 'Mensual',
  };

  @override
  void initState() {
    super.initState();
    _revisarRutaAbierta();
  }

  Future<void> _revisarRutaAbierta() async {
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro?fecha=${fechaIsoColombia()}'),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        setState(() {
          _tieneRutaAbierta =
              data['tiene_ruta_abierta'] == true || data['puede_cobrar'] == true;
          _verificandoRuta = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _tieneRutaAbierta = false;
        _verificandoRuta = false;
      });
    }
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _cedulaCtrl.dispose();
    _telefonoCtrl.dispose();
    _direccionCtrl.dispose();
    _barrioCtrl.dispose();
    _notasCtrl.dispose();
    _montoCtrl.dispose();
    _interesCtrl.dispose();
    _cuotasCtrl.dispose();
    _cartulinaCtrl.dispose();
    super.dispose();
  }

  void _aviso(String mensaje, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: error ? AppColors.rojo : AppColors.verde,
      ),
    );
  }

  double get _monto => parseMilesTexto(_montoCtrl.text);

  double get _cartulinaSugerida {
    if (!_cobrarCartulina || _monto <= 0) return 0;
    return ((_monto * 0.05) / 1000).ceil() * 1000;
  }

  double get _cartulinaFinal {
    if (!_cobrarCartulina) return 0;
    if (_cartulinaEditadaManual) {
      return parseMilesTexto(_cartulinaCtrl.text);
    }
    return _cartulinaSugerida;
  }

  double get _total =>
      _monto + (_monto * (double.tryParse(_interesCtrl.text) ?? 0) / 100);

  Future<void> _guardarCliente() async {
    if (_nombreCtrl.text.trim().isEmpty || _telefonoCtrl.text.trim().isEmpty) {
      _aviso('Nombre y teléfono son obligatorios.', error: true);
      return;
    }
    setState(() => _cargando = true);
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/clientes/registrar-rapido'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': _nombreCtrl.text.trim(),
          'cedula': _cedulaCtrl.text.trim(),
          'telefono': _telefonoCtrl.text.trim(),
          'direccion': _direccionCtrl.text.trim(),
          'barrio': _barrioCtrl.text.trim(),
          'notas': _notasCtrl.text.trim(),
          'frecuencia': _frecuencia,
          'dia_cobro': _dia,
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        await _revisarRutaAbierta();
        if (!mounted) return;
        setState(() {
          _clienteId = data['cliente_id'] as int;
          _paso = 2;
          _cartulinaEditadaManual = false;
          _cartulinaCtrl.text = formatearMilesTexto(
            _cartulinaSugerida.toStringAsFixed(0),
          );
        });
      } else {
        final error = jsonDecode(resp.body);
        _aviso(error['detail'] ?? 'No se pudo registrar el cliente', error: true);
      }
    } catch (e) {
      _aviso('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _guardarPrestamo() async {
    if (_clienteId == null) return;
    if (!_tieneRutaAbierta) {
      _aviso(
        'Debes abrir una ruta de cobro hoy en "Rutas: Abrir y Cerrar" antes de generar un crédito.',
        error: true,
      );
      return;
    }
    final monto = _monto;
    if (monto <= 0) {
      _aviso('Ingresa el monto a prestar.', error: true);
      return;
    }
    setState(() => _cargando = true);
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/prestamos/crear'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'cliente_id': _clienteId,
          'monto_prestado': monto,
          'interes_porcentaje': double.tryParse(_interesCtrl.text) ?? 20,
          'numero_cuotas': math.max(1, parseMilesTexto(_cuotasCtrl.text).toInt()),
          'frecuencia': _frecuencia,
          'cobrar_cartulina': _cobrarCartulina,
          if (_cobrarCartulina) 'valor_cartulina': _cartulinaFinal,
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        _aviso(data['mensaje'] ?? 'Préstamo registrado');
        Navigator.of(context).pop();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(error['detail'] ?? 'No se pudo registrar el préstamo', error: true);
      }
    } catch (e) {
      _aviso('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_paso == 1 ? 'Registrar Cliente' : 'Nuevo Préstamo'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(value: _paso / 2),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: _paso == 1 ? _pasoCliente() : _pasoPrestamo(),
      ),
    );
  }

  Widget _pasoCliente() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _campo(_nombreCtrl, 'Nombre completo', Icons.badge_outlined),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _campo(_cedulaCtrl, 'Cédula', Icons.numbers)),
            const SizedBox(width: 12),
            Expanded(
              child: _campo(
                _telefonoCtrl,
                'Teléfono / WhatsApp',
                Icons.phone_outlined,
                numerico: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _campo(_direccionCtrl, 'Dirección', Icons.home_outlined)),
            const SizedBox(width: 12),
            Expanded(child: _campo(_barrioCtrl, 'Barrio', Icons.map_outlined)),
          ],
        ),
        const SizedBox(height: 16),
        const Text(
          'Tipo de cobro',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Row(
          children: _frecuencias.entries.map((e) {
            final activo = _frecuencia == e.key;
            return Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InkWell(
                  onTap: () => setState(() => _frecuencia = e.key),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: activo ? Colors.white : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: activo ? AppColors.morado : AppColors.borde,
                        width: activo ? 1.5 : 1,
                      ),
                    ),
                    child: Text(
                      e.value,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: activo ? AppColors.texto : const Color(0xFF64748B),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (_frecuencia == 'semanal') ...[
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _dia,
            decoration: const InputDecoration(labelText: 'Día de cobro'),
            items: const [
              DropdownMenuItem(value: 'lunes', child: Text('Lunes')),
              DropdownMenuItem(value: 'martes', child: Text('Martes')),
              DropdownMenuItem(value: 'miercoles', child: Text('Miércoles')),
              DropdownMenuItem(value: 'jueves', child: Text('Jueves')),
              DropdownMenuItem(value: 'viernes', child: Text('Viernes')),
              DropdownMenuItem(value: 'sabado', child: Text('Sábado')),
              DropdownMenuItem(value: 'domingo', child: Text('Domingo')),
            ],
            onChanged: (v) => setState(() => _dia = v ?? 'lunes'),
          ),
        ],
        const SizedBox(height: 12),
        _campo(_notasCtrl, 'Notas (opcional)', Icons.notes_outlined),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.morado,
            minimumSize: const Size(0, 50),
          ),
          onPressed: _cargando ? null : _guardarCliente,
          icon: _cargando
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.arrow_forward, size: 18),
          label: const Text('Continuar con el préstamo'),
        ),
      ],
    );
  }

  Widget _pasoPrestamo() {
    final cuotas = math.max(1, parseMilesTexto(_cuotasCtrl.text).toInt());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_verificandoRuta && !_tieneRutaAbierta) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_clock, size: 18, color: Color(0xFFDC2626)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Debes abrir una ruta de cobro en "Rutas: Abrir y Cerrar" antes de generar un crédito o cobrar cartulina.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF991B1B),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            children: [
              InitialsAvatar(name: _nombreCtrl.text, radius: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _nombreCtrl.text,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Ruta: ${_frecuencia == 'semanal' ? _dia : _frecuencias[_frecuencia]}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _campo(
          _montoCtrl,
          'Monto a prestar',
          Icons.attach_money,
          numerico: true,
          conMiles: true,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _campo(
                _interesCtrl,
                'Interés (%)',
                Icons.percent,
                numerico: true,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _campo(
                _cuotasCtrl,
                'Nº de cuotas',
                Icons.numbers,
                numerico: true,
                conMiles: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          value: _cobrarCartulina,
          onChanged: (v) => setState(() {
            _cobrarCartulina = v;
            _cartulinaCtrl.text = formatearMilesTexto(
              _cartulinaSugerida.toStringAsFixed(0),
            );
          }),
          title: const Text(
            'Cobrar cartulina',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          subtitle: Text(
            '5% del capital: ${formatoMonto(_cartulinaSugerida)}',
            style: const TextStyle(fontSize: 12),
          ),
          contentPadding: EdgeInsets.zero,
        ),
        if (_cobrarCartulina)
          TextField(
            controller: _cartulinaCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: const [MilesInputFormatter()],
            onChanged: (_) {
              _cartulinaEditadaManual = true;
              setState(() {});
            },
            decoration: remixInput(
              label: 'Valor de la cartulina',
              icon: Icons.receipt_outlined,
            ),
          ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.celeste,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              _filaResumen('Total a pagar', formatoMonto(_total)),
              _filaResumen(
                'Valor de cada cuota',
                formatoMonto(cuotas > 0 ? _total / cuotas : 0),
              ),
              _filaResumen(
                'Cartulina descontada',
                _cobrarCartulina ? '-${formatoMonto(_cartulinaFinal)}' : '\$0',
              ),
              _filaResumen(
                'Se entrega al cliente',
                formatoMonto(_monto - _cartulinaFinal),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.verde,
            minimumSize: const Size(0, 50),
          ),
          onPressed: (_cargando || !_tieneRutaAbierta) ? null : _guardarPrestamo,
          icon: _cargando
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.check, size: 18),
          label: const Text('Registrar cliente y préstamo'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => setState(() => _paso = 1),
          child: const Text('Volver a los datos del cliente'),
        ),
      ],
    );
  }

  Widget _filaResumen(String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            etiqueta,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF334155)),
          ),
          Text(
            valor,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _campo(
    TextEditingController controller,
    String etiqueta,
    IconData icono, {
    bool numerico = false,
    bool conMiles = false,
  }) {
    return TextField(
      controller: controller,
      keyboardType: numerico
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      inputFormatters: conMiles ? const [MilesInputFormatter()] : null,
      onChanged: (_) {
        if (controller == _montoCtrl && !_cartulinaEditadaManual) {
          _cartulinaCtrl.text = formatearMilesTexto(
            _cartulinaSugerida.toStringAsFixed(0),
          );
        }
        setState(() {});
      },
      decoration: remixInput(
        label: etiqueta,
        icon: icono,
      ),
    );
  }
}
