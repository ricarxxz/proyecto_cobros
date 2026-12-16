import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'session.dart';
import 'theme.dart';
import 'widgets.dart';

/// Pestaña "Cuotas Vencidas": diseño idéntico a VencidasView del zip.
///
/// Incluye filtros por día y flujo (solo admin), tarjeta resumen en rojo,
/// tarjetas con días de mora, valor cuota, saldo pendiente, llamadas/WhatsApp
/// y botón "Gestionar vencimientos".
class VencidasScreen extends StatefulWidget {
  final VoidCallback? onActualizado;

  const VencidasScreen({super.key, this.onActualizado});

  @override
  State<VencidasScreen> createState() => _VencidasScreenState();
}

class _VencidasScreenState extends State<VencidasScreen> {
  List<dynamic> _vencidas = [];
  bool _cargando = true;
  String _diaFiltro = 'Todos';
  String _flujoFiltro = 'Todas';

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

  static const _flujosOpciones = [
    'Todas',
    'Diario',
    'Semanal',
    'Quincenal',
    'Mensual',
  ];

  bool get _esAdmin => SessionGlobal.rol == 'administrador';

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

  String _normalizar(String s) => s
      .trim()
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u');

  String _cap(String s) {
    final t = s.trim();
    if (t.isEmpty) return t;
    return '${t[0].toUpperCase()}${t.substring(1)}';
  }

  List<dynamic> get _filtradas {
    final lista = _vencidas.where((a) {
      if (!_esAdmin) return true;
      final freq = '${a['frecuencia'] ?? 'semanal'}'.toLowerCase();
      final dia = _normalizar('${a['cliente_dia_cobro'] ?? ''}');
      if (_diaFiltro != 'Todos') {
        if (freq != 'semanal' || dia != _normalizar(_diaFiltro)) return false;
      }
      if (_flujoFiltro != 'Todas') {
        if (freq != _flujoFiltro.toLowerCase()) return false;
      }
      return true;
    }).toList();
    lista.sort((a, b) {
      final da = (a['dias_atrasados'] as num?)?.toInt() ?? 0;
      final db = (b['dias_atrasados'] as num?)?.toInt() ?? 0;
      return db.compareTo(da);
    });
    return lista;
  }

  String get _resumenFiltro {
    if (!_esAdmin) return 'tu ruta asignada';
    if (_flujoFiltro == 'Diario' ||
        _flujoFiltro == 'Quincenal' ||
        _flujoFiltro == 'Mensual') {
      return 'Cobro $_flujoFiltro';
    }
    if (_diaFiltro != 'Todos') return '$_diaFiltro · Semanal';
    if (_flujoFiltro == 'Semanal') return 'Todos los días · Semanal';
    return 'Todos los cobros';
  }

  String _linkWhatsApp(String telefono, String nombre, double cuota, int dias, double saldo) {
    final limpio = telefono.replaceAll(RegExp(r'[^0-9]'), '');
    final completo = limpio.startsWith('57') ? limpio : '57$limpio';
    final mensaje =
        'Hola $nombre, te saludamos de Tu Cobro. Tienes una cuota pendiente de '
        '${formatoMonto(cuota)} con $dias días de atraso (saldo total ${formatoMonto(saldo)}). '
        '¿A qué hora podemos pasar?';
    return 'https://wa.me/$completo?text=${Uri.encodeComponent(mensaje)}';
  }

  Future<void> _resolver(dynamic alerta) async {
    final cliente = alerta['cliente_nombre'] ?? '';
    final pendiente = (alerta['pendiente'] ?? 0).toDouble();

    final accion = await showDialog<String>(
      context: context,
      barrierColor: const Color(0x881E293B),
      builder: (ctx) => RemixModalCard(
        title: 'Vencimiento — $cliente',
        subtitle:
            'Cuota #${alerta['numero_cuota']} · Pendiente: ${formatoMonto(pendiente)}',
        onClose: () => Navigator.pop(ctx),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _OpcionResolver(
              icono: Icons.percent,
              titulo: 'Aplicar interés y replanificar',
              subtitulo: 'Interés de mora con plan de pagos',
              onTap: () => Navigator.pop(ctx, 'interes'),
            ),
            _OpcionResolver(
              icono: Icons.event_repeat_outlined,
              titulo: 'Aplazar sin aumentar rédito',
              subtitulo: 'Aplazar 7 días',
              onTap: () => Navigator.pop(ctx, 'extender'),
            ),
            _OpcionResolver(
              icono: Icons.payments_outlined,
              titulo: 'Liquidar préstamo',
              subtitulo: 'Saldar todo el préstamo',
              onTap: () => Navigator.pop(ctx, 'liquidar'),
            ),
          ],
        ),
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
          ? await apiPost(
              Uri.parse('$apiBaseUrl/api/cobros/registrar-pago'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'cuota_id': alerta['cuota_id'],
                'cantidad_pagada': pendiente,
                'tipo': 'liquidacion',
              }),
            )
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

