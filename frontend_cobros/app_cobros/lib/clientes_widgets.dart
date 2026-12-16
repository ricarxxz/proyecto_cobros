import 'package:flutter/material.dart';

import 'dart:convert';

import 'administrar_clientes_widgets.dart';
import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'theme.dart';
import 'tiempo.dart';
import 'widgets.dart';

/// Pestaña "Mis Cobros": clientes de la ruta abierta con su saldo.
///
/// Permite filtrar por día y frecuencia, buscar por barrio, arrastrar para
/// reordenar la ruta y registrar cobros (cuota o liquidación).
class ClientesScreen extends StatefulWidget {
  final bool esAdmin;
  final String? rutaInicial;

  const ClientesScreen({super.key, this.esAdmin = true, this.rutaInicial});

  @override
  State<ClientesScreen> createState() => _ClientesScreenState();
}

class _ClientesScreenState extends State<ClientesScreen> {
  List<dynamic> _clientes = [];
  List<dynamic> _rutas = [];
  bool _cargando = true;
  bool _puedeCobrar = true;
  String _diaSeleccionado = _diaHoyEtiqueta();
  String _frecuencia = 'todas';
  String _busqueda = '';

  static const _diasOpciones = [
    'Todos',
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  static String _diaHoyEtiqueta() {
    const etiquetas = [
      'Lunes',
      'Martes',
      'Miércoles',
      'Jueves',
      'Viernes',
      'Sábado',
      'Domingo',
    ];
    return etiquetas[ahoraColombia().weekday - 1];
  }

  static String _claveDia(String etiqueta) {
    return etiqueta
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u');
  }

  @override
  void initState() {
    super.initState();
    if (widget.rutaInicial != null && widget.rutaInicial!.isNotEmpty) {
      final r = widget.rutaInicial!.toLowerCase();
      if (r == 'diarios') {
        _diaSeleccionado = 'Todos';
        _frecuencia = 'diario';
      } else if (r == 'quincenales') {
        _diaSeleccionado = 'Todos';
        _frecuencia = 'quincenal';
      } else if (r == 'mensuales') {
        _diaSeleccionado = 'Todos';
        _frecuencia = 'mensual';
      } else {
        for (final op in _diasOpciones) {
          if (_claveDia(op) == r) {
            _diaSeleccionado = op;
            break;
          }
        }
      }
    }
    _cargar();
  }

  String _rutaParaQuery() {
    if (!widget.esAdmin) return '';
    if (_frecuencia == 'diario') return 'diarios';
    if (_frecuencia == 'quincenal') return 'quincenales';
    if (_frecuencia == 'mensual') return 'mensuales';
    if (_diaSeleccionado != 'Todos') return _claveDia(_diaSeleccionado);
    return 'todas';
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final fecha = fechaIsoColombia();
      final respEstado = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro?fecha=$fecha'),
      );
      final respRutas = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas?fecha=$fecha'),
      );
      if (!mounted) return;

      var rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
      final estado = respEstado.statusCode == 200
          ? jsonDecode(respEstado.body)
          : {'puede_cobrar': false};

