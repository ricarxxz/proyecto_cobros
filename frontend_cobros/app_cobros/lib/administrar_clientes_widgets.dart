import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Sección "Administrar Clientes" (solo admin).
///
/// Lista los clientes con filtros, permite editar sus datos y entrar al
/// historial completo de cada uno (préstamos y pagos).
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

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final resp = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/listar-clientes'),
      );
      if (!mounted) return;
      var clientes = resp.statusCode == 200 ? jsonDecode(resp.body) : [];
      if (_busqueda.trim().isNotEmpty) {
        final q = _busqueda.trim().toLowerCase();
        clientes = clientes
            .where(
              (c) =>
                  '${c['nombres']}'.toLowerCase().contains(q) ||
                  '${c['cedula']}'.toLowerCase().contains(q),
            )
            .toList();
      }
      setState(() => _clientes = clientes);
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

  Future<void> _editar(dynamic cliente) async {
    final nombreCtrl = TextEditingController(text: '${cliente['nombres'] ?? ''}');
    final cedulaCtrl = TextEditingController(text: '${cliente['cedula'] ?? ''}');
    final telefonoCtrl = TextEditingController(
      text: '${cliente['telefono'] ?? ''}',
    );
    final direccionCtrl = TextEditingController(
      text: '${cliente['direccion'] ?? ''}',
    );
    final barrioCtrl = TextEditingController(text: '${cliente['barrio'] ?? ''}');
    final notasCtrl = TextEditingController(text: '${cliente['notas'] ?? ''}');
    String dia = '${cliente['dia_cobro'] ?? 'lunes'}';

    final guardar = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Editar información del cliente'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nombreCtrl,
                  decoration: const InputDecoration(labelText: 'Nombre completo'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cedulaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Cédula'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: telefonoCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Teléfono / WhatsApp',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: direccionCtrl,
                  decoration: const InputDecoration(labelText: 'Dirección'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: barrioCtrl,
                  decoration: const InputDecoration(labelText: 'Barrio'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: dia,
                  decoration: const InputDecoration(labelText: 'Día de cobro'),
                  items: const [
                    DropdownMenuItem(value: 'lunes', child: Text('Lunes')),
                    DropdownMenuItem(value: 'martes', child: Text('Martes')),
                    DropdownMenuItem(
                      value: 'miercoles',
                      child: Text('Miércoles'),
                    ),
                    DropdownMenuItem(value: 'jueves', child: Text('Jueves')),
                    DropdownMenuItem(value: 'viernes', child: Text('Viernes')),
                    DropdownMenuItem(value: 'sabado', child: Text('Sábado')),
                    DropdownMenuItem(value: 'domingo', child: Text('Domingo')),
                  ],
                  onChanged: (v) => setState(() => dia = v ?? 'lunes'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notasCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Notas'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Volver'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    if (guardar != true || !mounted) return;

    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/admin/editar-cliente?cliente_id=${cliente['id']}'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombres': nombreCtrl.text.trim(),
          'cedula': cedulaCtrl.text.trim(),
          'telefono': telefonoCtrl.text.trim(),
          'dia_cobro': dia,
          'direccion': direccionCtrl.text.trim(),
          'barrio': barrioCtrl.text.trim(),
          'notas': notasCtrl.text.trim(),
        }),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resp.statusCode == 200
                ? 'Cliente actualizado'
                : (jsonDecode(resp.body)['detail'] ?? 'No se pudo actualizar'),
          ),
          backgroundColor: resp.statusCode == 200 ? AppColors.verde : AppColors.rojo,
        ),
      );
      _cargar();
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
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
              hintText: 'Buscar por nombre o cédula',
              prefixIcon: Icon(Icons.search, color: Color(0xFF64748B)),
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_clientes.isEmpty)
          const EmptyState(
            icon: Icons.people_outline,
            title: 'Sin clientes',
            message: 'Todavía no hay clientes registrados.',
          )
        else
          ..._clientes.map((cliente) {
            final deuda = (cliente['deuda_total'] ?? 0).toDouble();
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.borde),
              ),
              child: Row(
                children: [
                  InitialsAvatar(name: cliente['nombres'] ?? '', radius: 20),
                  const SizedBox(width: 12),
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
                        Text(
                          'Céd. ${cliente['cedula'] ?? ''} · '
                          'Día: ${cliente['dia_cobro'] ?? ''}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatoMonto(deuda),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: deuda > 0 ? AppColors.rojo : const Color(0xFF2E7D32),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Ver historial',
                    icon: const Icon(Icons.receipt_long, color: AppColors.header),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ClienteHistorialScreen(
                          clienteId: cliente['id'] as int,
                          clienteNombre: '${cliente['nombres']}',
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit, color: AppColors.verde),
                    onPressed: () => _editar(cliente),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }
}
