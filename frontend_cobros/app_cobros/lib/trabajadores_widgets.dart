import 'package:flutter/material.dart';

import 'dart:convert';

import 'api_client.dart';
import 'prestamos_widgets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Sección "Trabajadores": cobradores con sus rutas abiertas y la base que
/// llevan encima.
class TrabajadoresScreen extends StatefulWidget {
  const TrabajadoresScreen({super.key});

  @override
  State<TrabajadoresScreen> createState() => _TrabajadoresScreenState();
}

class _TrabajadoresScreenState extends State<TrabajadoresScreen> {
  List<dynamic> _trabajadores = [];
  List<dynamic> _rutas = [];
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final respTrab = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/listar-trabajadores'),
      );
      final respRutas = await apiGet(Uri.parse('$apiBaseUrl/api/rutas'));
      if (!mounted) return;
      setState(() {
        _trabajadores = respTrab.statusCode == 200 ? jsonDecode(respTrab.body) : [];
        _rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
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

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Trabajadores',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.morado,
                minimumSize: const Size(0, 42),
              ),
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Usa "Registrar Trabajador" en el menú')),
                );
              },
              icon: const Icon(Icons.person_add_alt, size: 18),
              label: const Text('Registrar'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_trabajadores.isEmpty)
          const EmptyState(
            icon: Icons.groups_outlined,
            title: 'Sin trabajadores',
            message: 'Registra cobradores para que puedan cobrar en sus rutas.',
          )
        else
          ..._trabajadores.map(_tarjeta),
      ],
    );
  }

  Widget _tarjeta(dynamic trabajador) {
    final rutasAbiertas = _rutas
        .where(
          (r) =>
              r['abierta'] == true &&
              r['trabajador'] != null &&
              r['trabajador']['id'] == trabajador['id'],
        )
        .toList();
    final base = rutasAbiertas.fold<double>(
      0,
      (sum, r) => sum + ((r['totales']?['base_inicial'] ?? 0).toDouble()),
    );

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
            children: [
              InitialsAvatar(name: trabajador['nombre'] ?? '', radius: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${trabajador['nombre']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      '${trabajador['email'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                trabajador['activo'] == true
                    ? Icons.check_circle
                    : Icons.cancel_outlined,
                color: trabajador['activo'] == true
                    ? AppColors.verde
                    : const Color(0xFF94A3B8),
                size: 20,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: rutasAbiertas.isEmpty
                      ? [
                          const MetaChip(
                            icon: Icons.event_busy_outlined,
                            label: 'Sin ruta abierta',
                          ),
                        ]
                      : rutasAbiertas
                          .map(
                            (r) => MetaChip(
                              icon: Icons.event_outlined,
                              label: '${r['nombre']}',
                            ),
                          )
                          .toList(),
                ),
              ),
              if (base > 0)
                Text(
                  'Base ${formatoMonto(base)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pantalla de perfil: datos del usuario y cambio de contraseña.
class PerfilScreen extends StatefulWidget {
  const PerfilScreen({super.key});

  @override
  State<PerfilScreen> createState() => _PerfilScreenState();
}

class _PerfilScreenState extends State<PerfilScreen> {
  final _nombreCtrl = TextEditingController();
  final _telefonoCtrl = TextEditingController();
  final _avatarCtrl = TextEditingController();
  final _actualCtrl = TextEditingController();
  final _nuevaCtrl = TextEditingController();
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _telefonoCtrl.dispose();
    _avatarCtrl.dispose();
    _actualCtrl.dispose();
    _nuevaCtrl.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final resp = await apiGet(Uri.parse('$apiBaseUrl/api/usuarios/perfil'));
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final p = jsonDecode(resp.body);
        _nombreCtrl.text = '${p['nombre'] ?? ''}';
        _telefonoCtrl.text = '${p['telefono'] ?? ''}';
        _avatarCtrl.text = '${p['avatar_url'] ?? ''}';
      }
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _guardar() async {
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/usuarios/perfil'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombre': _nombreCtrl.text.trim(),
          'telefono': _telefonoCtrl.text.trim(),
          'avatar_url': _avatarCtrl.text.trim(),
        }),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resp.statusCode == 200
                ? 'Perfil actualizado'
                : 'No se pudo actualizar el perfil',
          ),
          backgroundColor: resp.statusCode == 200 ? AppColors.verde : AppColors.rojo,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de conexión: $e')),
        );
      }
    }
  }

  Future<void> _cambiarPassword() async {
    if (_actualCtrl.text.isEmpty || _nuevaCtrl.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Completa ambas contraseñas')),
      );
      return;
    }
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/usuarios/cambiar-password'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'password_actual': _actualCtrl.text,
          'password_nueva': _nuevaCtrl.text,
        }),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            resp.statusCode == 200
                ? 'Contraseña actualizada'
                : (jsonDecode(resp.body)['detail'] ?? 'No se pudo cambiar'),
          ),
          backgroundColor: resp.statusCode == 200 ? AppColors.verde : AppColors.rojo,
        ),
      );
      if (resp.statusCode == 200) {
        _actualCtrl.clear();
        _nuevaCtrl.clear();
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borde),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Mis datos',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nombreCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre completo',
                  prefixIcon: Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _telefonoCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Teléfono / WhatsApp',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _avatarCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL de la foto (opcional)',
                  prefixIcon: Icon(Icons.image_outlined),
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _guardar,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Guardar'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borde),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cambiar contraseña',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _actualCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Contraseña actual',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nuevaCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Contraseña nueva',
                  prefixIcon: Icon(Icons.lock_reset),
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.morado),
                onPressed: _cambiarPassword,
                icon: const Icon(Icons.key, size: 18),
                label: const Text('Cambiar contraseña'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