      final rutaQuery = _rutaParaQuery();
      final params = <String, String>{
        if (rutaQuery.isNotEmpty) 'ruta': rutaQuery,
        if (_frecuencia != 'todas') 'frecuencia': _frecuencia,
        if (_busqueda.trim().isNotEmpty) 'q': _busqueda.trim(),
      };
      final query = params.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/clientes/por-ruta?$query'),
      );
      if (!mounted) return;

      setState(() {
        _rutas = rutas;
        final lista = resp.statusCode == 200 ? jsonDecode(resp.body) : [];
        _clientes = (lista as List<dynamic>).toList()
          ..sort((a, b) {
            final pa = a['pagado_hoy'] == true ? 1 : 0;
            final pb = b['pagado_hoy'] == true ? 1 : 0;
            if (pa != pb) return pa - pb;
            final oa = (a['orden'] as num?)?.toDouble() ?? 0;
            final ob = (b['orden'] as num?)?.toDouble() ?? 0;
            return oa.compareTo(ob);
          });
        _puedeCobrar = estado['puede_cobrar'] == true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de conexión: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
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

  /// Reordena la ruta: el cliente arrastrado intercambia lugar con el vecino.
  Future<void> _intercambiar(int indice, int otro) async {
    if (indice == otro ||
        indice < 0 ||
        otro < 0 ||
        indice >= _clientes.length ||
        otro >= _clientes.length) {
      return;
    }
    final a = _clientes[indice];
    final b = _clientes[otro];
    final nuevo = List<dynamic>.from(_clientes);
    nuevo[indice] = b;
    nuevo[otro] = a;
    setState(() => _clientes = nuevo);

    try {
      await apiPost(
        Uri.parse('$apiBaseUrl/api/admin/reordenar-clientes'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'ordenes': [
            {'id': b['id'], 'orden': indice},
            {'id': a['id'], 'orden': otro},
          ],
        }),
      );
    } catch (_) {}
  }

  Future<void> _cobrar(dynamic cliente) async {
    if (!_puedeCobrar) {
      _aviso(
        widget.esAdmin
            ? 'Debes abrir una ruta de cobro en "Rutas: Abrir y Cerrar" antes de cobrar o registrar cartulinas.'
            : 'No tienes una ruta abierta hoy. Pide al administrador que abra tu ruta.',
        error: true,
      );
      return;
    }
    final cuota = cliente['proxima_cuota'];
    if (cuota == null) {
      _aviso('Este cliente no tiene cuotas pendientes.', error: true);
      return;
    }

    final pendiente = (cliente['deuda_total'] ?? 0).toDouble();
    final valorCuota = (cliente['valor_cuota'] ?? 0).toDouble();

    final valorCtrl = TextEditingController(
      text: formatearMilesTexto(
        (valorCuota > 0 ? valorCuota : pendiente).toStringAsFixed(0),
      ),
    );
    final cartulinaCtrl = TextEditingController(text: '0');
    final notaCtrl = TextEditingController();
    String tipo = 'cuota';

    final guardar = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x881E293B),
      builder: (ctx) => RemixModalCard(
        title: 'Cobrar a ${cliente['nombres']}',
        subtitle:
            'Saldo pendiente: ${formatoMonto(pendiente)} · Cuota: ${formatoMonto(valorCuota)}',
        onClose: () => Navigator.pop(ctx, false),
        child: StatefulBuilder(
          builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _SelectorTipo(
                        etiqueta: 'Cuota',
                        seleccionado: tipo == 'cuota',
                        onTap: () => setState(() {
                          tipo = 'cuota';
                          valorCtrl.text = formatearMilesTexto(
                            valorCuota.toStringAsFixed(0),
                          );
                        }),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _SelectorTipo(
                        etiqueta: 'Abono',
                        seleccionado: tipo == 'abono',
                        onTap: () => setState(() {
                          tipo = 'abono';
                        }),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _SelectorTipo(
                        etiqueta: 'Liquidar',
                        seleccionado: tipo == 'liquidacion',
                        onTap: () => setState(() {
                          tipo = 'liquidacion';
                          valorCtrl.text = formatearMilesTexto(
                            pendiente.toStringAsFixed(0),
                          );
                        }),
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
                      controller: valorCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: const [MilesInputFormatter()],
                      decoration: remixInput(
                        label: 'Valor cuota / abono',
                        icon: Icons.payments_outlined,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: cartulinaCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: const [MilesInputFormatter()],
                      decoration: remixInput(
                        label: 'Cartulina (opcional)',
                        icon: Icons.receipt_outlined,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notaCtrl,
                decoration: remixInput(
                  label: 'Nota (opcional)',
                  hint: 'Ej. Pago en efectivo o transferencia',
                ),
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
                          backgroundColor: RemixColors.azul,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Registrar ingreso'),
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
    final cartulina = parseMilesTexto(cartulinaCtrl.text);
    if (valor <= 0 && cartulina <= 0) {
      _aviso('Ingresa un valor válido.', error: true);
      return;
    }

    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/cobros/registrar-pago'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'cuota_id': cuota['id'],
          'cantidad_pagada': valor,
          'tipo': tipo,
          'cartulina': cartulina,
          'nota': notaCtrl.text.trim().isEmpty ? null : notaCtrl.text.trim(),
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        _aviso(
          'Cobro registrado: ${formatoMonto(valor + cartulina)} · ${cliente['nombres']} pasó al final',
        );
        if (data['prestamo_finalizado'] == true) {
          _aviso('Préstamo liquidado por completo.');
        }
        _cargar();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(error['detail'] ?? 'No se pudo registrar el cobro', error: true);
      }
    } catch (e) {
      _aviso('Error de conexión: $e', error: true);
    }
  }

  Future<void> _aplazar(dynamic cliente) async {
    final cuota = cliente['proxima_cuota'];
    if (cuota == null) return;
    try {
      final resp = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/cobros/gestionar-cuota?cuota_id=${cuota['id']}&accion=aplazar',
        ),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _aviso('Cuota aplazada 7 días');
        _cargar();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(error['detail'] ?? 'No se pudo aplazar', error: true);
      }
    } catch (e) {
      _aviso('Error de conexión: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_puedeCobrar)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_clock, color: AppColors.rojo, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.esAdmin
                        ? 'No hay una ruta abierta hoy. Abre una ruta en "Rutas: Abrir y Cerrar" para poder cobrar o registrar cartulinas.'
                        : 'No tienes una ruta abierta hoy. Pide al administrador que abra tu ruta para poder cobrar.',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF7F1D1D)),
                  ),
                ),
              ],
            ),
          ),
        _buscador(),
        if (widget.esAdmin) ...[
          const SizedBox(height: 10),
          _filtros(),
        ],
        const SizedBox(height: 12),
        if (_clientes.isEmpty)
          const EmptyState(
            icon: Icons.people_outline,
            title: 'Sin clientes',
            message: 'No hay clientes en la ruta abierta con los filtros elegidos.',
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${_clientes.length} ${_clientes.length == 1 ? 'cliente en ruta' : 'clientes en ruta'}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ),
                const Icon(
                  Icons.drag_indicator,
                  size: 15,
                  color: Color(0xFF94A3B8),
                ),
                const SizedBox(width: 4),
                const Text(
                  'Mantén y arrastra para ordenar',
                  style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _listaClientes(),
        ],
      ],
    );
  }

  Widget _listaClientes() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borde),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < _clientes.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: Color(0xFFEAEFF5)),
            _filaArrastrable(i),
          ],
        ],
      ),
    );
  }

  Widget _filaArrastrable(int i) {
    final cliente = _clientes[i];
    final id = '${cliente['id']}';
    final fila = _FilaCliente(
      cliente: cliente,
      indice: i,
      onTap: () => _abrirResumen(cliente),
    );

    if (_clientes.length < 2) return fila;

    return DragTarget<String>(
      onWillAcceptWithDetails: (details) {
        if (details.data == id) return false;
        final from = _clientes.indexWhere((c) => '${c['id']}' == details.data);
        if (from != -1 && from != i) _intercambiar(from, i);
        return false;
      },
      builder: (context, candidatos, _) {
        final resaltada = candidatos.isNotEmpty;
        return LongPressDraggable<String>(
          data: id,
          delay: const Duration(milliseconds: 250),
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              width: MediaQuery.of(context).size.width - 56,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF3B82F6), width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.drag_indicator,
                    size: 20,
                    color: Color(0xFF3B82F6),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${cliente['nombres']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: fila),
          child: Container(
            color: resaltada ? const Color(0xFFEFF6FF) : Colors.transparent,
            child: fila,
          ),
        );
      },
    );
  }

  Future<void> _abrirResumen(dynamic cliente) async {
    final cuota = cliente['proxima_cuota'];
    final deuda = (cliente['deuda_total'] as num?)?.toDouble() ?? 0;
    final valorCuota = (cliente['valor_cuota'] as num?)?.toDouble() ?? 0;
    final frecuencia = '${cliente['frecuencia'] ?? 'semanal'}';
    final dia = '${cliente['dia_cobro'] ?? ''}';
    final barrio = '${cliente['barrio'] ?? ''}';
    final direccion = '${cliente['direccion'] ?? ''}';
    final telefono = '${cliente['telefono'] ?? ''}';
    final pendientes = (cliente['cuotas_pendientes'] as num?)?.toInt() ?? 0;
    final pagadas = (cliente['cuotas_pagadas'] as num?)?.toInt() ?? 0;
    final totales = (cliente['cuotas_totales'] as num?)?.toInt() ?? 0;
    final capital = (cliente['capital'] as num?)?.toDouble() ?? 0;
    final progreso = totales > 0 ? (pagadas / totales).clamp(0.0, 1.0) : 0.0;
    final ubicacion =
        [direccion, barrio].where((e) => e.trim().isNotEmpty).join(', ');
    final horario = frecuencia.toLowerCase() == 'semanal'
        ? '${_cap(dia)} · Semanal'
        : 'Cobro ${_cap(frecuencia)}';

    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '${cliente['nombres']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(
                      Icons.close,
                      size: 20,
                      color: Color(0xFF94A3B8),
                    ),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              if (ubicacion.isNotEmpty)
                Row(
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      size: 14,
                      color: Color(0xFF94A3B8),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ubicacion,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(
                    Icons.phone_outlined,
                    size: 14,
                    color: Color(0xFF94A3B8),
                  ),
                  const SizedBox(width: 6),
                  if (telefono.isNotEmpty) ...[
                    Text(
                      telefono,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF3B82F6),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '·',
                        style: TextStyle(color: Color(0xFF94A3B8)),
                      ),
                    ),
                  ],
                  Expanded(
                    child: Text(
                      horario,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4F6FA),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: cuota == null
                    ? const Text(
                        'Este cliente no tiene cuotas pendientes por cobrar.',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF64748B),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Préstamo ${_cap(frecuencia)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                              Text(
                                totales > 0
                                    ? 'Cuota $pagadas/$totales'
                                    : '$pendientes ${pendientes == 1 ? 'cuota' : 'cuotas'} pendientes',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Valor cuota',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    Text(
                                      formatoMonto(valorCuota),
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text(
                                      'Saldo pendiente',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    Text(
                                      formatoMonto(deuda),
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF23438C),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: progreso,
                              minHeight: 6,
                              backgroundColor: const Color(0xFFE2E8F0),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                cuota['atrasada'] == true
                                    ? const Color(0xFFEF4444)
                                    : const Color(0xFF3B82F6),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Capital: ${formatoMonto(capital)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF475569),
                                ),
                              ),
                              Text(
                                'Próx. cuota: ${_fechaCorta(cuota['vencimiento'])}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 16),
              if (cuota != null)
                Row(
                  children: [
                    Expanded(
                      child: _botonResumen(
                        'Abonar',
                        const Color(0xFF3B82F6),
                        Colors.white,
                        () => Navigator.pop(ctx, 'cobrar'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _botonResumen(
                        'Aplazar',
                        const Color(0xFFFEF3C7),
                        const Color(0xFF92400E),
                        () => Navigator.pop(ctx, 'aplazar'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _botonResumen(
                        'Cerrar',
                        const Color(0xFFF1F5F9),
                        const Color(0xFF334155),
                        () => Navigator.pop(ctx),
                      ),
                    ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.esAdmin) ...[
                      _botonResumen(
                        'Crear nuevo préstamo',
                        const Color(0xFF2563EB),
                        Colors.white,
                        () => Navigator.pop(ctx, 'nuevo_prestamo'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    _botonResumen(
                      'Cerrar',
                      const Color(0xFFF1F5F9),
                      const Color(0xFF334155),
                      () => Navigator.pop(ctx),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );

    if (!mounted) return;
    if (accion == 'cobrar') {
      await _cobrar(cliente);
    } else if (accion == 'aplazar') {
      await _aplazar(cliente);
    } else if (accion == 'nuevo_prestamo') {
      final ok = await mostrarModalNuevoPrestamo(
        context,
        cliente: cliente as Map<String, dynamic>,
      );
      if (ok && mounted) {
        _aviso('Préstamo creado');
        _cargar();
      }
    }
  }

  Widget _botonResumen(
    String texto,
    Color fondo,
    Color textoColor,
    VoidCallback onTap,
  ) {
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: fondo,
        foregroundColor: textoColor,
        elevation: 0,
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      onPressed: onTap,
      child: Text(
        texto,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
    );
  }

  String _cap(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  String _fechaCorta(dynamic valor) {
    final s = '${valor ?? ''}';
    if (s.length >= 10) {
      return '${s.substring(8, 10)}/${s.substring(5, 7)}/${s.substring(0, 4)}';
    }
    return s;
  }

  Widget _filtros() {
    return Row(
      children: [
        Expanded(
          child: _PastillaFiltro(
            icono: Icons.event_outlined,
            etiqueta: _diaSeleccionado,
            items: _diasOpciones
                .map((d) => DropdownMenuItem(value: d, child: Text(d)))
                .toList(),
            valor: _diaSeleccionado,
            onChanged: (v) {
              setState(() {
                _diaSeleccionado = (v as String?) ?? 'Todos';
                if (_diaSeleccionado != 'Todos' &&
                    (_frecuencia == 'diario' ||
                        _frecuencia == 'quincenal' ||
                        _frecuencia == 'mensual')) {
                  _frecuencia = 'semanal';
                }
              });
              _cargar();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _PastillaFiltro(
            icono: Icons.swap_horiz_rounded,
            etiqueta: 'Cobro',
            items: const [
              DropdownMenuItem(value: 'todas', child: Text('Todas')),
              DropdownMenuItem(value: 'diario', child: Text('Diario')),
              DropdownMenuItem(value: 'semanal', child: Text('Semanal')),
              DropdownMenuItem(value: 'quincenal', child: Text('Quincenal')),
              DropdownMenuItem(value: 'mensual', child: Text('Mensual')),
            ],
            valor: _frecuencia,
            onChanged: (v) {
              setState(() {
                _frecuencia = (v as String?) ?? 'todas';
                if (_frecuencia == 'diario' ||
                    _frecuencia == 'quincenal' ||
                    _frecuencia == 'mensual') {
                  _diaSeleccionado = 'Todos';
                }
              });
              _cargar();
            },
          ),
        ),
      ],
    );
  }

  Widget _buscador() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borde),
      ),
      child: TextField(
        onChanged: (v) {
          _busqueda = v;
          _cargar();
        },
        decoration: const InputDecoration(
          hintText: 'Buscar por nombre, cédula o barrio',
          prefixIcon: Icon(Icons.search, color: Color(0xFF64748B)),
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),
      ),
    );
  }
}

class _SelectorTipo extends StatelessWidget {
  final String etiqueta;
  final bool seleccionado;
  final VoidCallback onTap;

  const _SelectorTipo({
    required this.etiqueta,
    required this.seleccionado,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: seleccionado ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: seleccionado
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Text(
          etiqueta,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: seleccionado ? AppColors.texto : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }
}

class _FilaCliente extends StatelessWidget {
  final dynamic cliente;
  final int indice;
  final VoidCallback onTap;

  const _FilaCliente({
    required this.cliente,
    required this.indice,
    required this.onTap,
  });

  String _capitalizar(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  @override
  Widget build(BuildContext context) {
    final deuda = (cliente['deuda_total'] as num?)?.toDouble() ?? 0;
    final cuota = cliente['proxima_cuota'];
    final valorCuota = (cliente['valor_cuota'] as num?)?.toDouble() ?? 0;
    final barrio = '${cliente['barrio'] ?? ''}'.trim();
    final frecuencia = '${cliente['frecuencia'] ?? 'semanal'}';
    final dia = '${cliente['dia_cobro'] ?? ''}';
    final atrasada = cuota != null && cuota['atrasada'] == true;
    final pagadoHoy = cliente['pagado_hoy'] == true;

    final horario = frecuencia.toLowerCase() == 'semanal'
        ? '${_capitalizar(dia)} · Semanal'
        : 'Cobro ${_capitalizar(frecuencia)}';
    final extras = [
      if (barrio.isNotEmpty) barrio,
      horario,
      if (cuota == null) 'Cartulina terminada',
      if (atrasada) 'Vencida',
      if (pagadoHoy) 'Pagado hoy',
    ].join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: indice == 0
                      ? const Color(0xFF3B82F6)
                      : const Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${indice + 1}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: indice == 0
                        ? Colors.white
                        : const Color(0xFF334155),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${cliente['nombres']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      extras,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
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
                    formatoMonto(deuda),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: deuda > 0
                          ? const Color(0xFF0F172A)
                          : const Color(0xFF2E7D32),
                    ),
                  ),
                  Text(
                    cuota != null
                        ? 'Cuota ${formatoMonto(valorCuota)}'
                        : 'Sin saldo',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.drag_indicator,
                size: 20,
                color: Color(0xFFCBD5E1),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Filtro desplegable con forma de píldora (como el mockup).
class _PastillaFiltro extends StatelessWidget {
  final IconData icono;
  final String etiqueta;
  final List<DropdownMenuItem<dynamic>> items;
  final dynamic valor;
  final ValueChanged<dynamic> onChanged;

  const _PastillaFiltro({
    required this.icono,
    required this.etiqueta,
    required this.items,
    required this.valor,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.borde),
      ),
      child: Row(
        children: [
          Icon(icono, size: 17, color: AppColors.header),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<dynamic>(
                value: valor,
                isExpanded: true,
                isDense: true,
                borderRadius: BorderRadius.circular(16),
                icon: const Icon(Icons.expand_more, size: 20),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.texto,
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
}
