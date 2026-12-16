import 'package:flutter/material.dart';

import 'dart:convert';
import 'dart:math' as math;

import 'api_client.dart';
import 'remix_ui.dart';
import 'widgets.dart';

/// Días de la semana en español, en el orden que usa la app.
const List<String> diasSemana = [
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];

/// Frecuencias soportadas para los planes de pago.
const List<String> frecuenciasPago = ['semanal', 'quincenal', 'mensual'];

/// Formatea un monto con separador de miles.
String formatoMonto(dynamic valor) {
  final numero = (valor is num) ? valor.toDouble() : double.tryParse('$valor') ?? 0;
  final negativo = numero < 0;
  final absoluto = numero.abs();
  final texto = absoluto.toStringAsFixed(0);
  final buffer = StringBuffer();
  for (int i = 0; i < texto.length; i++) {
    if (i > 0 && (texto.length - i) % 3 == 0) buffer.write('.');
    buffer.write(texto[i]);
  }
  final resultado = '\$${buffer.toString()}';
  return negativo ? '-$resultado' : resultado;
}

/// Formatea una fecha ISO (o un DateTime) como dd/mm/aaaa.
String formatoFecha(dynamic valor) {
  if (valor == null) return '';
  DateTime? fecha;
  if (valor is DateTime) {
    fecha = valor;
  } else {
    fecha = DateTime.tryParse('$valor');
  }
  if (fecha == null) return '$valor';
  final mes = fecha.month.toString().padLeft(2, '0');
  final dia = fecha.day.toString().padLeft(2, '0');
  return '$dia/$mes/${fecha.year}';
}

/// Diálogo para aplicar interés de mora y replanificar el pago.
///
/// Devuelve `true` si el usuario confirmó y se aplicó el recálculo.
Future<bool> mostrarDialogoInteresMora(
  BuildContext context, {
  required int prestamoId,
  required String clienteNombre,
  double porcentajeSugerido = 20,
  int numeroCuotasSugerido = 2,
  String frecuenciaSugerida = 'semanal',
  String diaSugerido = 'lunes',
}) async {
  final porcentajeCtrl = TextEditingController(
    text: porcentajeSugerido.toStringAsFixed(0),
  );
  final cuotasCtrl = TextEditingController(
    text: numeroCuotasSugerido.toString(),
  );
  String frecuencia = frecuenciaSugerida;
  String dia = diaSugerido;
  bool cargando = false;
  Map<String, dynamic>? plan;

  final aplicar = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> simular() async {
          final porcentaje = double.tryParse(porcentajeCtrl.text.trim());
          final numCuotas = parseMilesTexto(cuotasCtrl.text).toInt();
          if (porcentaje == null || porcentaje < 0) {
            _aviso(ctx, 'Ingresa un porcentaje válido.');
            return;
          }
          if (numCuotas < 1) {
            _aviso(ctx, 'Ingresa al menos una cuota.');
            return;
          }
          setState(() => cargando = true);
          final resp = await apiPost(
            Uri.parse('$apiBaseUrl/api/cobros/simular-interes-mora'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'prestamo_id': prestamoId,
              'porcentaje': porcentaje,
              'numero_cuotas': numCuotas,
              'frecuencia': frecuencia,
              'dia_semana': dia,
            }),
          );
          if (!ctx.mounted) return;
          setState(() => cargando = false);
          if (resp.statusCode == 200) {
            final data = jsonDecode(resp.body);
            setState(() => plan = data['plan'] as Map<String, dynamic>);
          } else {
            _aviso(ctx, _detalleError(resp.body, 'No se pudo calcular el plan'));
          }
        }

        return AlertDialog(
          title: const Text('Aplicar interés de mora'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Se aplica el ${porcentajeCtrl.text}% sobre todo lo que '
                  'debe hasta el momento y se reemplaza el plan de pagos.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: porcentajeCtrl,
                        onChanged: (_) => setState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Interés %',
                          prefixIcon: Icon(Icons.percent),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: cuotasCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [MilesInputFormatter()],
                        decoration: const InputDecoration(
                          labelText: 'Nº de cuotas',
                          prefixIcon: Icon(Icons.numbers),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: frecuencia,
                  decoration: const InputDecoration(
                    labelText: 'Frecuencia',
                    prefixIcon: Icon(Icons.repeat),
                  ),
                  items: frecuenciasPago
                      .map(
                        (f) => DropdownMenuItem(
                          value: f,
                          child: Text(f[0].toUpperCase() + f.substring(1)),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      frecuencia = value;
                      plan = null;
                    });
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: diasSemana.contains(dia) ? dia : 'lunes',
                  decoration: const InputDecoration(
                    labelText: 'Día de cobro',
                    prefixIcon: Icon(Icons.calendar_today),
                  ),
                  items: diasSemana
                      .map((d) => DropdownMenuItem(value: d, child: Text(d)))
                      .toList(),
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() {
                      dia = value;
                      plan = null;
                    });
                  },
                ),
                const SizedBox(height: 16),
                if (cargando)
                  const Center(child: CircularProgressIndicator())
                else
                  OutlinedButton.icon(
                    onPressed: simular,
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('Calcular plan de pagos'),
                  ),
                if (plan != null) ...[
                  const SizedBox(height: 16),
                  _TarjetaPlan(plan: plan!),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: (plan == null || cargando)
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Aplicar'),
            ),
          ],
        );
      },
    ),
  );

  if (aplicar != true) {
    porcentajeCtrl.dispose();
    cuotasCtrl.dispose();
    return false;
  }

  final porcentaje = double.tryParse(porcentajeCtrl.text.trim()) ?? 0;
  final numCuotas = math.max(1, parseMilesTexto(cuotasCtrl.text).toInt());

  porcentajeCtrl.dispose();
  cuotasCtrl.dispose();

  try {
    final resp = await apiPost(
      Uri.parse('$apiBaseUrl/api/cobros/aplicar-interes-mora'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'prestamo_id': prestamoId,
        'porcentaje': porcentaje,
        'numero_cuotas': numCuotas,
        'frecuencia': frecuencia,
        'dia_semana': dia,
      }),
    );
    if (resp.statusCode == 200 && context.mounted) {
      final data = jsonDecode(resp.body);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(data['mensaje'] ?? 'Interés aplicado'),
          backgroundColor: Colors.green.shade600,
        ),
      );
      return true;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_detalleError(resp.body, 'No se pudo aplicar'))),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error de conexión: $e')));
    }
  }
  return false;
}

