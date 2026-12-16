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

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final respRutas = await apiGet(Uri.parse('$apiBaseUrl/api/rutas'));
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
    final valor = double.tryParse(
          valorCtrl.text.replaceAll(RegExp(r'[^0-9]'), ''),
        ) ??
        0;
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
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Fecha de hoy',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.texto,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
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
          ..._cierres.map(
            (c) => RemixCard(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(14),
              radius: 14,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c['ruta'] ?? 'General'} · ${fechaColombia(c['fecha_cierre'])}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          'Base ${formatoMonto(c['base_total'])} → ${formatoMonto(c['base_final'])}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatoMonto(c['saldo_neto']),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2E7D32),
                    ),
                  ),
                ],
              ),
            ),
          ),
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
                child: Text(
                  'Gastos (${ruta['nombre']})',
                  style: const TextStyle(fontWeight: FontWeight.w700),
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
                    'Total de base',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                Text(
                  formatoMonto(t['base_final']),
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
