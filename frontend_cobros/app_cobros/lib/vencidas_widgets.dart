import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Pestaña "Cuotas Vencidas": cuotas atrasadas con acceso a WhatsApp.
///
/// Desde aquí se puede liquidar, extender (aplazar) o aplicar interés de mora
/// con plan de pagos.
class VencidasScreen extends StatefulWidget {
  final VoidCallback? onActualizado;

  const VencidasScreen({super.key, this.onActualizado});

  @override
  State<VencidasScreen> createState() => _VencidasScreenState();
}

class _VencidasScreenState extends State<VencidasScreen> {
  List<dynamic> _vencidas = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/alertas-cuotas-vencidas'),
      );
      if (!mounted) return;
      setState(() {
        _vencidas = resp.statusCode == 200 ? jsonDecode(resp.body) : [];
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

  String _linkWhatsApp(String telefono, String nombre, double saldo) {
    final limpio = telefono.replaceAll(RegExp(r'[^0-9]'), '');
    final completo = limpio.startsWith('57') ? limpio : '57$limpio';
    final mensaje =
        'Hola $nombre, te saludamos de Tu Cobro. Tienes una cuota pendiente de '
        '${formatoMonto(saldo)}. ¿Podrias revisarlo?';
    return 'https://wa.me/$completo?text=${Uri.encodeComponent(mensaje)}';
  }

  Future<void> _resolver(dynamic alerta) async {
    final cliente = alerta['cliente_nombre'] ?? '';
    final pendiente = (alerta['pendiente'] ?? 0).toDouble();

    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Resolver deuda de $cliente'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Cuota #${alerta['numero_cuota']} · Pendiente: ${formatoMonto(pendiente)}',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 16),
            _OpcionResolver(
              icono: Icons.payments_outlined,
              titulo: 'Liquidar',
              subtitulo: 'Saldar todo el préstamo',
              onTap: () => Navigator.pop(ctx, 'liquidar'),
            ),
            _OpcionResolver(
              icono: Icons.event_repeat_outlined,
              titulo: 'Extender',
              subtitulo: 'Aplazar 7 días',
              onTap: () => Navigator.pop(ctx, 'extender'),
            ),
            _OpcionResolver(
              icono: Icons.percent,
              titulo: 'Aplicar interés',
              subtitulo: 'Interés de mora con plan de pagos',
              onTap: () => Navigator.pop(ctx, 'interes'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Volver'),
          ),
        ],
      ),
    );

    if (accion == null || !mounted) return;

    if (accion == 'interes') {
      final ok = await mostrarDialogoInteresMora(
        context,
        prestamoId: alerta['prestamo_id'] as int,
        clienteNombre: cliente,
        diaSugerido: alerta['cliente_dia_cobro'] ?? 'lunes',
        frecuenciaSugerida: alerta['frecuencia'] ?? 'semanal',
      );
      if (ok) {
        _aviso('Interés aplicado y plan de pagos actualizado');
        _cargar();
        widget.onActualizado?.call();
      }
      return;
    }

    try {
      final resp = accion == 'liquidar'
          // Liquidar: salda todo el préstamo con un solo cobro.
          ? await apiPost(
              Uri.parse('$apiBaseUrl/api/cobros/registrar-pago'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'cuota_id': alerta['cuota_id'],
                'cantidad_pagada': pendiente,
                'tipo': 'liquidacion',
              }),
            )
          // Extender: mueve el vencimiento 7 días (sin cobrar).
          : await apiPost(
              Uri.parse(
                '$apiBaseUrl/api/cobros/gestionar-cuota?cuota_id=${alerta['cuota_id']}&accion=aplazar',
              ),
            );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _aviso(
          accion == 'liquidar'
              ? 'Cuota liquidada: $cliente quedó al día'
              : 'Cuota de $cliente aplazada 7 días',
        );
        _cargar();
        widget.onActualizado?.call();
      } else {
        final error = jsonDecode(resp.body);
        _aviso(error['detail'] ?? 'No se pudo resolver', error: true);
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

    final total = _vencidas.fold<double>(
      0,
      (sum, a) => sum + ((a['pendiente'] ?? 0).toDouble()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borde),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Cuotas vencidas',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              Text(
                '${_vencidas.length} · ${formatoMonto(total)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.rojo,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_vencidas.isEmpty)
          const EmptyState(
            icon: Icons.check_circle_outline,
            title: 'Todo al día',
            message: 'No hay cuotas vencidas por revisar.',
          )
        else
          ..._vencidas.map((alerta) {
            final cliente = '${alerta['cliente_nombre']}';
            final pendiente = (alerta['pendiente'] ?? 0).toDouble();
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          cliente,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      Text(
                        formatoMonto(pendiente),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.rojo,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Cuota #${alerta['numero_cuota']} · Vencida hace ${alerta['dias_atrasados']} días',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.verde,
                            minimumSize: const Size(0, 44),
                          ),
                          onPressed: () => _resolver(alerta),
                          icon: const Icon(Icons.published_with_changes, size: 18),
                          label: const Text('Resolver'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Enviar WhatsApp',
                        icon: const Icon(
                          Icons.chat_outlined,
                          color: Color(0xFF25D366),
                        ),
                        onPressed: () {
                          final url = _linkWhatsApp(
                            '${alerta['cliente_telefono'] ?? ''}',
                            cliente,
                            pendiente,
                          );
                          _abrirWhatsApp(url);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  void _abrirWhatsApp(String url) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('WhatsApp: $url')),
    );
  }
}

class _OpcionResolver extends StatelessWidget {
  final IconData icono;
  final String titulo;
  final String subtitulo;
  final VoidCallback onTap;

  const _OpcionResolver({
    required this.icono,
    required this.titulo,
    required this.subtitulo,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.borde),
        ),
        child: Row(
          children: [
            Icon(icono, size: 20, color: AppColors.header),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titulo,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    subtitulo,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}
