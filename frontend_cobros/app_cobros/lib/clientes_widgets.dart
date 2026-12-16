import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'theme.dart';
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
  String _ruta = '';
  String _frecuencia = 'todas';
  String _busqueda = '';
  bool _arrastrando = false;

  static const _dias = [
    'Todos',
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final respEstado = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro'),
      );
      final respRutas = await apiGet(Uri.parse('$apiBaseUrl/api/rutas'));
      if (!mounted) return;

      var rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
      final estado = respEstado.statusCode == 200
          ? jsonDecode(respEstado.body)
          : {'puede_cobrar': true};

      if (widget.rutaInicial != null && widget.rutaInicial!.isNotEmpty) {
        _ruta = widget.rutaInicial!;
      } else if (_ruta.isEmpty) {
        final abiertas = rutas.where((r) => r['abierta'] == true).toList();
        if (abiertas.isNotEmpty) _ruta = abiertas.first['clave'];
      }

      final params = <String, String>{
        if (_ruta.isNotEmpty) 'ruta': _ruta,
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
        _clientes = resp.statusCode == 200 ? jsonDecode(resp.body) : [];
        _puedeCobrar = estado['puede_cobrar'] != false;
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
        'No tienes una ruta abierta hoy. Pide al administrador que abra tu ruta.',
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
      text: valorCuota > 0
          ? valorCuota.toStringAsFixed(0)
          : pendiente.toStringAsFixed(0),
    );
    final cartulinaCtrl = TextEditingController(text: '0');
    final notaCtrl = TextEditingController();
    String tipo = 'cuota';

    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('Cobrar a ${cliente['nombres']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Saldo pendiente: ${formatoMonto(pendiente)} · Cuota: ${formatoMonto(valorCuota)}',
                style: const TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _SelectorTipo(
                      etiqueta: 'Cuota',
                      seleccionado: tipo == 'cuota',
                      onTap: () => setState(() {
                        tipo = 'cuota';
                        valorCtrl.text = valorCuota.toStringAsFixed(0);
                      }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SelectorTipo(
                      etiqueta: 'Liquidar',
                      seleccionado: tipo == 'liquidacion',
                      onTap: () => setState(() {
                        tipo = 'liquidacion';
                        valorCtrl.text = pendiente.toStringAsFixed(0);
                      }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: valorCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Valor a cobrar',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cartulinaCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Cartulina',
                  prefixIcon: Icon(Icons.receipt_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notaCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nota (opcional)',
                  hintText: 'Ej. Pago en efectivo o transferencia',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Volver'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Registrar cobro'),
            ),
          ],
        ),
      ),
    );

    if (guardar != true || !mounted) return;

    final valor = double.tryParse(
          valorCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''),
        ) ??
        0;
    final cartulina = double.tryParse(
          cartulinaCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''),
        ) ??
        0;
    if (valor <= 0) {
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
            child: const Row(
              children: [
                Icon(Icons.lock_clock, color: AppColors.rojo, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No tienes una ruta abierta hoy. Pide al administrador que abra tu ruta para poder cobrar.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF7F1D1D)),
                  ),
                ),
              ],
            ),
          ),
        _filtros(),
        const SizedBox(height: 12),
        _buscador(),
        const SizedBox(height: 12),
        if (_clientes.isEmpty)
          const EmptyState(
            icon: Icons.people_outline,
            title: 'Sin clientes',
            message: 'No hay clientes en esta ruta con los filtros elegidos.',
          )
        else
          ...List.generate(_clientes.length, (i) {
            final cliente = _clientes[i];
            return _TarjetaCliente(
              cliente: cliente,
              arrastrable: !_arrastrando,
              onCobrar: () => _cobrar(cliente),
              onAplazar: () => _aplazar(cliente),
              onSubir: i > 0 ? () => _intercambiar(i, i - 1) : null,
              onBajar: i < _clientes.length - 1
                  ? () => _intercambiar(i, i + 1)
                  : null,
              onArrastrarInicio: () => setState(() => _arrastrando = true),
              onArrastrarFin: () => setState(() => _arrastrando = false),
            );
          }),
      ],
    );
  }

  Widget _filtros() {
    final rutas = _rutas
        .where((r) => r['abierta'] == true || r['clave'] == _ruta)
        .toList();

    return Row(
      children: [
        Expanded(
          child: _PastillaFiltro(
            icono: Icons.event_outlined,
            etiqueta: _ruta.isEmpty ? 'Ruta' : _nombreRuta(_ruta),
            items: rutas
                .map(
                  (r) => DropdownMenuItem(
                    value: r['clave'],
                    child: Text(r['nombre']),
                  ),
                )
                .toList(),
            valor: _ruta.isEmpty ? null : _ruta,
            onChanged: (v) {
              setState(() => _ruta = v ?? '');
              _cargar();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _PastillaFiltro(
            icono: Icons.repeat,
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
              setState(() => _frecuencia = v ?? 'todas');
              _cargar();
            },
          ),
        ),
      ],
    );
  }

  String _nombreRuta(String clave) {
    for (final r in _rutas) {
      if (r['clave'] == clave) return '${r['nombre']}';
    }
    return clave;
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

class _TarjetaCliente extends StatelessWidget {
  final dynamic cliente;
  final bool arrastrable;
  final VoidCallback onCobrar;
  final VoidCallback onAplazar;
  final VoidCallback? onSubir;
  final VoidCallback? onBajar;
  final VoidCallback onArrastrarInicio;
  final VoidCallback onArrastrarFin;

  const _TarjetaCliente({
    required this.cliente,
    required this.arrastrable,
    required this.onCobrar,
    required this.onAplazar,
    required this.onArrastrarInicio,
    required this.onArrastrarFin,
    this.onSubir,
    this.onBajar,
  });

  @override
  Widget build(BuildContext context) {
    final deuda = (cliente['deuda_total'] ?? 0).toDouble();
    final cuota = cliente['proxima_cuota'];
    final direccion = [
      if ((cliente['direccion'] ?? '').toString().isNotEmpty)
        cliente['direccion'],
      if ((cliente['barrio'] ?? '').toString().isNotEmpty) cliente['barrio'],
    ].join(', ');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InitialsAvatar(name: cliente['nombres'] ?? '', radius: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${cliente['nombres']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    if (direccion.isNotEmpty)
                      Text(
                        direccion,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    Text(
                      'Céd. ${cliente['cedula'] ?? ''} · Tel. ${cliente['telefono'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatoMonto(deuda),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: deuda > 0 ? AppColors.rojo : const Color(0xFF2E7D32),
                    ),
                  ),
                  Text(
                    'Saldo',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (cuota != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.schedule, size: 14, color: Color(0xFF64748B)),
                const SizedBox(width: 4),
                Text(
                  'Cuota #${cuota['numero']} · Vence ${formatoFecha(cuota['vencimiento'])}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.verde,
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: onCobrar,
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: const Text('Cobrar'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    side: const BorderSide(color: Color(0xFFEF6C00)),
                    foregroundColor: const Color(0xFFEF6C00),
                  ),
                  onPressed: onAplazar,
                  icon: const Icon(Icons.event_repeat_outlined, size: 18),
                  label: const Text('Aplazar'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (arrastrable)
                TextButton.icon(
                  onPressed: onSubir,
                  icon: const Icon(Icons.keyboard_arrow_up, size: 18),
                  label: const Text('Subir', style: TextStyle(fontSize: 12)),
                ),
              if (arrastrable)
                TextButton.icon(
                  onPressed: onBajar,
                  icon: const Icon(Icons.keyboard_arrow_down, size: 18),
                  label: const Text('Bajar', style: TextStyle(fontSize: 12)),
                ),
              if (onSubir != null || onBajar != null)
                const Flexible(
                  child: Text(
                    'Arrastra para reordenar la ruta',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
                ),
            ],
          ),
        ],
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
