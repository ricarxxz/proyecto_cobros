import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'theme.dart';
import 'tiempo.dart';

/// Pantalla "Rutas: Abrir y Cerrar".
///
/// Permite abrir el cobro de una ruta (con su base en efectivo y el
/// trabajador asignado) y cerrar el cobro del día con su cuadre:
/// base + cobrado - prestado - gastos.
class RutasScreen extends StatefulWidget {
  final VoidCallback? onActualizado;

  const RutasScreen({super.key, this.onActualizado});

  @override
  State<RutasScreen> createState() => _RutasScreenState();
}

class _RutasScreenState extends State<RutasScreen> {
  List<dynamic> _rutas = [];
  List<dynamic> _trabajadores = [];
  bool _cargando = true;
  bool _abrirExpandido = false;
  bool _cerrarExpandido = false;

  String _rutaSel = '';
  int? _trabajadorSel;
  final TextEditingController _baseCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _baseCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final fecha = fechaIsoColombia();
      final respRutas = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas?fecha=$fecha'),
      );
      final respTrab = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/listar-trabajadores'),
      );
      if (!mounted) return;
      setState(() {
        _rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
        _trabajadores = respTrab.statusCode == 200 ? jsonDecode(respTrab.body) : [];
        final disponibles = _rutas
            .where(
              (r) => r['abierta'] != true && r['puede_abrirse_hoy'] == true,
            )
            .toList();
        if (!disponibles.any((r) => r['clave'] == _rutaSel)) {
          _rutaSel =
              disponibles.isEmpty ? '' : disponibles.first['clave'] as String;
        }
        _trabajadorSel ??= -1;
      });
    } catch (e) {
      if (mounted) _aviso(context, 'Error de conexión: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  void _aviso(BuildContext context, String mensaje) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(mensaje), backgroundColor: AppColors.rojo),
    );
  }

  Future<void> _abrirRuta() async {
    if (_rutaSel.isEmpty) return;
    final base = parseMilesTexto(_baseCtrl.text);
    final query = <String, String>{
      'valor_base': base.toStringAsFixed(0),
      'fecha': fechaIsoColombia(),
    };
    if (_trabajadorSel != null && _trabajadorSel! > 0) {
      query['trabajador_id'] = '$_trabajadorSel';
    }
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/rutas/$_rutaSel/abrir')
            .replace(queryParameters: query),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        _avisoOk(context, data['mensaje'] ?? 'Ruta abierta');
        _baseCtrl.clear();
        setState(() {
          _abrirExpandido = false;
          _cerrarExpandido = true;
        });
        _cargar();
        widget.onActualizado?.call();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(context, error['detail'] ?? 'No se pudo abrir la ruta');
      }
    } catch (e) {
      if (mounted) _aviso(context, 'Error de conexión: $e');
    }
  }

  void _avisoOk(BuildContext context, String mensaje) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(mensaje), backgroundColor: AppColors.verde),
    );
  }

  Future<void> _cerrarRuta(dynamic ruta) async {
    final t = (ruta['totales'] ?? {}) as Map<String, dynamic>;
    final baseInicial = (t['base_inicial'] as num?)?.toDouble() ?? 0;
    final cuotasTotal = (t['cuotas_total'] as num?)?.toDouble() ?? 0;
    final cartulinasTotal = (t['cartulinas_total'] as num?)?.toDouble() ?? 0;
    final prestamosTotal = (t['prestamos_total'] as num?)?.toDouble() ?? 0;
    final gastosTotal = (t['gastos_total'] as num?)?.toDouble() ?? 0;
    final saldoNeto = (t['saldo_neto'] as num?)?.toDouble() ??
        (cuotasTotal + cartulinasTotal - gastosTotal);
    final baseFinal = (t['base_final'] as num?)?.toDouble() ??
        (baseInicial + cuotasTotal + cartulinasTotal - prestamosTotal - gastosTotal);

    final notaCtrl = TextEditingController();
    var cerrarCobro = true;
    final cerrarCobroOk = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x881E293B),
      builder: (ctx) => RemixModalCard(
        title: 'Hacer Cierre — ${ruta['nombre']}',
        subtitle: 'Resumen completo del cobro para ${fechaLargaColombia()}',
        onClose: () => Navigator.pop(ctx, false),
        child: StatefulBuilder(
          builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: RemixColors.borde),
                ),
                child: Column(
                  children: [
                    _filaCuadre('Base inicial (manual)', formatoMonto(baseInicial)),
                    _filaCuadre('Cuotas cobradas', formatoMonto(cuotasTotal)),
                    _filaCuadre('Cartulinas', formatoMonto(cartulinasTotal)),
                    _filaCuadre(
                      'Préstamos del día',
                      '-${formatoMonto(prestamosTotal)}',
                      color: const Color(0xFF8E24AA),
                    ),
                    _filaCuadre(
                      'Total Gastos',
                      '-${formatoMonto(gastosTotal)}',
                      color: AppColors.rojo,
                    ),
                    const Divider(height: 16),
                    _filaCuadre(
                      'Saldo Neto (Ingresos - Gastos)',
                      formatoMonto(saldoNeto),
                      negrita: true,
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: RemixColors.celeste,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: RemixColors.celesteBorde),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Total de base',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            formatoMonto(baseFinal),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notaCtrl,
                maxLines: 2,
                decoration: remixInput(
                  label: 'Observación de cierre (opcional)',
                  hint: 'Ej. Cuadre completo sin novedades',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cerrar el cobro de ${ruta['nombre']} al confirmar',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Checkbox(
                    value: cerrarCobro,
                    onChanged: (v) => setState(() => cerrarCobro = v ?? true),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Volver'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: RemixColors.verde,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Confirmar cierre'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (cerrarCobroOk != true || !mounted) return;

    try {
      final resp = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/rutas/${ruta['clave']}/cerrar?fecha=${fechaIsoColombia()}',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'nota': notaCtrl.text.trim()}),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        _avisoOk(context, data['mensaje'] ?? 'Cierre guardado');
        _cargar();
        widget.onActualizado?.call();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(context, error['detail'] ?? 'No se pudo cerrar el cobro');
      }
    } catch (e) {
      if (mounted) _aviso(context, 'Error de conexión: $e');
    }
  }

  Future<void> _agregarGasto(String ruta) async {
    final conceptoCtrl = TextEditingController();
    final valorCtrl = TextEditingController();
    String categoria = 'Combustible';

    final guardar = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x881E293B),
      builder: (ctx) => RemixModalCard(
        title: 'Ingresar gasto',
        subtitle: 'Se descontará del saldo neto de este cobro',
        onClose: () => Navigator.pop(ctx, false),
        child: StatefulBuilder(
          builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: conceptoCtrl,
                decoration: remixInput(
                  label: 'Observación (¿de qué fue el gasto?)',
                  hint: 'Ej. Tanqueo moto, almuerzo ruta, papelería...',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valorCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: const [MilesInputFormatter()],
                decoration: remixInput(
                  label: 'Valor total (COP)',
                  hint: '20.000',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: categoria,
                decoration: remixInput(label: 'Categoría'),
                items: const [
                  DropdownMenuItem(
                    value: 'Combustible',
                    child: Text('Combustible'),
                  ),
                  DropdownMenuItem(
                    value: 'Alimentación',
                    child: Text('Alimentación'),
                  ),
                  DropdownMenuItem(
                    value: 'Mantenimiento',
                    child: Text('Mantenimiento'),
                  ),
                  DropdownMenuItem(
                    value: 'Papelería',
                    child: Text('Papelería'),
                  ),
                  DropdownMenuItem(value: 'Otro', child: Text('Otro')),
                ],
                onChanged: (v) => setState(() => categoria = v ?? 'Otro'),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancelar'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: RemixColors.gastos,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Guardar gasto'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (guardar != true || !mounted) return;
    final valor = parseMilesTexto(valorCtrl.text);
    if (valor <= 0) return;

    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/gastos/registrar'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'concepto': conceptoCtrl.text.trim(),
          'valor': valor,
          'categoria': categoria,
          'ruta': ruta,
          'fecha': fechaIsoColombia(),
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _avisoOk(context, 'Gasto registrado');
        _cargar();
        widget.onActualizado?.call();
      } else {
        _aviso(context, 'No se pudo registrar el gasto');
      }
    } catch (e) {
      if (mounted) _aviso(context, 'Error de conexión: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final abiertas = _rutas.where((r) => r['abierta'] == true).toList();
    final porAbrirHoy = _rutas
        .where((r) => r['abierta'] != true && r['puede_abrirse_hoy'] == true)
        .toList();
    final otrosDias = _rutas
        .where((r) => r['abierta'] != true && r['puede_abrirse_hoy'] != true)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tarjeta(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Fecha: ${fechaLargaColombia()}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                ),
              ),
              Text(
                '${abiertas.length} abiertos · ${porAbrirHoy.length} por abrir',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _acordeonAbrir(porAbrirHoy, otrosDias),
        const SizedBox(height: 12),
        _acordeonCerrar(abiertas),
      ],
    );
  }

  Widget _tarjeta({required Widget child}) {
    return RemixCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      radius: 18,
      child: child,
    );
  }

  Widget _acordeonAbrir(List cerradas, List otrosDias) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.borde),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          RemixAccordionHeader(
            title: 'Abrir',
            subtitle:
                '${cerradas.length} ${cerradas.length == 1 ? 'ruta disponible' : 'rutas disponibles'}',
            icon: Icons.lock_open_rounded,
            expanded: _abrirExpandido,
            onTap: () => setState(() => _abrirExpandido = !_abrirExpandido),
          ),
          if (_abrirExpandido)
            Padding(
              padding: const EdgeInsets.all(16),
              child: cerradas.isEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Hoy no hay rutas por abrir.',
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                        if (otrosDias.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          const Text(
                            'Las rutas de día solo se abren el día que '
                            'corresponde. Las de flujo (diarios, quincenales, '
                            'mensuales) se abren cualquier día.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: otrosDias
                                .map(
                                  (r) => Chip(
                                    label: Text('${r['nombre']}'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: _rutaSel.isEmpty ? null : _rutaSel,
                          decoration: remixInput(
                            label: 'Día o ruta que se va a abrir',
                            icon: Icons.event_outlined,
                          ),
                          items: cerradas
                              .map(
                                (r) => DropdownMenuItem<String>(
                                  value: r['clave'] as String,
                                  child: Text('${r['nombre']}'),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setState(() => _rutaSel = v ?? ''),
                        ),
                        const SizedBox(height: 14),
                        DropdownButtonFormField<int>(
                          initialValue: _trabajadorSel ?? -1,
                          decoration: remixInput(
                            label: 'Trabajador asignado',
                            icon: Icons.person,
                          ),
                          items: [
                            const DropdownMenuItem<int>(
                              value: -1,
                              child: Text('Administrador (yo mismo)'),
                            ),
                            ..._trabajadores.map(
                              (t) => DropdownMenuItem<int>(
                                value: t['id'] as int,
                                child: Text('${t['nombre']}'),
                              ),
                            ),
                          ],
                          onChanged: (v) => setState(() => _trabajadorSel = v ?? -1),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _baseCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: const [MilesInputFormatter()],
                          decoration: remixInput(
                            label: 'Base para iniciar el día (manual, COP)',
                            icon: Icons.payments_outlined,
                            hint: 'Ej. 150.000 o deja en 0',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Base a registrar al abrir: ${formatoMonto(_baseNumerico)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: RemixColors.morado,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 48),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: _rutaSel.isEmpty ? null : _abrirRuta,
                          icon: const Icon(Icons.lock_open_rounded, size: 18),
                          label: Text('Abrir ${_nombreRutaSeleccionada(cerradas)}'),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  double get _baseNumerico => parseMilesTexto(_baseCtrl.text);

  Future<void> _eliminarGasto(int gastoId) async {
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/gastos/$gastoId/eliminar'),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _avisoOk(context, 'Gasto eliminado');
        _cargar();
        widget.onActualizado?.call();
      } else {
        _aviso(context, 'No se pudo eliminar el gasto');
      }
    } catch (e) {
      if (mounted) _aviso(context, 'Error de conexión: $e');
    }
  }

  String _nombreRutaSeleccionada(List cerradas) {
    for (final r in cerradas) {
      if (r['clave'] == _rutaSel) return '${r['nombre']}';
    }
    return 'cobro';
  }

  Widget _acordeonCerrar(List abiertas) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.borde),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _cerrarExpandido = !_cerrarExpandido),
            child: Container(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFA5D6A7)),
                    ),
                    child: const Icon(
                      Icons.lock_outline_rounded,
                      color: AppColors.verde,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Cerrar',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: AppColors.texto,
                          ),
                        ),
                        Text(
                          '${abiertas.length} '
                          '${abiertas.length == 1 ? 'cobro abierto' : 'cobros abiertos'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _cerrarExpandido ? Icons.expand_less : Icons.expand_more,
                    color: const Color(0xFF64748B),
                  ),
                ],
              ),
            ),
          ),
          if (_cerrarExpandido)
            Container(
              color: const Color(0xFFF8FAFC),
              padding: const EdgeInsets.all(14),
              child: abiertas.isEmpty
                  ? Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.borde),
                      ),
                      child: const Column(
                        children: [
                          Text(
                            'No hay cobros abiertos en este momento',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Abre una ruta desde "Abrir" para comenzar a registrar movimientos.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF64748B),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : Column(
                      children: abiertas.map(_tarjetaRuta).toList(),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _tarjetaRuta(dynamic ruta) {
    final t = (ruta['totales'] ?? {}) as Map<String, dynamic>;
    return RemixCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(16),
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ruta['nombre']}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.texto,
                      ),
                    ),
                    Text(
                      ruta['abierta_at'] == null
                          ? 'Abierto hoy'
                          : 'Abierto ${fechaHoraColombia(ruta['abierta_at'])}'
                          '${ruta['trabajador'] != null ? ' · Trabajador: ${ruta['trabajador']['nombre']}' : ''}',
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
          const SizedBox(height: 12),
          _filaCuadre('Base inicial (manual)', formatoMonto(t['base_inicial'])),
          _filaCuadre(
            'Prestado en el día',
            '-${formatoMonto(t['prestamos_total'])}',
            color: AppColors.ambar,
          ),
          _filaCuadre('Cuotas cobradas', formatoMonto(t['cuotas_total'])),
          _filaCuadre('Cartulina', formatoMonto(t['cartulinas_total'])),
          const Divider(height: 18),
          _filaCuadre(
            'Total cobrado',
            formatoMonto(t['total_ingresos']),
            color: const Color(0xFF2E7D32),
            negrita: true,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Gastos (${ruta['nombre']})',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${((t['gastos'] as List?) ?? const []).length} ${((t['gastos'] as List?) ?? const []).length == 1 ? 'gasto registrado' : 'gastos registrados'}',
                      style: const TextStyle(fontSize: 11.5, color: RemixColors.textoSuave),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.azulMedio,
                  minimumSize: const Size(0, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () => _agregarGasto(ruta['clave']),
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text(
                  'Ingresar gasto',
                  style: TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (((t['gastos'] as List?) ?? const []).isEmpty)
            Text(
              'Sin gastos registrados en ${ruta['nombre']}.',
              style: const TextStyle(fontSize: 12, color: RemixColors.textoSuave),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: RemixColors.borde),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < ((t['gastos'] as List?) ?? const []).length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: RemixColors.bordeSuave),
                    Builder(builder: (_) {
                      final g = (t['gastos'] as List)[i] as Map<String, dynamic>;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${g['concepto'] ?? ''}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: RemixColors.texto,
                                    ),
                                  ),
                                  if (g['fecha_registro'] != null)
                                    Text(
                                      horaColombia(g['fecha_registro']),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: RemixColors.textoSuave,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              '-${formatoMonto(g['valor'])}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.rojo,
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: RemixColors.textoTenue,
                              ),
                              onPressed: () => _eliminarGasto(g['id'] as int),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 10),
          _filaCuadre(
            'Total de gastos',
            '-${formatoMonto(t['gastos_total'])}',
            color: AppColors.rojo,
            negrita: true,
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: RemixColors.celeste,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: RemixColors.celesteBorde),
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total de base',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        'Base inicial + cobrado - prestado - gastos',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF334155),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatoMonto(t['base_final']),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.verde),
              onPressed: () => _cerrarRuta(ruta),
              icon: const Icon(Icons.lock_outline_rounded, size: 18),
              label: const Text('Hacer cierre'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filaCuadre(
    String etiqueta,
    String valor, {
    Color? color,
    bool negrita = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              etiqueta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14.5, color: Color(0xFF475569)),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            valor,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: negrita ? FontWeight.w700 : FontWeight.w600,
              color: color ?? AppColors.texto,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
