import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';

bool _actualizacionVerificada = false;

Future<void> verificarActualizacionApp(BuildContext context) async {
  if (_actualizacionVerificada) return;
  _actualizacionVerificada = true;

  try {
    final resp = await apiGet(Uri.parse('$apiBaseUrl/api/app/version'));
    if (resp.statusCode != 200) return;

    final data = jsonDecode(resp.body);
    final serverCode = (data['version_code'] as num?)?.toInt() ?? 0;
    final versionName = '${data['version_name'] ?? ''}';
    final apkUrl = '${data['apk_url'] ?? ''}';
    final notas = '${data['notas'] ?? ''}';

    if (serverCode <= 0 || apkUrl.isEmpty) return;

    final info = await PackageInfo.fromPlatform();
    final localCode = int.tryParse(info.buildNumber) ?? 0;
    if (serverCode <= localCode) return;

    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DialogoActualizacion(
        versionName: versionName,
        apkUrl: apkUrl,
        notas: notas,
      ),
    );
  } catch (_) {}
}

class _DialogoActualizacion extends StatefulWidget {
  final String versionName;
  final String apkUrl;
  final String notas;

  const _DialogoActualizacion({
    required this.versionName,
    required this.apkUrl,
    required this.notas,
  });

  @override
  State<_DialogoActualizacion> createState() => _DialogoActualizacionState();
}

class _DialogoActualizacionState extends State<_DialogoActualizacion> {
  bool _descargando = false;
  double _progreso = 0;
  String? _error;

  Future<void> _descargarEInstalar() async {
    setState(() {
      _descargando = true;
      _progreso = 0;
      _error = null;
    });

    try {
      final req = http.Request('GET', Uri.parse(widget.apkUrl));
      final resp = await req.send();
      if (resp.statusCode != 200) {
        throw Exception('Error HTTP ${resp.statusCode}');
      }

      final total = resp.contentLength ?? 0;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/app-release.apk');
      final sink = file.openWrite();
      int recibido = 0;

      await for (final chunk in resp.stream) {
        sink.add(chunk);
        recibido += chunk.length;
        if (total > 0 && mounted) {
          setState(() => _progreso = recibido / total);
        }
      }
      await sink.close();

      if (!mounted) return;
      Navigator.pop(context);
      await OpenFilex.open(file.path);
    } catch (e) {
      if (mounted) {
        setState(() {
          _descargando = false;
          _error = 'No se pudo descargar: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Actualización disponible (v${widget.versionName})'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Hay una nueva versión de la aplicación lista para instalar.',
          ),
          if (widget.notas.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              widget.notas,
              style: const TextStyle(fontSize: 13, color: Colors.black54),
            ),
          ],
          if (_descargando) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progreso > 0 ? _progreso : null),
            const SizedBox(height: 6),
            Text(
              _progreso > 0
                  ? 'Descargando ${(_progreso * 100).toStringAsFixed(0)}%...'
                  : 'Descargando actualización...',
              style: const TextStyle(fontSize: 12),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        if (!_descargando)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Más tarde'),
          ),
        ElevatedButton.icon(
          onPressed: _descargando ? null : _descargarEInstalar,
          icon: const Icon(Icons.system_update_alt),
          label: Text(_descargando ? 'Descargando...' : 'Instalar'),
        ),
      ],
    );
  }
}