    final items = _filtradas;
    final total = items.fold<double>(
      0,
      (sum, a) => sum + ((a['pendiente'] ?? 0).toDouble()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_esAdmin) ...[
          Row(
            children: [
              Expanded(
                child: _FiltroPill(
                  icono: Icons.calendar_today_outlined,
                  valor: _diaFiltro,
                  opciones: _diasOpciones,
                  onChanged: (v) {
                    setState(() {
                      _diaFiltro = v;
                      if (v != 'Todos' &&
                          (_flujoFiltro == 'Diario' ||
                              _flujoFiltro == 'Quincenal' ||
                              _flujoFiltro == 'Mensual')) {
                        _flujoFiltro = 'Semanal';
                      }
                    });
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _FiltroPill(
                  icono: Icons.swap_horiz_rounded,
                  valor: _flujoFiltro,
                  opciones: _flujosOpciones,
                  onChanged: (v) {
                    setState(() {
                      _flujoFiltro = v;
                      if (v == 'Diario' || v == 'Quincenal' || v == 'Mensual') {
                        _diaFiltro = 'Todos';
                      }
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        RemixCard(
          padding: const EdgeInsets.all(16),
          radius: 18,
          borderColor: const Color(0xFFFECACA),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFDC2626),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cuotas Vencidas (${items.length})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 17,
                        color: RemixColors.texto,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$_resumenFiltro · Valor mínimo en mora: ${formatoMonto(total)}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: RemixColors.textoSuave,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          RemixCard(
            padding: const EdgeInsets.all(28),
            radius: 18,
            child: Column(
              children: [
                Text(
                  'Sin cuotas vencidas para ${_resumenFiltro.toLowerCase()}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: RemixColors.texto,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _esAdmin
                      ? 'Cambia el día o el tipo de cobro en los filtros de arriba para consultar otras rutas.'
                      : 'No hay clientes en mora en tu ruta asignada.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: RemixColors.textoSuave,
                  ),
                ),
              ],
            ),
          )
        else
          ...items.map((alerta) {
            final cliente = '${alerta['cliente_nombre'] ?? ''}';
            final tel = '${alerta['cliente_telefono'] ?? ''}';
            final dir = '${alerta['cliente_direccion'] ?? ''}'.trim();
            final barrio = '${alerta['cliente_barrio'] ?? ''}'.trim();
            final freq = '${alerta['frecuencia'] ?? 'semanal'}'.toLowerCase();
            final dia = '${alerta['cliente_dia_cobro'] ?? ''}';
            final scheduleLabel = freq == 'semanal'
                ? '${_cap(dia)} · Semanal'
                : 'Cobro ${_cap(freq)}';
            final ubicacion = [dir, barrio].where((e) => e.isNotEmpty).join(', ');
            final subtitulo = ubicacion.isNotEmpty
                ? '$ubicacion · $scheduleLabel'
                : scheduleLabel;
            final valorCuota = (alerta['valor'] ?? alerta['pendiente'] ?? 0).toDouble();
            final saldo = (alerta['deuda_restante'] ?? alerta['pendiente'] ?? 0).toDouble();
            final dias = (alerta['dias_atrasados'] as num?)?.toInt() ?? 0;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cliente,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                                color: RemixColors.texto,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitulo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: RemixColors.textoSuave,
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
                            '$dias días',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: Color(0xFFDC2626),
                            ),
                          ),
                          const Text(
                            'de mora',
                            style: TextStyle(
                              fontSize: 11,
                              color: RemixColors.textoSuave,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2).withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Valor cuota',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                formatoMonto(valorCuota),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: RemixColors.texto,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Saldo pendiente',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                formatoMonto(saldo),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: RemixColors.texto,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            side: const BorderSide(color: RemixColors.borde),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () {
                            if (tel.isEmpty) return;
                            Clipboard.setData(ClipboardData(text: tel));
                            _aviso('Teléfono $tel copiado');
                          },
                          child: const Icon(
                            Icons.phone_outlined,
                            size: 18,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            backgroundColor: const Color(0xFFECFDF5),
                            side: const BorderSide(color: Color(0xFFA7F3D0)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () {
                            final url = _linkWhatsApp(tel, cliente, valorCuota, dias, saldo);
                            Clipboard.setData(ClipboardData(text: url));
                            _aviso('Enlace de WhatsApp copiado');
                          },
                          child: const Icon(
                            Icons.chat_outlined,
                            size: 18,
                            color: Color(0xFF065F46),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _esAdmin
                            ? SizedBox(
                                height: 44,
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: const Color(0xFFEFF6FF),
                                    foregroundColor: const Color(0xFF1E3A8A),
                                    side: const BorderSide(color: Color(0xFFBFDBFE)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  onPressed: () => _resolver(alerta),
                                  icon: const Icon(Icons.event_note_outlined, size: 17),
                                  label: const Text(
                                    'Gestionar vencimientos',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              )
                            : const Text(
                                'Requiere administrador.',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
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
}

class _FiltroPill extends StatelessWidget {
  final IconData icono;
  final String valor;
  final List<String> opciones;
  final ValueChanged<String> onChanged;

  const _FiltroPill({
    required this.icono,
    required this.valor,
    required this.opciones,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.only(left: 12, right: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: RemixColors.borde),
      ),
      child: Row(
        children: [
          Icon(icono, size: 17, color: const Color(0xFF334155)),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: valor,
                isExpanded: true,
                isDense: true,
                borderRadius: BorderRadius.circular(16),
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: RemixColors.texto,
                ),
                items: opciones
                    .map((o) => DropdownMenuItem(value: o, child: Text(o)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) onChanged(v);
                },
              ),
            ),
          ),
        ],
      ),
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
