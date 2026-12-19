import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dart:convert';
import 'dart:math' as math;

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'theme.dart';
import 'tiempo.dart';
import 'widgets.dart';

String _capPalabra(String s) {
  final t = s.trim();
  if (t.isEmpty) return t;
  return '${t[0].toUpperCase()}${t.substring(1)}';
}

String _etiquetaHorario(String frecuencia, String dia) {
  final f = frecuencia.trim().toLowerCase();
  if (f == 'semanal') {
    final d = dia.trim().isEmpty ? 'Martes' : _capPalabra(dia);
    return '$d · Semanal';
  }
  return 'Cobro ${_capPalabra(f.isEmpty ? 'semanal' : f)}';
}

/// Modal zip-style "Nuevo Préstamo" para un cliente existente.
///
/// Verifica que haya una ruta abierta hoy antes de permitir generar el crédito.
Future<bool> mostrarModalNuevoPrestamo(
  BuildContext context, {
  required Map<String, dynamic> cliente,
}) async {
  final capitalCtrl = TextEditingController();
  final interesCtrl = TextEditingController(text: '20');
  final cuotasCtrl = TextEditingController(text: '10');
  final cartulinaCtrl = TextEditingController(text: '0');

  bool aplicarCartulina = true;
  bool cartulinaEditadaManual = false;
  bool guardando = false;
  bool verificandoRuta = true;
  bool tieneRutaAbierta = false;
  String? errorMsg;

  final frecuencia = '${cliente['frecuencia'] ?? 'semanal'}'.toLowerCase();
  final dia = '${cliente['dia_cobro'] ?? 'martes'}';
  final horario = _etiquetaHorario(frecuencia, dia);

  Future<void> revisarRuta(StateSetter setModalState) async {
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro?fecha=${fechaIsoColombia()}'),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        setModalState(() {
          tieneRutaAbierta =
              data['tiene_ruta_abierta'] == true || data['puede_cobrar'] == true;
          verificandoRuta = false;
        });
        return;
      }
    } catch (_) {}
    setModalState(() {
      tieneRutaAbierta = false;
      verificandoRuta = false;
    });
  }

  final creado = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x881E293B),
    builder: (ctx) {
      var inicioVerificacion = false;
      return StatefulBuilder(
        builder: (ctx, setModalState) {
          if (!inicioVerificacion) {
            inicioVerificacion = true;
            revisarRuta(setModalState);
          }

          final capital = parseMilesTexto(capitalCtrl.text);
          final interes = double.tryParse(interesCtrl.text.trim()) ?? 0;
          final cuotas = math.max(1, parseMilesTexto(cuotasCtrl.text).toInt());
          final totalPagar = (capital * (1 + interes / 100)).roundToDouble();
          final valorCuota = (totalPagar / cuotas).roundToDouble();
          final autoCartulina = capital > 0
              ? (((capital * 0.05) / 1000).ceil() * 1000).toDouble()
              : 0.0;
          if (aplicarCartulina && !cartulinaEditadaManual) {
            final textoAuto = formatearMilesTexto(autoCartulina.toStringAsFixed(0));
            if (cartulinaCtrl.text != textoAuto) {
              cartulinaCtrl.text = textoAuto;
            }
          }
          final cartulinaFinal = aplicarCartulina
              ? (cartulinaEditadaManual
                  ? parseMilesTexto(cartulinaCtrl.text)
                  : autoCartulina)
              : 0.0;
          final efectivoEntregar = math.max(0.0, capital - cartulinaFinal);

          return RemixModalCard(
            title: 'Nuevo Préstamo',
            subtitle: 'Calcula cuotas y registra el desembolso del día',
            onClose: () => Navigator.pop(ctx, false),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!verificandoRuta && !tieneRutaAbierta) ...[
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
                        Icon(
                          Icons.lock_clock,
                          size: 18,
                          color: Color(0xFFDC2626),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Debes abrir una ruta de cobro en "Rutas: Abrir y Cerrar" antes de generar un crédito o registrar cartulina.',
                            style: TextStyle(
                              fontSize: 12,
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
                if (errorMsg != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      errorMsg!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${cliente['nombres'] ?? ''}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: RemixColors.texto,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Cobro asignado: $horario',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: capitalCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [MilesInputFormatter()],
                  decoration: remixInput(
                    label: 'Capital prestado',
                    hint: 'Ej. 150.000',
                    icon: Icons.attach_money,
                  ),
                  onChanged: (_) => setModalState(() {}),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: interesCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: remixInput(
                          label: 'Interés (%)',
                          icon: Icons.percent,
                        ),
                        onChanged: (_) => setModalState(() {}),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: cuotasCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [MilesInputFormatter()],
                        decoration: remixInput(
                          label: 'Cuotas',
                          icon: Icons.numbers,
                        ),
                        onChanged: (_) => setModalState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: RemixColors.borde),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            '¿Aplicar descuento de cartulina?',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: RemixColors.texto,
                            ),
                          ),
                          Text(
                            formatoMonto(cartulinaFinal),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: RemixColors.texto,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      aplicarCartulina ? RemixColors.azul : Colors.white,
                                  foregroundColor:
                                      aplicarCartulina ? Colors.white : const Color(0xFF334155),
                                  elevation: 0,
                                  side: BorderSide(
                                    color: aplicarCartulina
                                        ? RemixColors.azul
                                        : RemixColors.borde,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => setModalState(() {
                                  aplicarCartulina = true;
                                }),
                                child: const Text('Sí'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      !aplicarCartulina ? RemixColors.texto : Colors.white,
                                  foregroundColor:
                                      !aplicarCartulina ? Colors.white : const Color(0xFF334155),
                                  elevation: 0,
                                  side: BorderSide(
                                    color: !aplicarCartulina
                                        ? RemixColors.texto
                                        : RemixColors.borde,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: () => setModalState(() {
                                  aplicarCartulina = false;
                                }),
                                child: const Text('No'),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (aplicarCartulina) ...[
                        const SizedBox(height: 10),
                        TextField(
                          controller: cartulinaCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: const [MilesInputFormatter()],
                          decoration: remixInput(
                            label: 'Valor cartulina (5% sugerido)',
                            icon: Icons.receipt_outlined,
                          ),
                          onChanged: (_) {
                            cartulinaEditadaManual = true;
                            setModalState(() {});
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFAF5FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE9D5FF)),
                  ),
                  child: Column(
                    children: [
                      _filaResumenMorado(
                        'Total a pagar (${interes.toStringAsFixed(0)}%):',
                        formatoMonto(totalPagar),
                      ),
                      _filaResumenMorado(
                        'Valor de cada cuota:',
                        formatoMonto(valorCuota),
                      ),
                      _filaResumenMorado(
                        'Cartulina descontada:',
                        aplicarCartulina
                            ? '-${formatoMonto(cartulinaFinal)}'
                            : '\$0 (no aplicada)',
                      ),
                      const Divider(height: 14, color: Color(0xFFE9D5FF)),
                      _filaResumenMorado(
                        'Efectivo a entregar al cliente:',
                        formatoMonto(efectivoEntregar),
                        negrita: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RemixColors.azul,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: (guardando || !tieneRutaAbierta || capital <= 0)
                        ? null
                        : () async {
                            setModalState(() {
                              guardando = true;
                              errorMsg = null;
                            });
                            try {
                              final resp = await apiPost(
                                Uri.parse('$apiBaseUrl/api/prestamos/crear'),
                                headers: {'Content-Type': 'application/json'},
                                body: jsonEncode({
                                  'cliente_id': cliente['id'],
                                  'monto_prestado': capital,
                                  'interes_porcentaje': interes,
                                  'numero_cuotas': cuotas,
                                  'frecuencia': frecuencia,
                                  'cobrar_cartulina': aplicarCartulina,
                                  if (aplicarCartulina)
                                    'valor_cartulina': cartulinaFinal,
                                }),
                              );
                              if (!ctx.mounted) return;
                              if (resp.statusCode == 200) {
                                Navigator.pop(ctx, true);
                              } else {
                                final err = jsonDecode(resp.body);
                                setModalState(() {
                                  guardando = false;
                                  errorMsg =
                                      err['detail'] ?? 'No se pudo crear el préstamo';
                                });
                              }
                            } catch (e) {
                              if (!ctx.mounted) return;
                              setModalState(() {
                                guardando = false;
                                errorMsg = 'Error de conexión: $e';
                              });
                            }
                          },
                    child: guardando
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Crear Préstamo'),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );

  capitalCtrl.dispose();
  interesCtrl.dispose();
  cuotasCtrl.dispose();
  cartulinaCtrl.dispose();

  return creado == true;
}

/// Modal zip-style "Renovar Crédito" cuando se saldó >= 80%.
Future<bool> mostrarModalRenovarCredito(
  BuildContext context, {
  required Map<String, dynamic> prestamo,
  required Map<String, dynamic> cliente,
}) async {
  final capitalAnterior = (prestamo['monto_prestado'] as num?)?.toDouble() ?? 0;
  final saldoPendiente = (prestamo['deuda_restante'] as num?)?.toDouble() ?? 0;
  final totalAnterior = (prestamo['total_deuda'] as num?)?.toDouble() ?? 0;
  final pct = totalAnterior > 0
      ? (((totalAnterior - saldoPendiente) / totalAnterior) * 100)
          .round()
          .clamp(0, 100)
      : 100;

  final capitalCtrl = TextEditingController(
    text: formatearMilesTexto(capitalAnterior.toStringAsFixed(0)),
  );
  final interesCtrl = TextEditingController(
    text: '${(prestamo['interes_porcentaje'] as num?)?.toInt() ?? 20}',
  );
  final cuotasCtrl = TextEditingController(
    text: formatearMilesTexto('${prestamo['total_cuotas'] ?? 10}'),
  );
  final cartulinaCtrl = TextEditingController(text: '0');

  bool mismoValor = true;
  bool aplicarCartulina = true;
  bool cartulinaEditadaManual = false;
  bool guardando = false;
  bool verificandoRuta = true;
  bool tieneRutaAbierta = false;
  String? errorMsg;

  final frecuencia = '${prestamo['frecuencia'] ?? cliente['frecuencia'] ?? 'semanal'}'.toLowerCase();

  Future<void> revisarRuta(StateSetter setModalState) async {
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas/estado-cobro?fecha=${fechaIsoColombia()}'),
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        setModalState(() {
          tieneRutaAbierta =
              data['tiene_ruta_abierta'] == true || data['puede_cobrar'] == true;
          verificandoRuta = false;
        });
        return;
      }
    } catch (_) {}
    setModalState(() {
      tieneRutaAbierta = false;
      verificandoRuta = false;
    });
  }

  final renovado = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x881E293B),
    builder: (ctx) {
      var inicio = false;
      return StatefulBuilder(
        builder: (ctx, setModalState) {
          if (!inicio) {
            inicio = true;
            revisarRuta(setModalState);
          }

          final capital = parseMilesTexto(capitalCtrl.text);
          final interes = double.tryParse(interesCtrl.text.trim()) ?? 0;
          final cuotas = math.max(1, parseMilesTexto(cuotasCtrl.text).toInt());
          final totalNuevo = (capital * (1 + interes / 100)).roundToDouble();
          final valorCuota = (totalNuevo / cuotas).roundToDouble();
          final autoCartulina = capital > 0
              ? (((capital * 0.05) / 1000).ceil() * 1000).toDouble()
              : 0.0;
          if (aplicarCartulina && !cartulinaEditadaManual) {
            final textoAuto = formatearMilesTexto(autoCartulina.toStringAsFixed(0));
            if (cartulinaCtrl.text != textoAuto) {
              cartulinaCtrl.text = textoAuto;
            }
          }
          final cartulinaFinal = aplicarCartulina
              ? (cartulinaEditadaManual
                  ? parseMilesTexto(cartulinaCtrl.text)
                  : autoCartulina)
              : 0.0;
          final efectivo = capital - cartulinaFinal - saldoPendiente;

          return RemixModalCard(
            title: 'Renovar Crédito — ${cliente['nombres'] ?? ''}',
            subtitle: saldoPendiente <= 0
                ? 'Cartulina terminada (100% pagada)'
                : '$pct% saldado · Saldo anterior: ${formatoMonto(saldoPendiente)}',
            onClose: () => Navigator.pop(ctx, false),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!verificandoRuta && !tieneRutaAbierta) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: const Text(
                      'Debes abrir una ruta de cobro en "Rutas: Abrir y Cerrar" antes de renovar el crédito.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (errorMsg != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      errorMsg!,
                      style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                mismoValor ? RemixColors.azul : Colors.white,
                            foregroundColor:
                                mismoValor ? Colors.white : const Color(0xFF334155),
                            elevation: 0,
                            side: BorderSide(
                              color: mismoValor ? RemixColors.azul : RemixColors.borde,
                            ),
                          ),
                          onPressed: () => setModalState(() {
                            mismoValor = true;
                            capitalCtrl.text = formatearMilesTexto(
                              capitalAnterior.toStringAsFixed(0),
                            );
                          }),
                          child: Text(
                            'Mismo (${formatoMonto(capitalAnterior)})',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                !mismoValor ? RemixColors.azul : Colors.white,
                            foregroundColor:
                                !mismoValor ? Colors.white : const Color(0xFF334155),
                            elevation: 0,
                            side: BorderSide(
                              color: !mismoValor ? RemixColors.azul : RemixColors.borde,
                            ),
                          ),
                          onPressed: () => setModalState(() => mismoValor = false),
                          child: const Text(
                            'Otro valor',
                            style: TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: capitalCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [MilesInputFormatter()],
                  decoration: remixInput(label: 'Nuevo capital'),
                  onChanged: (v) {
                    mismoValor = parseMilesTexto(v) == capitalAnterior;
                    setModalState(() {});
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: interesCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: remixInput(label: 'Interés (%)'),
                        onChanged: (_) => setModalState(() {}),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: cuotasCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [MilesInputFormatter()],
                        decoration: remixInput(label: 'Cuotas'),
                        onChanged: (_) => setModalState(() {}),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Aplicar cartulina (5%)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(formatoMonto(cartulinaFinal)),
                  value: aplicarCartulina,
                  onChanged: (v) => setModalState(() => aplicarCartulina = v),
                ),
                if (aplicarCartulina) ...[
                  TextField(
                    controller: cartulinaCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [MilesInputFormatter()],
                    decoration: remixInput(
                      label: 'Valor cartulina',
                      icon: Icons.receipt_outlined,
                    ),
                    onChanged: (_) {
                      cartulinaEditadaManual = true;
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFAF5FF),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE9D5FF)),
                  ),
                  child: Column(
                    children: [
                      _filaResumenMorado('Total nuevo crédito:', formatoMonto(totalNuevo)),
                      _filaResumenMorado('Valor cuota:', formatoMonto(valorCuota)),
                      _filaResumenMorado('Cartulina:', '-${formatoMonto(cartulinaFinal)}'),
                      if (saldoPendiente > 0)
                        _filaResumenMorado(
                          'Saldo anterior:',
                          '-${formatoMonto(saldoPendiente)}',
                        ),
                      const Divider(height: 12, color: Color(0xFFE9D5FF)),
                      _filaResumenMorado(
                        'Efectivo a entregar:',
                        formatoMonto(math.max(0.0, efectivo)),
                        negrita: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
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
                    onPressed: (guardando || !tieneRutaAbierta || capital <= 0)
                        ? null
                        : () async {
                            setModalState(() {
                              guardando = true;
                              errorMsg = null;
                            });
                            try {
                              final resp = await apiPost(
                                Uri.parse('$apiBaseUrl/api/prestamos/renovar'),
                                headers: {'Content-Type': 'application/json'},
                                body: jsonEncode({
                                  'cliente_id': cliente['id'],
                                  'monto_prestado': capital,
                                  'interes_porcentaje': interes,
                                  'numero_cuotas': cuotas,
                                  'frecuencia': frecuencia,
                                  'cobrar_cartulina': aplicarCartulina,
                                  if (aplicarCartulina)
                                    'valor_cartulina': cartulinaFinal,
                                }),
                              );
                              if (!ctx.mounted) return;
                              if (resp.statusCode == 200) {
                                Navigator.pop(ctx, true);
                              } else {
                                final err = jsonDecode(resp.body);
                                setModalState(() {
                                  guardando = false;
                                  errorMsg = err['detail'] ?? 'No se pudo renovar';
                                });
                              }
                            } catch (e) {
                              if (!ctx.mounted) return;
                              setModalState(() {
                                guardando = false;
                                errorMsg = 'Error de conexión: $e';
                              });
                            }
                          },
                    child: guardando
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Confirmar renovación'),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );

  capitalCtrl.dispose();
  interesCtrl.dispose();
  cuotasCtrl.dispose();
  cartulinaCtrl.dispose();

  return renovado == true;
}

Widget _filaResumenMorado(String label, String value, {bool negrita = false}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: negrita ? FontWeight.w700 : FontWeight.w500,
            color: const Color(0xFF581C87),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF3B0764),
          ),
        ),
      ],
    ),
  );
}

/// Sección "Administrar Clientes" (solo admin), con diseño idéntico al zip.
///
/// Lista con buscador y filtros (Día + Flujo), detalle completo inline con
/// historial de préstamos (incluye botón "Nuevo préstamo"), historial de pagos
/// y pestaña "Editar datos y celular".
class AdministrarClientesScreen extends StatefulWidget {
  const AdministrarClientesScreen({super.key});

  @override
  State<AdministrarClientesScreen> createState() =>
      _AdministrarClientesScreenState();
}

class _AdministrarClientesScreenState extends State<AdministrarClientesScreen> {
  List<dynamic> _clientes = [];
  bool _cargando = true;
  String _busqueda = '';
  String _diaFiltro = 'Todos';
  String _flujoFiltro = 'Todas';

  int? _clienteSeleccionadoId;
  String _detalleTab = 'historial'; // 'historial' | 'editar'
  bool _cargandoDetalle = false;
  Map<String, dynamic>? _reporteDetalle;
  String _prestamoFiltroId = 'todos';

  // Controladores del formulario "Editar datos y celular"
  final _editNombreCtrl = TextEditingController();
  final _editCedulaCtrl = TextEditingController();
  final _editTelefonoCtrl = TextEditingController();
  final _editDireccionCtrl = TextEditingController();
  final _editBarrioCtrl = TextEditingController();
  final _editNotasCtrl = TextEditingController();
  String _editFrecuencia = 'semanal';
  String _editDia = 'martes';
  bool _guardandoEdit = false;

  static const _diasFiltroOpciones = [
    'Todos',
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];

  static const _flujosFiltroOpciones = [
    'Todas',
    'Diario',
    'Semanal',
    'Quincenal',
    'Mensual',
  ];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _editNombreCtrl.dispose();
    _editCedulaCtrl.dispose();
    _editTelefonoCtrl.dispose();
    _editDireccionCtrl.dispose();
    _editBarrioCtrl.dispose();
    _editNotasCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/listar-clientes'),
      );
      if (!mounted) return;
      setState(() {
        _clientes = resp.statusCode == 200 ? jsonDecode(resp.body) : [];
      });
    } catch (e) {
      if (mounted) _aviso('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _abrirDetalle(dynamic cliente, {String tabInicial = 'historial'}) async {
    final id = cliente['id'] as int;
    setState(() {
      _clienteSeleccionadoId = id;
      _detalleTab = tabInicial;
      _cargandoDetalle = true;
      _prestamoFiltroId = 'todos';
    });
    await _cargarDetalle(id);
  }

  Future<void> _cargarDetalle(int clienteId) async {
    setState(() => _cargandoDetalle = true);
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/reportes/cliente/$clienteId'),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final c = (data['cliente'] as Map<String, dynamic>?) ?? {};
        _sincronizarFormularioEdit(c);
        setState(() {
          _reporteDetalle = data;
          _cargandoDetalle = false;
        });
      } else {
        setState(() => _cargandoDetalle = false);
        _aviso('No se pudo cargar el detalle del cliente', error: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _cargandoDetalle = false);
        _aviso('Error de conexión: $e', error: true);
      }
    }
  }

  void _sincronizarFormularioEdit(Map<String, dynamic> c) {
    _editNombreCtrl.text = '${c['nombres'] ?? ''}';
    final ced = '${c['cedula'] ?? ''}';
    _editCedulaCtrl.text = ced == 'Sin cédula' ? '' : ced;
    _editTelefonoCtrl.text = '${c['telefono'] ?? ''}';
    final dir = '${c['direccion'] ?? ''}';
    _editDireccionCtrl.text = dir == 'Dirección pendiente' ? '' : dir;
    _editBarrioCtrl.text = '${c['barrio'] ?? ''}';
    _editNotasCtrl.text = '${c['notas'] ?? ''}';
    final f = '${c['frecuencia'] ?? 'semanal'}'.toLowerCase();
    _editFrecuencia =
        ['diario', 'semanal', 'quincenal', 'mensual'].contains(f) ? f : 'semanal';
    final d = _normalizarDiaClave('${c['dia_cobro'] ?? 'martes'}');
    _editDia = [
      'lunes',
      'martes',
      'miercoles',
      'jueves',
      'viernes',
      'sabado',
      'domingo',
    ].contains(d)
        ? d
        : 'martes';
  }

  String _normalizarDiaClave(String dia) {
    return dia
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u');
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

  Future<void> _guardarEdicion() async {
    if (_clienteSeleccionadoId == null) return;
    final nombre = _editNombreCtrl.text.trim();
    final tel = _editTelefonoCtrl.text.trim();
    if (nombre.isEmpty || tel.isEmpty) {
      _aviso('Nombre y celular son obligatorios', error: true);
      return;
    }

    setState(() => _guardandoEdit = true);
    try {
      final resp = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/editar-cliente?cliente_id=$_clienteSeleccionadoId',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': nombre,
          'cedula': _editCedulaCtrl.text.trim(),
          'telefono': tel,
          'frecuencia': _editFrecuencia,
          'dia_cobro': _editDia,
          'direccion': _editDireccionCtrl.text.trim(),
          'barrio': _editBarrioCtrl.text.trim(),
          'notas': _editNotasCtrl.text.trim(),
        }),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _aviso('Datos de $nombre actualizados');
        setState(() => _detalleTab = 'historial');
        await _cargarDetalle(_clienteSeleccionadoId!);
        _cargar();
      } else {
        final err = jsonDecode(resp.body);
        _aviso(err['detail'] ?? 'No se pudo actualizar', error: true);
      }
    } catch (e) {
      _aviso('Error de conexión: $e', error: true);
    } finally {
      if (mounted) setState(() => _guardandoEdit = false);
    }
  }

  List<dynamic> get _clientesFiltrados {
    return _clientes.where((c) {
      final freq = '${c['frecuencia'] ?? 'semanal'}'.toLowerCase();
      final dia = _normalizarDiaClave('${c['dia_cobro'] ?? ''}');

      if (_diaFiltro != 'Todos') {
        final diaObjetivo = _normalizarDiaClave(_diaFiltro);
        if (freq != 'semanal' || dia != diaObjetivo) return false;
      }

      if (_flujoFiltro != 'Todas') {
        if (freq != _flujoFiltro.toLowerCase()) return false;
      }

      if (_busqueda.trim().isNotEmpty) {
        final q = _busqueda.trim().toLowerCase();
        return '${c['nombres'] ?? ''}'.toLowerCase().contains(q) ||
            '${c['cedula'] ?? ''}'.toLowerCase().contains(q) ||
            '${c['telefono'] ?? ''}'.toLowerCase().contains(q) ||
            '${c['barrio'] ?? ''}'.toLowerCase().contains(q) ||
            '${c['direccion'] ?? ''}'.toLowerCase().contains(q);
      }
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_clienteSeleccionadoId != null) {
      return _vistaDetalle();
    }
    return _vistaLista();
  }

  Widget _vistaLista() {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final filtrados = _clientesFiltrados;
    final hayFiltros = _diaFiltro != 'Todos' ||
        _flujoFiltro != 'Todas' ||
        _busqueda.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: RemixColors.borde),
          ),
          child: Row(
            children: [
              const Icon(Icons.search, color: Color(0xFF475569), size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => _busqueda = v),
                  decoration: const InputDecoration(
                    hintText: 'Buscar por nombre, cédula, celular o barrio',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                    isDense: true,
                  ),
                ),
              ),
              if (_busqueda.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.close, size: 18, color: RemixColors.textoTenue),
                  onPressed: () => setState(() => _busqueda = ''),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _DropdownFiltroPill(
                icono: Icons.calendar_today_outlined,
                valor: _diaFiltro,
                opciones: _diasFiltroOpciones,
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
              child: _DropdownFiltroPill(
                icono: Icons.swap_horiz_rounded,
                valor: _flujoFiltro,
                opciones: _flujosFiltroOpciones,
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
        if (filtrados.isNotEmpty || hayFiltros) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${filtrados.length} ${filtrados.length == 1 ? 'cliente encontrado' : 'clientes encontrados'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: RemixColors.textoSuave,
                  ),
                ),
                if (hayFiltros)
                  InkWell(
                    onTap: () => setState(() {
                      _busqueda = '';
                      _diaFiltro = 'Todos';
                      _flujoFiltro = 'Todas';
                    }),
                    child: const Text(
                      'Limpiar filtros',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF2563EB),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (filtrados.isEmpty)
          const EmptyState(
            icon: Icons.people_outline,
            title: 'No se encontraron clientes',
            message:
                'Prueba cambiando el día de la semana, el tipo de cobro o el texto de búsqueda.',
          )
        else
          ...filtrados.map(_tarjetaClienteLista),
      ],
    );
  }

  Widget _tarjetaClienteLista(dynamic c) {
    final deuda = (c['deuda_total'] as num?)?.toDouble() ?? 0;
    final enMora = c['en_mora'] == true;
    final activo = c['tiene_activo'] == true || deuda > 0;
    final renovable = c['renovable'] == true;
    final numPrestamos = (c['num_prestamos'] as num?)?.toInt() ?? 0;
    final numPagos = (c['num_pagos'] as num?)?.toInt() ?? 0;
    final horario = _etiquetaHorario(
      '${c['frecuencia'] ?? 'semanal'}',
      '${c['dia_cobro'] ?? 'martes'}',
    );
    final ubicacion = [
      '${c['direccion'] ?? ''}'.trim(),
      '${c['barrio'] ?? ''}'.trim(),
    ].where((e) => e.isNotEmpty).join(', ');

    final Color badgeBg;
    final Color badgeBorder;
    final Color badgeText;
    final String badgeLabel;
    if (enMora) {
      badgeBg = const Color(0xFFFEF2F2);
      badgeBorder = const Color(0xFFFECACA);
      badgeText = const Color(0xFFB91C1C);
      badgeLabel = 'En mora';
    } else if (activo) {
      badgeBg = const Color(0xFFECFDF5);
      badgeBorder = const Color(0xFFA7F3D0);
      badgeText = const Color(0xFF047857);
      badgeLabel = 'Activo';
    } else {
      badgeBg = const Color(0xFFF1F5F9);
      badgeBorder = const Color(0xFFE2E8F0);
      badgeText = const Color(0xFF475569);
      badgeLabel = 'Pagado';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${c['nombres'] ?? ''}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: RemixColors.texto,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.phone_outlined,
                              size: 13,
                              color: Color(0xFF2563EB),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${c['telefono'] ?? ''}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ],
                        ),
                        const Text('·', style: TextStyle(color: RemixColors.textoTenue)),
                        Text(
                          'CC ${c['cedula'] ?? ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: RemixColors.textoSuave,
                          ),
                        ),
                      ],
                    ),
                    if (ubicacion.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        ubicacion,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: RemixColors.textoSuave,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: badgeBorder),
                    ),
                    child: Text(
                      badgeLabel,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: badgeText,
                      ),
                    ),
                  ),
                  if (renovable) ...[
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFBFDBFE)),
                      ),
                      child: const Text(
                        'Renovable 80%+',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF1D4ED8),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: RemixColors.caja,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        horario,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1E40AF),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$numPrestamos ${numPrestamos == 1 ? 'préstamo' : 'préstamos'} · $numPagos ${numPagos == 1 ? 'pago' : 'pagos'}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: RemixColors.textoSuave,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Saldo',
                      style: TextStyle(fontSize: 11, color: RemixColors.textoSuave),
                    ),
                    Text(
                      formatoMonto(deuda),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: RemixColors.texto,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 42,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _abrirDetalle(c, tabInicial: 'historial'),
                    icon: const Icon(Icons.history, size: 16),
                    label: const Text('Ver historial', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 42,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: RemixColors.texto,
                    side: const BorderSide(color: RemixColors.borde),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => _abrirDetalle(c, tabInicial: 'editar'),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Editar', style: TextStyle(fontSize: 12.5)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _vistaDetalle() {
    if (_cargandoDetalle && _reporteDetalle == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final c = (_reporteDetalle?['cliente'] as Map<String, dynamic>?) ?? {};
    final resumen = (_reporteDetalle?['resumen'] as Map<String, dynamic>?) ?? {};
    final prestamos = (_reporteDetalle?['historial_prestamos'] as List?) ?? [];

    final nombre = '${c['nombres'] ?? ''}';
    final telefono = '${c['telefono'] ?? ''}';
    final cedula = '${c['cedula'] ?? ''}';
    final horario = _etiquetaHorario(
      '${c['frecuencia'] ?? 'semanal'}',
      '${c['dia_cobro'] ?? 'martes'}',
    );
    final ubicacion = [
      '${c['direccion'] ?? ''}'.trim(),
      '${c['barrio'] ?? ''}'.trim(),
    ].where((e) => e.isNotEmpty).join(', ');
    final notas = '${c['notas'] ?? ''}'.trim();

    final deudaTotal = (resumen['deuda_total'] as num?)?.toDouble() ?? 0;
    final atrasados = (resumen['prestamos_atrasados'] as num?)?.toInt() ?? 0;
    final activosCount = prestamos.where((p) => p['pagado'] != true).length;

    final String estadoLabel;
    final Color estadoBg;
    final Color estadoBorder;
    final Color estadoText;
    if (atrasados > 0) {
      estadoLabel = 'En mora';
      estadoBg = const Color(0xFFFEF2F2);
      estadoBorder = const Color(0xFFFECACA);
      estadoText = const Color(0xFFB91C1C);
    } else if (activosCount > 0 || deudaTotal > 0) {
      estadoLabel = 'Activo al día';
      estadoBg = const Color(0xFFECFDF5);
      estadoBorder = const Color(0xFFA7F3D0);
      estadoText = const Color(0xFF047857);
    } else {
      estadoLabel = 'Paz y salvo';
      estadoBg = const Color(0xFFF1F5F9);
      estadoBorder = const Color(0xFFE2E8F0);
      estadoText = const Color(0xFF334155);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF334155),
              side: const BorderSide(color: RemixColors.borde),
              minimumSize: const Size(0, 42),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => setState(() {
              _clienteSeleccionadoId = null;
              _reporteDetalle = null;
            }),
            icon: const Icon(Icons.arrow_back, size: 17),
            label: const Text('Volver a clientes'),
          ),
        ),
        const SizedBox(height: 12),
        RemixCard(
          padding: const EdgeInsets.all(16),
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFDCE6F9),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      _iniciales(nombre),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: Color(0xFF23438C),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              nombre,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: RemixColors.texto,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: estadoBg,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: estadoBorder),
                              ),
                              child: Text(
                                estadoLabel,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: estadoText,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          children: [
                            Text(
                              'CC $cedula',
                              style: const TextStyle(
                                fontSize: 12,
                                color: RemixColors.textoSuave,
                              ),
                            ),
                            const Text('·', style: TextStyle(color: RemixColors.textoTenue)),
                            Text(
                              horario,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                            if (c['fecha_creacion'] != null) ...[
                              const Text('·', style: TextStyle(color: RemixColors.textoTenue)),
                              Text(
                                'Desde ${fechaColombia(c['fecha_creacion'])}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (ubicacion.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(
                                Icons.place_outlined,
                                size: 14,
                                color: RemixColors.textoTenue,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  ubicacion,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: RemixColors.textoSuave,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (notas.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: RemixColors.borde),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.description_outlined,
                        size: 14,
                        color: RemixColors.textoTenue,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          notas,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFFF1F5F9),
                      foregroundColor: RemixColors.texto,
                      side: const BorderSide(color: RemixColors.borde),
                      minimumSize: const Size(0, 38),
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: telefono));
                      _aviso('Teléfono $telefono copiado');
                    },
                    icon: const Icon(Icons.phone_outlined, size: 15, color: Color(0xFF2563EB)),
                    label: Text(telefono, style: const TextStyle(fontSize: 12)),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFFECFDF5),
                      foregroundColor: const Color(0xFF065F46),
                      side: const BorderSide(color: Color(0xFFA7F3D0)),
                      minimumSize: const Size(0, 38),
                    ),
                    onPressed: () {
                      final limpio = telefono.replaceAll(RegExp(r'[^0-9]'), '');
                      final completo = limpio.startsWith('57') ? limpio : '57$limpio';
                      final link =
                          'https://wa.me/$completo?text=${Uri.encodeComponent('Hola $nombre, te escribimos de Tu Cobro.')}';
                      Clipboard.setData(ClipboardData(text: link));
                      _aviso('Enlace de WhatsApp copiado');
                    },
                    icon: const Icon(Icons.chat_outlined, size: 15),
                    label: const Text('WhatsApp', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _SubTabBtn(
                        icono: Icons.history,
                        texto: 'Historial completo',
                        activo: _detalleTab == 'historial',
                        onTap: () => setState(() => _detalleTab = 'historial'),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _SubTabBtn(
                        icono: Icons.edit_outlined,
                        texto: 'Editar datos y celular',
                        activo: _detalleTab == 'editar',
                        onTap: () => setState(() => _detalleTab = 'editar'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_detalleTab == 'editar')
          _formularioEditar()
        else
          _vistaHistorial(c, resumen, prestamos, activosCount),
      ],
    );
  }

  Widget _formularioEditar() {
    return RemixCard(
      padding: const EdgeInsets.all(16),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Editar información del cliente',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: RemixColors.texto,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.rojo),
                tooltip: 'Eliminar cliente',
                onPressed: _guardandoEdit ? null : _confirmarEliminarCliente,
              ),
            ],
          ),
          const SizedBox(height: 2),
          const Text(
            'Actualiza su número de celular, dirección, ruta de cobro o notas.',
            style: TextStyle(fontSize: 12, color: RemixColors.textoSuave),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _editTelefonoCtrl,
            keyboardType: TextInputType.phone,
            decoration: remixInput(
              label: 'Número de celular / WhatsApp',
              hint: '3001234567',
              icon: Icons.phone_outlined,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _editNombreCtrl,
            decoration: remixInput(
              label: 'Nombre completo',
              icon: Icons.person_outline,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _editCedulaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: remixInput(
                    label: 'Cédula',
                    icon: Icons.badge_outlined,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _editBarrioCtrl,
                  decoration: remixInput(
                    label: 'Barrio',
                    icon: Icons.location_city_outlined,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _editDireccionCtrl,
            decoration: remixInput(
              label: 'Dirección',
              icon: Icons.place_outlined,
            ),
          ),
          const SizedBox(height: 14),
          const RemixLabel('Tipo de cobro'),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: ['diario', 'semanal', 'quincenal', 'mensual'].map((f) {
                final sel = _editFrecuencia == f;
                return Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _editFrecuencia = f),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: sel ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _capPalabra(f),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: sel ? RemixColors.texto : RemixColors.textoSuave,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          if (_editFrecuencia == 'semanal')
            DropdownButtonFormField<String>(
              initialValue: _editDia,
              decoration: remixInput(
                label: 'Día de la semana (Semanal)',
                icon: Icons.event_outlined,
              ),
              items: const [
                DropdownMenuItem(value: 'lunes', child: Text('Lunes')),
                DropdownMenuItem(value: 'martes', child: Text('Martes')),
                DropdownMenuItem(value: 'miercoles', child: Text('Miércoles')),
                DropdownMenuItem(value: 'jueves', child: Text('Jueves')),
                DropdownMenuItem(value: 'viernes', child: Text('Viernes')),
                DropdownMenuItem(value: 'sabado', child: Text('Sábado')),
                DropdownMenuItem(value: 'domingo', child: Text('Domingo')),
              ],
              onChanged: (v) => setState(() => _editDia = v ?? 'martes'),
            )
          else
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: RemixColors.borde),
              ),
              child: Text(
                'Cobro programado como ${_capPalabra(_editFrecuencia)} (sin día fijo de la semana).',
                style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _editNotasCtrl,
            maxLines: 2,
            decoration: remixInput(
              label: 'Notas / Observaciones (opcional)',
              hint: 'Ej. Cambió de local, prefiere pago por la tarde...',
              icon: Icons.sticky_note_2_outlined,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    onPressed: _guardandoEdit
                        ? null
                        : () => setState(() => _detalleTab = 'historial'),
                    child: const Text('Cancelar'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2563EB),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _guardandoEdit ? null : _guardarEdicion,
                    icon: const Icon(Icons.check_circle_outline, size: 17),
                    label: Text(_guardandoEdit ? 'Guardando...' : 'Guardar'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmarEliminarCliente() async {
    final id = _clienteSeleccionadoId;
    if (id == null) return;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar cliente'),
        content: const Text(
          '¿Seguro que deseas eliminar este cliente? Solo se pueden eliminar clientes sin préstamos activos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.rojo),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;

    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/admin/eliminar-cliente?cliente_id=$id'),
        headers: {'Content-Type': 'application/json'},
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cliente eliminado correctamente')),
        );
        setState(() {
          _clienteSeleccionadoId = null;
        });
        _cargar();
      } else {
        String msg = 'No se pudo eliminar el cliente';
        try {
          msg = jsonDecode(resp.body)['detail'] ?? msg;
        } catch (_) {}
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: AppColors.rojo),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de conexión: $e')),
        );
      }
    }
  }

  Widget _vistaHistorial(
    Map<String, dynamic> cliente,
    Map<String, dynamic> resumen,
    List prestamos,
    int activosCount,
  ) {
    final totalPrestamos = (resumen['total_prestamos'] as num?)?.toInt() ?? prestamos.length;
    final capitalPrestado = (resumen['capital_prestado'] as num?)?.toDouble() ?? 0;
    final totalAbonado = (resumen['total_abonado'] as num?)?.toDouble() ?? 0;
    final totalCartulinas = (resumen['total_cartulinas'] as num?)?.toDouble() ?? 0;
    final deudaTotal = (resumen['deuda_total'] as num?)?.toDouble() ?? 0;
    final totalPagos = (resumen['total_pagos'] as num?)?.toInt() ?? 0;

    final todosPagos = <Map<String, dynamic>>[];
    for (final p in prestamos) {
      final prestamoMap = p as Map<String, dynamic>;
      final pagos = (prestamoMap['pagos'] as List?) ?? [];
      for (final pago in pagos) {
        todosPagos.add({
          ...(pago as Map<String, dynamic>),
          'prestamo_id': prestamoMap['prestamo_id'],
        });
      }
    }
    todosPagos.sort(
      (a, b) => '${b['fecha_pago'] ?? ''}'.compareTo('${a['fecha_pago'] ?? ''}'),
    );

    final pagosFiltrados = _prestamoFiltroId == 'todos'
        ? todosPagos
        : todosPagos
            .where((p) => '${p['prestamo_id']}' == _prestamoFiltroId)
            .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _KpiDetalle(
                titulo: 'Préstamos totales',
                valor: '$totalPrestamos',
                sub: '$activosCount ${activosCount == 1 ? 'activo' : 'activos'}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiDetalle(
                titulo: 'Capital prestado',
                valor: formatoMonto(capitalPrestado),
                sub: 'Histórico acumulado',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _KpiDetalle(
                titulo: 'Total abonado',
                valor: formatoMonto(totalAbonado),
                valorColor: const Color(0xFF047857),
                sub: 'Cartulinas: ${formatoMonto(totalCartulinas)}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiDetalle(
                titulo: 'Saldo pendiente',
                valor: formatoMonto(deudaTotal),
                valorColor: const Color(0xFF23438C),
                sub: '$totalPagos ${totalPagos == 1 ? 'pago registrado' : 'pagos registrados'}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // Historial de préstamos + botón Nuevo préstamo (igual que zip)
        RemixCard(
          padding: EdgeInsets.zero,
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.credit_card_outlined,
                      size: 18,
                      color: Color(0xFF2563EB),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Historial de préstamos (${prestamos.length})',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: RemixColors.texto,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: const Color(0xFFEFF6FF),
                        foregroundColor: const Color(0xFF1D4ED8),
                        side: const BorderSide(color: Color(0xFFBFDBFE)),
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () async {
                        final ok = await mostrarModalNuevoPrestamo(
                          context,
                          cliente: cliente,
                        );
                        if (ok && mounted) {
                          _aviso('Préstamo creado');
                          await _cargarDetalle(_clienteSeleccionadoId!);
                          _cargar();
                        }
                      },
                      icon: const Icon(Icons.add_card_outlined, size: 15),
                      label: const Text('Nuevo préstamo', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              if (prestamos.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'Este cliente aún no tiene préstamos registrados.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: RemixColors.textoSuave),
                  ),
                )
              else
                ...prestamos.map((p) {
                  final prestamo = p as Map<String, dynamic>;
                  return _tarjetaPrestamoDetalle(prestamo, cliente);
                }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Historial de pagos y abonos
        RemixCard(
          padding: EdgeInsets.zero,
          radius: 18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.receipt_long_outlined,
                          size: 18,
                          color: Color(0xFF059669),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Historial de pagos y abonos (${pagosFiltrados.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                              color: RemixColors.texto,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (prestamos.length > 1) ...[
                      const SizedBox(height: 8),
                      DropdownButtonFormField<String>(
                        initialValue: _prestamoFiltroId,
                        decoration: remixInput(label: 'Filtrar por préstamo'),
                        items: [
                          const DropdownMenuItem(
                            value: 'todos',
                            child: Text('Todos los préstamos'),
                          ),
                          ...prestamos.map((p) {
                            final pm = p as Map<String, dynamic>;
                            return DropdownMenuItem(
                              value: '${pm['prestamo_id']}',
                              child: Text(
                                'Préstamo ${formatoMonto(pm['monto_prestado'])} (${fechaColombia(pm['fecha_prestamo'])})',
                              ),
                            );
                          }),
                        ],
                        onChanged: (v) =>
                            setState(() => _prestamoFiltroId = v ?? 'todos'),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              if (pagosFiltrados.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'No hay movimientos de pago registrados aún para este filtro.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: RemixColors.textoSuave),
                  ),
                )
              else
                ...pagosFiltrados.map(_filaPagoDetalle),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tarjetaPrestamoDetalle(
    Map<String, dynamic> prestamo,
    Map<String, dynamic> cliente,
  ) {
    final pagado = prestamo['pagado'] == true;
    final atrasadas = (prestamo['cuotas_atrasadas'] as num?)?.toInt() ?? 0;
    final totalDeuda = (prestamo['total_deuda'] as num?)?.toDouble() ?? 0;
    final pendiente = (prestamo['deuda_restante'] as num?)?.toDouble() ?? 0;
    final pagadoMonto = (prestamo['total_pagado'] as num?)?.toDouble() ??
        math.max(0.0, totalDeuda - pendiente);
    final totalCuotas = (prestamo['total_cuotas'] as num?)?.toInt() ?? 0;
    final cuotasPagadas = (prestamo['cuotas_pagadas'] as num?)?.toInt() ?? 0;
    final valorCuota = totalCuotas > 0 ? totalDeuda / totalCuotas : 0.0;
    final pct = totalDeuda > 0
        ? ((pagadoMonto / totalDeuda) * 100).round().clamp(0, 100)
        : 0;
    final renovable = !pagado && totalDeuda > 0 && pagadoMonto >= totalDeuda * 0.8;

    return InkWell(
      onTap: () async {
        final cambio = await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PrestamoDetalleScreen(
              prestamo: prestamo,
              cliente: cliente,
            ),
          ),
        );
        if (cambio == true && mounted) {
          await _cargarDetalle(_clienteSeleccionadoId!);
          _cargar();
        }
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Capital ${formatoMonto(prestamo['monto_prestado'])}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: RemixColors.texto,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: pagado
                              ? const Color(0xFFECFDF5)
                              : atrasadas > 0
                                  ? const Color(0xFFFEF2F2)
                                  : const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: pagado
                                ? const Color(0xFFA7F3D0)
                                : atrasadas > 0
                                    ? const Color(0xFFFECACA)
                                    : const Color(0xFFBFDBFE),
                          ),
                        ),
                        child: Text(
                          pagado
                              ? 'Pagado'
                              : atrasadas > 0
                                  ? 'Vencido ($atrasadas)'
                                  : 'Activo',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: pagado
                                ? const Color(0xFF047857)
                                : atrasadas > 0
                                    ? const Color(0xFFB91C1C)
                                    : const Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      Text(
                        _etiquetaHorario(
                          '${prestamo['frecuencia'] ?? 'semanal'}',
                          '${cliente['dia_cobro'] ?? 'martes'}',
                        ),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: RemixColors.textoSuave,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  'Inicio: ${fechaColombia(prestamo['fecha_prestamo'])}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: RemixColors.textoSuave,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _ColMetrica(
                      'Total (${(prestamo['interes_porcentaje'] as num?)?.toInt() ?? 20}%)',
                      formatoMonto(totalDeuda),
                    ),
                  ),
                  Expanded(
                    child: _ColMetrica('Valor cuota', formatoMonto(valorCuota)),
                  ),
                  Expanded(
                    child: _ColMetrica(
                      'Pagado',
                      formatoMonto(pagadoMonto),
                      color: const Color(0xFF047857),
                    ),
                  ),
                  Expanded(
                    child: _ColMetrica(
                      'Saldo',
                      formatoMonto(pendiente),
                      color: const Color(0xFF23438C),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Cuotas: $cuotasPagadas de $totalCuotas ($pct%)',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                ),
                const Text(
                  'Toca para ver cuotas >',
                  style: TextStyle(fontSize: 11, color: Color(0xFF2563EB)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: pct / 100.0,
                minHeight: 6,
                backgroundColor: const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation<Color>(
                  pagado
                      ? const Color(0xFF10B981)
                      : atrasadas > 0
                          ? const Color(0xFFEF4444)
                          : const Color(0xFF2563EB),
                ),
              ),
            ),
            if (renovable) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 40,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () async {
                    final ok = await mostrarModalRenovarCredito(
                      context,
                      prestamo: prestamo,
                      cliente: cliente,
                    );
                    if (ok && mounted) {
                      _aviso('Crédito renovado');
                      await _cargarDetalle(_clienteSeleccionadoId!);
                      _cargar();
                    }
                  },
                  icon: const Icon(Icons.refresh, size: 15),
                  label: Text(
                    'Renovar crédito ($pct% saldado)',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _filaPagoDetalle(Map<String, dynamic> pago) {
    final monto = (pago['cantidad_pagada'] as num?)?.toDouble() ?? 0;
    final cartulina = (pago['cartulina'] as num?)?.toDouble() ?? 0;
    final tipo = '${pago['tipo'] ?? 'cuota'}'.toLowerCase();
    final cobrador = '${pago['cobrador'] ?? ''}'.trim();
    final nota = '${pago['nota'] ?? ''}'.trim();

    final String label;
    final Color bg;
    final Color border;
    final Color txt;
    if (tipo == 'liquidacion') {
      label = 'Liquidación';
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFFA7F3D0);
      txt = const Color(0xFF047857);
    } else if (tipo == 'abono') {
      label = 'Abono';
      bg = const Color(0xFFFEF3C7);
      border = const Color(0xFFFDE68A);
      txt = const Color(0xFF92400E);
    } else if (monto == 0 && cartulina > 0) {
      label = 'Cartulina';
      bg = const Color(0xFFEFF6FF);
      border = const Color(0xFFBFDBFE);
      txt = const Color(0xFF1D4ED8);
    } else {
      label = 'Cuota';
      bg = const Color(0xFFEFF6FF);
      border = const Color(0xFFBFDBFE);
      txt = const Color(0xFF1D4ED8);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF1F5F9))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: border),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: txt,
                        ),
                      ),
                    ),
                    Text(
                      fechaHoraColombia(pago['fecha_pago']),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: RemixColors.texto,
                      ),
                    ),
                  ],
                ),
                if (cobrador.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Cobrador: $cobrador',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: RemixColors.textoSuave,
                    ),
                  ),
                ],
                if (nota.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    nota,
                    style: const TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: RemixColors.textoSuave,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (monto > 0)
                Text(
                  '+${formatoMonto(monto)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: Color(0xFF047857),
                  ),
                ),
              if (cartulina > 0)
                Text(
                  'Cartulina: +${formatoMonto(cartulina)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                    color: Color(0xFF475569),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _iniciales(String nombre) {
    final partes = nombre.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).take(2);
    final res = partes.map((e) => e[0].toUpperCase()).join();
    return res.isEmpty ? 'CL' : res;
  }
}

class _DropdownFiltroPill extends StatelessWidget {
  final IconData icono;
  final String valor;
  final List<String> opciones;
  final ValueChanged<String> onChanged;

  const _DropdownFiltroPill({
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

class _SubTabBtn extends StatelessWidget {
  final IconData icono;
  final String texto;
  final bool activo;
  final VoidCallback onTap;

  const _SubTabBtn({
    required this.icono,
    required this.texto,
    required this.activo,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: activo ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: activo
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icono,
              size: 15,
              color: activo ? RemixColors.texto : RemixColors.textoSuave,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                texto,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: activo ? RemixColors.texto : RemixColors.textoSuave,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KpiDetalle extends StatelessWidget {
  final String titulo;
  final String valor;
  final String sub;
  final Color? valorColor;

  const _KpiDetalle({
    required this.titulo,
    required this.valor,
    required this.sub,
    this.valorColor,
  });

  @override
  Widget build(BuildContext context) {
    return RemixCard(
      padding: const EdgeInsets.all(14),
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titulo,
            style: const TextStyle(fontSize: 11, color: RemixColors.textoSuave),
          ),
          const SizedBox(height: 4),
          Text(
            valor,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: valorColor ?? RemixColors.texto,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: const TextStyle(fontSize: 11, color: RemixColors.textoSuave),
          ),
        ],
      ),
    );
  }
}

class _ColMetrica extends StatelessWidget {
  final String label;
  final String valor;
  final Color? color;

  const _ColMetrica(this.label, this.valor, {this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: RemixColors.textoSuave),
        ),
        const SizedBox(height: 2),
        Text(
          valor,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color ?? RemixColors.texto,
          ),
        ),
      ],
    );
  }
}