void _aviso(BuildContext context, String mensaje) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(mensaje), backgroundColor: Colors.red.shade700),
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

/// Vista previa del plan de pagos dentro del diálogo de interés.
class _TarjetaPlan extends StatelessWidget {
  final Map<String, dynamic> plan;

  const _TarjetaPlan({required this.plan});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cuotas = (plan['plan'] as List?) ?? [];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Debe ${formatoMonto(plan['deuda_actual'])} → '
            '${formatoMonto(plan['deuda_nueva'])}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'Interés aplicado: ${formatoMonto(plan['monto_interes'])} '
            '(${plan['porcentaje']}%)',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
          Text(
            'Reemplaza ${plan['cuotas_reemplazadas']} cuota(s) pendiente(s)',
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          ...cuotas.map((c) {
            final cuota = c as Map<String, dynamic>;
            return Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Cuota ${cuota['numero']} · ${formatoFecha(cuota['vencimiento'])}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  Text(
                    formatoMonto(cuota['valor']),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

/// Pantalla con el historial de préstamos de un cliente.
///
/// Desde aquí se entra al detalle de cada préstamo.
class ClienteHistorialScreen extends StatefulWidget {
  final int clienteId;
  final String clienteNombre;

  const ClienteHistorialScreen({
    super.key,
    required this.clienteId,
    required this.clienteNombre,
  });

  @override
  State<ClienteHistorialScreen> createState() => _ClienteHistorialScreenState();
}

class _ClienteHistorialScreenState extends State<ClienteHistorialScreen> {
  Map<String, dynamic>? _reporte;
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/reportes/cliente/${widget.clienteId}'),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        setState(() {
          _reporte = jsonDecode(resp.body) as Map<String, dynamic>;
          _error = null;
        });
      } else {
        setState(() => _error = 'No se pudo cargar el historial.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Error de conexión: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cliente = _reporte?['cliente'] as Map<String, dynamic>?;
    final resumen = _reporte?['resumen'] as Map<String, dynamic>?;
    final prestamos = (_reporte?['historial_prestamos'] as List?) ?? [];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.clienteNombre),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _cargar,
          ),
        ],
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? EmptyState(
              icon: Icons.error_outline,
              title: 'No se pudo cargar',
              message: _error,
              actionLabel: 'Reintentar',
              onAction: _cargar,
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (cliente != null) _CabeceraCliente(cliente: cliente),
                const SizedBox(height: 14),
                if (resumen != null)
                  Row(
                    children: [
                      Expanded(
                        child: _TarjetaResumen(
                          icono: Icons.payments_outlined,
                          titulo: 'Deuda total',
                          valor: formatoMonto(resumen['deuda_total']),
                          color: Colors.red.shade700,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _TarjetaResumen(
                          icono: Icons.receipt_long,
                          titulo: 'Préstamos',
                          valor:
                              '${resumen['prestamos_completos']}/${resumen['total_prestamos']}',
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _TarjetaResumen(
                          icono: Icons.warning_amber_rounded,
                          titulo: 'Atrasados',
                          valor: '${resumen['prestamos_atrasados']}',
                          color: Colors.orange.shade800,
                        ),
                      ),
                    ],
                  ),
                const SizedBox(height: 18),
                Text(
                  'Préstamos',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                if (prestamos.isEmpty)
                  const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Sin préstamos',
                    message: 'Este cliente todavía no tiene préstamos.',
                  )
                else
                  ...prestamos.map((p) {
                    final prestamo = p as Map<String, dynamic>;
                    return _TarjetaPrestamo(
                      prestamo: prestamo,
                      onTap: () async {
                        final detalle = await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PrestamoDetalleScreen(
                              prestamo: prestamo,
                              cliente: cliente ?? {'nombres': widget.clienteNombre},
                            ),
                          ),
                        );
                        if (detalle == true && mounted) {
                          _cargar();
                        }
                      },
                    );
                  }),
              ],
            ),
    );
  }
}

