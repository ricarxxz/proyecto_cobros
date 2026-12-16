import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'theme.dart';
import 'tiempo.dart';
import 'widgets.dart';

/// Pestaña "Resumen del Día": una tarjeta por ruta abierta con su cuadre y el
/// historial de cierres.
class ResumenScreen extends StatefulWidget {
  final VoidCallback? onActualizado;

  const ResumenScreen({super.key, this.onActualizado});

  @override
  State<ResumenScreen> createState() => _ResumenScreenState();
}

class _ResumenScreenState extends State<ResumenScreen> {
  List<dynamic> _rutas = [];
  List<dynamic> _cierres = [];
  bool _cargando = true;
  int? _cierreExpandidoId;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final respRutas = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas?fecha=${fechaIsoColombia()}'),
      );
      final respCierres = await apiGet(
        Uri.parse('$apiBaseUrl/api/cierre-dia/historial'),
      );
      if (!mounted) return;
      setState(() {
        _rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
        _cierres = respCierres.statusCode == 200 ? jsonDecode(respCierres.body) : [];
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
                  label: 'Concepto',
                  hint: 'Ej. Tanqueo moto, almuerzo ruta...',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valorCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: const [MilesInputFormatter()],
                decoration: remixInput(
                  label: 'Valor',
                  hint: 'Ej. 20.000',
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gasto registrado'),
            backgroundColor: AppColors.verde,
          ),
        );
        _cargar();
        widget.onActualizado?.call();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de conexión: $e')),
        );
      }
    }
  }

  Future<void> _eliminarGasto(int gastoId) async {
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/gastos/$gastoId/eliminar'),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gasto eliminado'),
            backgroundColor: AppColors.verde,
          ),
        );
        _cargar();
        widget.onActualizado?.call();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de conexión: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final abiertas = _rutas.where((r) => r['abierta'] == true).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RemixCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          radius: 16,
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Fecha: ${fechaLargaColombia()}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.texto,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Resumen del día por ruta',
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                '${abiertas.length} ${abiertas.length == 1 ? 'cobro abierto' : 'cobros abiertos'}',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (abiertas.isEmpty)
          const EmptyState(
            icon: Icons.point_of_sale_outlined,
            title: 'No hay cobros abiertos',
            message:
                'Abre o cierra rutas desde el menú lateral en "Rutas: Abrir y Cerrar".',
          )
        else
          ...abiertas.map(_tarjetaRuta),
        const SizedBox(height: 8),
        Text(
          'Cierres anteriores',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        if (_cierres.isEmpty)
          const Text(
            'Todavía no hay cierres registrados.',
            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          )
        else
          ..._cierres.map((c) {
            final cid = c['id'] as int?;
            final expandido = cid != null && _cierreExpandidoId == cid;
            final nota = '${c['nota'] ?? ''}'.trim();
            final baseTotal = (c['base_total'] as num?)?.toDouble() ?? 0;
            final cuotasTotal = (c['total_cuotas_pagadas'] as num?)?.toDouble() ?? 0;
            final cartulinasTotal = (c['total_cartulinas'] as num?)?.toDouble() ?? 0;
            final prestamosTotal = (c['prestamos_total'] as num?)?.toDouble() ?? 0;
            final gastosTotal = (c['total_gastos'] as num?)?.toDouble() ?? 0;
            final saldoNeto = (c['saldo_neto'] as num?)?.toDouble() ?? 0;
            final baseFinal = (c['base_final'] as num?)?.toDouble() ??
                (baseTotal + cuotasTotal + cartulinasTotal - prestamosTotal - gastosTotal);
            return RemixCard(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              radius: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: () => setState(() {
                      _cierreExpandidoId = expandido ? null : cid;
                    }),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: Color(0xFF059669),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${c['ruta'] ?? 'General'} · ${fechaColombia(c['fecha_cierre'])}',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                'Base ${formatoMonto(baseTotal)} → ${formatoMonto(baseFinal)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          formatoMonto(saldoNeto),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2E7D32),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          expandido ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                          color: const Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ),
                  if (expandido) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: RemixColors.borde),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _fila('Base inicial (manual)', formatoMonto(baseTotal)),
                          _fila(
                            'Prestado en el día',
                            formatoMonto(prestamosTotal),
                            color: const Color(0xFF8E24AA),
                          ),
                          _fila('Cuotas cobradas', formatoMonto(cuotasTotal)),
                          _fila('Cartulinas', formatoMonto(cartulinasTotal)),
                          _fila(
                            'Total gastos',
                            '-${formatoMonto(gastosTotal)}',
                            color: AppColors.rojo,
                          ),
                          const Divider(height: 14),
                          _fila(
                            'Saldo neto del cobro',
                            formatoMonto(saldoNeto),
                            negrita: true,
                          ),
                          _fila(
                            'Total de base',
                            formatoMonto(baseFinal),
                            color: const Color(0xFF1E3A8A),
                            negrita: true,
                          ),
                          if (nota.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Observación: $nota',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _tarjetaRuta(dynamic ruta) {
    final t = (ruta['totales'] ?? {}) as Map<String, dynamic>;
    return RemixCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      radius: 16,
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
                : 'Abierto ${fechaHoraColombia(ruta['abierta_at'])}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 12),
          _fila('Plata en base', formatoMonto(t['base_inicial'])),
          _fila(
            'Prestado en el día',
            '-${formatoMonto(t['prestamos_total'])}',
            color: AppColors.ambar,
          ),
          _fila('Cuotas cobradas', formatoMonto(t['cuotas_total'])),
          _fila('Cartulina', formatoMonto(t['cartulinas_total'])),
          const Divider(height: 18),
          _fila(
            'Total Ingresos',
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
                  backgroundColor: RemixColors.gastos,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 42),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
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
            const Text(
              'Sin gastos registrados.',
              style: TextStyle(fontSize: 12, color: RemixColors.textoSuave),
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
          const SizedBox(height: 8),
          _fila(
            'Total de gastos',
            '-${formatoMonto(t['gastos_total'])}',
            color: AppColors.rojo,
            negrita: true,
          ),
          const SizedBox(height: 12),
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
                  child: Text(
                    'Saldo Neto:',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Text(
                  formatoMonto(t['saldo_neto']),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fila(String etiqueta, String valor, {Color? color, bool negrita = false}) {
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
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569)),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            valor,
            style: TextStyle(
              fontSize: 14,
              fontWeight: negrita ? FontWeight.w700 : FontWeight.w600,
              color: color ?? AppColors.texto,
            ),
          ),
        ],
      ),
    );
  }
}