class _CabeceraCliente extends StatelessWidget {
  final Map<String, dynamic> cliente;

  const _CabeceraCliente({required this.cliente});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        InitialsAvatar(name: cliente['nombres'] ?? '', radius: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                cliente['nombres'] ?? '',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  MetaChip(
                    icon: Icons.badge_outlined,
                    label: 'Céd. ${cliente['cedula'] ?? ''}',
                  ),
                  MetaChip(
                    icon: Icons.phone_outlined,
                    label: '${cliente['telefono'] ?? ''}',
                  ),
                  MetaChip(
                    icon: Icons.event_outlined,
                    label: '${cliente['dia_cobro'] ?? ''}',
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TarjetaResumen extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String valor;
  final Color color;

  const _TarjetaResumen({
    required this.icono,
    required this.titulo,
    required this.valor,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.12)),
      ),
      child: Column(
        children: [
          Icon(icono, size: 18, color: color),
          const SizedBox(height: 4),
          Text(
            valor,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            titulo,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _TarjetaPrestamo extends StatelessWidget {
  final Map<String, dynamic> prestamo;
  final VoidCallback onTap;

  const _TarjetaPrestamo({required this.prestamo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pagado = prestamo['pagado'] == true;
    final atrasadas = (prestamo['cuotas_atrasadas'] ?? 0) as int;
    final progreso = (prestamo['progreso'] as num?)?.toDouble() ?? 0;
    final pendientes = (prestamo['cuotas_pendientes'] ?? 0) as int;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Préstamo #${prestamo['prestamo_id']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  _ChipEstado(
                    texto: pagado
                        ? 'Pagado'
                        : (atrasadas > 0 ? 'Atrasado' : 'Activo'),
                    color: pagado
                        ? Colors.green.shade700
                        : (atrasadas > 0
                              ? Colors.red.shade700
                              : scheme.primary),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _Dato(
                      label: 'Monto',
                      valor: formatoMonto(prestamo['monto_prestado']),
                    ),
                  ),
                  Expanded(
                    child: _Dato(
                      label: 'Deuda',
                      valor: formatoMonto(prestamo['deuda_restante']),
                      color: (prestamo['deuda_restante'] ?? 0) > 0
                          ? Colors.red.shade700
                          : null,
                    ),
                  ),
                  Expanded(
                    child: _Dato(
                      label: 'Cuotas',
                      valor:
                          '${prestamo['cuotas_pagadas']}/${prestamo['total_cuotas']}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progreso.clamp(0, 1),
                  minHeight: 6,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  MetaChip(
                    icon: Icons.calendar_today_outlined,
                    label: formatoFecha(prestamo['fecha_prestamo']),
                  ),
                  MetaChip(
                    icon: Icons.repeat,
                    label: '${prestamo['frecuencia'] ?? ''}',
                  ),
                  if (pendientes > 0)
                    MetaChip(
                      icon: Icons.pending_actions_outlined,
                      label: '$pendientes pendiente(s)',
                    ),
                  if (atrasadas > 0)
                    MetaChip(
                      icon: Icons.warning_amber_rounded,
                      label: '$atrasadas vencida(s)',
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Dato extends StatelessWidget {
  final String label;
  final String valor;
  final Color? color;

  const _Dato({required this.label, required this.valor, this.color});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          valor,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            color: color ?? scheme.onSurface,
          ),
        ),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ChipEstado extends StatelessWidget {
  final String texto;
  final Color color;

  const _ChipEstado({required this.texto, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        texto,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Detalle de un préstamo: sus cuotas, sus pagos y el historial de intereses.
class PrestamoDetalleScreen extends StatefulWidget {
  final Map<String, dynamic> prestamo;
  final Map<String, dynamic> cliente;

  const PrestamoDetalleScreen({
    super.key,
    required this.prestamo,
    required this.cliente,
  });

  @override
  State<PrestamoDetalleScreen> createState() => _PrestamoDetalleScreenState();
}

class _PrestamoDetalleScreenState extends State<PrestamoDetalleScreen> {
  late Map<String, dynamic> _prestamo = widget.prestamo;
  bool _procesando = false;

  Future<void> _aplicarInteres() async {
    setState(() => _procesando = true);
    final ok = await mostrarDialogoInteresMora(
      context,
      prestamoId: _prestamo['prestamo_id'] as int,
      clienteNombre: widget.cliente['nombres'] ?? 'el cliente',
      frecuenciaSugerida: _prestamo['frecuencia'] ?? 'semanal',
      diaSugerido: widget.cliente['dia_cobro'] ?? 'lunes',
      numeroCuotasSugerido:
          ((_prestamo['cuotas_pendientes'] ?? 2) as int).clamp(1, 12),
    );
    if (!mounted) return;
    setState(() => _procesando = false);
    if (!ok) return;

    // Se recarga el reporte para reflejar el nuevo plan de pagos.
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/reportes/cliente/${widget.cliente['id']}'),
      );
      if (!mounted || resp.statusCode != 200) return;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final historial = data['historial_prestamos'] as List;
      final id = _prestamo['prestamo_id'];
      for (final p in historial) {
        if ((p as Map<String, dynamic>)['prestamo_id'] == id) {
          setState(() => _prestamo = p);
          break;
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cuotas = (_prestamo['cuotas'] as List?) ?? [];
    final pagos = (_prestamo['pagos'] as List?) ?? [];
    final intereses = (_prestamo['intereses'] as List?) ?? [];
    final pendiente = (_prestamo['deuda_restante'] ?? 0) as num;

    return Scaffold(
      appBar: AppBar(
        title: Text('Préstamo #${_prestamo['prestamo_id']}'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _Dato(
                        label: 'Monto prestado',
                        valor: formatoMonto(_prestamo['monto_prestado']),
                      ),
                    ),
                    Expanded(
                      child: _Dato(
                        label: 'Deuda actual',
                        valor: formatoMonto(pendiente),
                        color: pendiente > 0 ? Colors.red.shade700 : null,
                      ),
                    ),
                    Expanded(
                      child: _Dato(
                        label: 'Interés',
                        valor: '${_prestamo['interes_porcentaje'] ?? 0}%',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    MetaChip(
                      icon: Icons.calendar_today_outlined,
                      label: 'Inicio ${formatoFecha(_prestamo['fecha_prestamo'])}',
                    ),
                    MetaChip(
                      icon: Icons.repeat,
                      label: '${_prestamo['frecuencia'] ?? ''}',
                    ),
                    if (_prestamo['fecha_finalizacion'] != null)
                      MetaChip(
                        icon: Icons.event_available_outlined,
                        label:
                            'Fin ${formatoFecha(_prestamo['fecha_finalizacion'])}',
                      ),
                    MetaChip(
                      icon: Icons.receipt_long_outlined,
                      label:
                          '${_prestamo['cuotas_pagadas']}/${_prestamo['total_cuotas']} cuotas',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (pendiente > 0)
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: _procesando ? null : _aplicarInteres,
                icon: _procesando
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.percent),
                label: const Text('Aplicar interés y replanificar'),
              ),
            ),
          const SizedBox(height: 18),
          _TituloSeccion(
            icono: Icons.list_alt_outlined,
            texto: 'Cuotas (${cuotas.length})',
          ),
          const SizedBox(height: 8),
          if (cuotas.isEmpty)
            const Text('Este préstamo no tiene cuotas.')
          else
            ...cuotas.map((c) {
              final cuota = c as Map<String, dynamic>;
              return _FilaCuota(cuota: cuota);
            }),
          const SizedBox(height: 18),
          _TituloSeccion(
            icono: Icons.payments_outlined,
            texto: 'Pagos (${pagos.length})',
          ),
          const SizedBox(height: 8),
          if (pagos.isEmpty)
            const Text('No hay pagos registrados.')
          else
            ...pagos.map((p) {
              final pago = p as Map<String, dynamic>;
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.check_circle_outline, size: 20),
                  title: Text(formatoMonto(pago['cantidad_pagada'])),
                  subtitle: Text('Cuota #${_numeroCuota(cuotas, pago['cuota_id'])}'),
                  trailing: Text(
                    formatoFecha(pago['fecha_pago']),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            }),
          if (intereses.isNotEmpty) ...[
            const SizedBox(height: 18),
            _TituloSeccion(
              icono: Icons.history,
              texto: 'Intereses aplicados (${intereses.length})',
            ),
            const SizedBox(height: 8),
            ...intereses.map((i) {
              final interes = i as Map<String, dynamic>;
              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.percent, size: 20),
                  title: Text(
                    '${interes['porcentaje']}% · ${formatoMonto(interes['monto_interes'])}',
                  ),
                  subtitle: Text(
                    '${interes['deuda_anterior'] != null ? formatoMonto(interes['deuda_anterior']) : ''} → '
                    '${interes['deuda_nueva'] != null ? formatoMonto(interes['deuda_nueva']) : ''} · '
                    '${interes['numero_cuotas']} cuota(s) ${interes['frecuencia']} '
                    'los ${interes['dia_semana']}',
                  ),
                  trailing: Text(
                    formatoFecha(interes['fecha_creacion']),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  int _numeroCuota(List cuotas, dynamic cuotaId) {
    for (final c in cuotas) {
      final cuota = c as Map<String, dynamic>;
      if (cuota['id'] == cuotaId) return cuota['numero'] ?? 0;
    }
    return 0;
  }
}

class _TituloSeccion extends StatelessWidget {
  final IconData icono;
  final String texto;

  const _TituloSeccion({required this.icono, required this.texto});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icono, size: 17, color: scheme.primary),
        const SizedBox(width: 6),
        Text(
          texto,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
      ],
    );
  }
}

class _FilaCuota extends StatelessWidget {
  final Map<String, dynamic> cuota;

  const _FilaCuota({required this.cuota});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pagada = cuota['pagada'] == true;
    final vencida = cuota['atrasada'] == true;
    final sustituida = (cuota['estado'] ?? 'vigente') == 'sustituida';

    Color color;
    String estado;
    if (sustituida) {
      color = scheme.onSurfaceVariant;
      estado = 'Reemplazada';
    } else if (pagada) {
      color = Colors.green.shade700;
      estado = 'Pagada';
    } else if (vencida) {
      color = Colors.red.shade700;
      estado = 'Vencida';
    } else {
      color = scheme.onSurface;
      estado = 'Pendiente';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Icon(
            sustituida
                ? Icons.swap_horiz
                : (pagada
                      ? Icons.check_circle
                      : (vencida
                            ? Icons.warning_amber_rounded
                            : Icons.schedule)),
            size: 19,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cuota #${cuota['numero']}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    decoration: sustituida || pagada
                        ? TextDecoration.lineThrough
                        : null,
                    color: sustituida ? scheme.onSurfaceVariant : color,
                  ),
                ),
                Text(
                  'Vence ${formatoFecha(cuota['vencimiento'])} · $estado',
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatoMonto(cuota['valor']),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                pagada
                    ? 'Pagado ${formatoMonto(cuota['valor_pagado'])}'
                    : 'Pendiente ${formatoMonto(cuota['pendiente'])}',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
      ),
    );
  }
}