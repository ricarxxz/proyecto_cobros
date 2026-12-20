import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'dart:convert';

import 'api_client.dart';
import 'biometric_service.dart';
import 'prestamos_widgets.dart';
import 'remix_ui.dart';
import 'session.dart';
import 'theme.dart';
import 'tiempo.dart';
import 'widgets.dart';

/// Sección "Trabajadores": unificada igual que TrabajadoresView del zip.
///
/// Muestra cabecera "Trabajadores y Accesos" con botón "Añadir trabajador",
/// tarjetas con estado, rutas abiertas asignadas, Editar y Eliminar cuenta.
class TrabajadoresScreen extends StatefulWidget {
  const TrabajadoresScreen({super.key});

  @override
  State<TrabajadoresScreen> createState() => _TrabajadoresScreenState();
}

class _TrabajadoresScreenState extends State<TrabajadoresScreen> {
  List<dynamic> _trabajadores = [];
  List<dynamic> _rutas = [];
  bool _cargando = true;
  int? _confirmarEliminarId;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    try {
      final fecha = fechaIsoColombia();
      final respTrab = await apiGet(
        Uri.parse('$apiBaseUrl/api/admin/listar-trabajadores'),
      );
      final respRutas = await apiGet(
        Uri.parse('$apiBaseUrl/api/rutas?fecha=$fecha'),
      );
      if (!mounted) return;
      setState(() {
        _trabajadores = respTrab.statusCode == 200 ? jsonDecode(respTrab.body) : [];
        _rutas = respRutas.statusCode == 200 ? jsonDecode(respRutas.body) : [];
      });
    } catch (e) {
      if (mounted) {
        _aviso('Error de conexión: $e', error: true);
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

  Future<void> _abrirModalTrabajador({Map<String, dynamic>? trabajador}) async {
    final editando = trabajador != null;
    final nombreCtrl = TextEditingController(text: '${trabajador?['nombre'] ?? ''}');
    final telefonoCtrl = TextEditingController(text: '${trabajador?['telefono'] ?? ''}');
    final emailCtrl = TextEditingController(text: '${trabajador?['email'] ?? ''}');
    final passCtrl = TextEditingController();
    String rol = '${trabajador?['rol'] ?? 'trabajador'}';
    if (rol != 'administrador' && rol != 'trabajador') rol = 'trabajador';
    bool activo = trabajador?['activo'] != false;
    bool verPass = false;
    bool guardando = false;
    String? errorMsg;

    final guardado = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x881E293B),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => RemixModalCard(
          title: editando
              ? 'Editar Trabajador — ${trabajador['nombre']}'
              : 'Añadir Trabajador',
          subtitle: 'Se habilita al asignarle y abrir una ruta en Rutas: Abrir y Cerrar',
          onClose: () => Navigator.pop(ctx, false),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (errorMsg != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Text(
                    errorMsg!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: nombreCtrl,
                decoration: remixInput(
                  label: 'Nombre completo',
                  hint: 'Ej. Luis Fernando Ortiz',
                  icon: Icons.person_outline,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: telefonoCtrl,
                keyboardType: TextInputType.phone,
                decoration: remixInput(
                  label: 'Teléfono',
                  hint: '312...',
                  icon: Icons.phone_outlined,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: remixInput(
                  label: 'Correo para ingresar',
                  hint: 'trabajador@tucobro.com',
                  icon: Icons.mail_outline,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: !verPass,
                decoration: remixInput(
                  label: editando
                      ? 'Nueva contraseña (opcional)'
                      : 'Contraseña de ingreso',
                  hint: editando ? 'Dejar vacía para mantener' : 'Mín. 6 caracteres',
                  icon: Icons.lock_outline,
                  suffix: IconButton(
                    icon: Icon(
                      verPass ? Icons.visibility : Icons.visibility_off,
                      size: 18,
                    ),
                    onPressed: () => setModalState(() => verPass = !verPass),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: rol,
                decoration: remixInput(
                  label: 'Rol en el sistema',
                  icon: Icons.shield_outlined,
                ),
                items: const [
                  DropdownMenuItem(value: 'trabajador', child: Text('Cobrador')),
                  DropdownMenuItem(
                    value: 'administrador',
                    child: Text('Administrador'),
                  ),
                ],
                onChanged: (v) => setModalState(() => rol = v ?? 'trabajador'),
              ),
              if (editando) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Cuenta activa',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  value: activo,
                  onChanged: (v) => setModalState(() => activo = v),
                ),
              ] else if (rol == 'trabajador') ...[
                const SizedBox(height: 8),
                const Text(
                  'Podrás asignarle y abrirle una ruta en "Rutas: Abrir y Cerrar".',
                  style: TextStyle(fontSize: 11.5, color: RemixColors.textoSuave),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: guardando ? null : () => Navigator.pop(ctx, false),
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
                          backgroundColor: RemixColors.azul,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: guardando
                            ? null
                            : () async {
                                final nombre = nombreCtrl.text.trim();
                                final tel = telefonoCtrl.text.trim();
                                final email = emailCtrl.text.trim().toLowerCase();
                                final pass = passCtrl.text;

                                if (nombre.isEmpty) {
                                  setModalState(() {
                                    errorMsg = 'Ingresa el nombre completo del trabajador.';
                                  });
                                  return;
                                }
                                if (email.isEmpty || !email.contains('@')) {
                                  setModalState(() {
                                    errorMsg = 'Ingresa un correo electrónico válido.';
                                  });
                                  return;
                                }
                                if (!editando && pass.length < 6) {
                                  setModalState(() {
                                    errorMsg =
                                        'La contraseña debe tener al menos 6 caracteres.';
                                  });
                                  return;
                                }
                                if (editando && pass.isNotEmpty && pass.length < 6) {
                                  setModalState(() {
                                    errorMsg =
                                        'La nueva contraseña debe tener al menos 6 caracteres.';
                                  });
                                  return;
                                }

                                setModalState(() {
                                  guardando = true;
                                  errorMsg = null;
                                });

                                try {
                                  final resp = editando
                                      ? await apiPost(
                                          Uri.parse(
                                            '$apiBaseUrl/api/admin/editar-trabajador?trabajador_id=${trabajador['id']}',
                                          ),
                                          headers: {'Content-Type': 'application/json'},
                                          body: jsonEncode({
                                            'nombres': nombre,
                                            'email': email,
                                            'telefono': tel,
                                            'rol': rol,
                                            'activo': activo,
                                            if (pass.isNotEmpty) 'password': pass,
                                          }),
                                        )
                                      : await apiPost(
                                          Uri.parse('$apiBaseUrl/api/admin/registrar-trabajador'),
                                          headers: {'Content-Type': 'application/json'},
                                          body: jsonEncode({
                                            'nombres': nombre,
                                            'email': email,
                                            'telefono': tel,
                                            'password': pass,
                                            'rol': rol,
                                          }),
                                        );
                                  if (!ctx.mounted) return;
                                  if (resp.statusCode == 200) {
                                    Navigator.pop(ctx, true);
                                  } else {
                                    final err = jsonDecode(resp.body);
                                    setModalState(() {
                                      guardando = false;
                                      errorMsg = err['detail'] ?? 'No se pudo guardar';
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
                            : Text(editando ? 'Guardar cambios' : 'Crear trabajador'),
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

    nombreCtrl.dispose();
    telefonoCtrl.dispose();
    emailCtrl.dispose();
    passCtrl.dispose();

    if (guardado == true && mounted) {
      _aviso(editando ? 'Trabajador actualizado' : 'Trabajador creado');
      _cargar();
    }
  }

  Future<void> _desactivarTrabajador(dynamic trabajador) async {
    try {
      final resp = await apiPost(
        Uri.parse(
          '$apiBaseUrl/api/admin/eliminar-trabajador?trabajador_id=${trabajador['id']}',
        ),
      );
      if (!mounted) return;
      if (resp.statusCode == 200) {
        setState(() => _confirmarEliminarId = null);
        _aviso('Cuenta de ${trabajador['nombre']} desactivada');
        _cargar();
      } else {
        final err = jsonDecode(resp.body);
        _aviso(err['detail'] ?? 'No se pudo desactivar', error: true);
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

    final activos = _trabajadores.where((w) => w['activo'] == true).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RemixCard(
          padding: const EdgeInsets.all(16),
          radius: 18,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compacto = constraints.maxWidth < 460;
              final headerInfo = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Trabajadores y Accesos',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: RemixColors.texto,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$activos activos de ${_trabajadores.length} registrados · Se habilitan al abrirles una ruta',
                    style: const TextStyle(
                      fontSize: 12,
                      color: RemixColors.textoSuave,
                    ),
                  ),
                ],
              );

              final boton = ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: RemixColors.azul,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 44),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => _abrirModalTrabajador(),
                icon: const Icon(Icons.person_add_alt, size: 18),
                label: const Text('Añadir trabajador'),
              );

              if (compacto) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    headerInfo,
                    const SizedBox(height: 12),
                    boton,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: headerInfo),
                  const SizedBox(width: 12),
                  boton,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        if (_trabajadores.isEmpty)
          const EmptyState(
            icon: Icons.groups_outlined,
            title: 'No hay trabajadores registrados',
            message: 'Presiona "Añadir trabajador" para crear su cuenta de acceso.',
          )
        else
          ..._trabajadores.map(_tarjeta),
      ],
    );
  }

  Widget _tarjeta(dynamic trabajador) {
    final id = trabajador['id'] as int;
    final activo = trabajador['activo'] == true;
    final esAdmin = trabajador['rol'] == 'administrador';
    final telefono = '${trabajador['telefono'] ?? ''}'.trim();
    final email = '${trabajador['email'] ?? ''}'.trim();

    final rutasAbiertas = _rutas
        .where(
          (r) =>
              r['abierta'] == true &&
              r['trabajador'] != null &&
              r['trabajador']['id'] == id,
        )
        .toList();
    final base = rutasAbiertas.fold<double>(
      0,
      (sum, r) => sum + ((r['totales']?['base_inicial'] ?? 0).toDouble()),
    );
    final isSelf = SessionGlobal.usuarioId != null && id == SessionGlobal.usuarioId;
    final confirmando = _confirmarEliminarId == id;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borde),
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
                      '${trabajador['nombre']}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: RemixColors.texto,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 14,
                              color: RemixColors.textoTenue,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              esAdmin ? 'Administrador' : 'Cobrador',
                              style: const TextStyle(
                                fontSize: 12,
                                color: RemixColors.textoSuave,
                              ),
                            ),
                          ],
                        ),
                        if (telefono.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '·',
                                style: TextStyle(color: RemixColors.textoTenue),
                              ),
                              const SizedBox(width: 6),
                              const Icon(
                                Icons.phone_outlined,
                                size: 14,
                                color: RemixColors.textoTenue,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                telefono,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    if (email.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(
                            Icons.mail_outline,
                            size: 14,
                            color: RemixColors.textoTenue,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: activo ? const Color(0xFFECFDF5) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: activo
                        ? const Color(0xFFA7F3D0)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Text(
                  activo ? 'Activo' : 'Inactivo',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: activo
                        ? const Color(0xFF065F46)
                        : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(
                Icons.calendar_today_outlined,
                size: 15,
                color: RemixColors.textoTenue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rutasAbiertas.isNotEmpty
                      ? 'Ruta abierta: ${rutasAbiertas.map((r) => r['nombre']).join(', ')}'
                      : (esAdmin
                          ? 'Acceso administrador'
                          : 'Sin ruta abierta asignada'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              if (rutasAbiertas.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  'Base ${formatoMonto(base)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: RemixColors.texto,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),
          if (confirmando)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '¿Desactivar cuenta de ${trabajador['nombre']}?',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF991B1B),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _confirmarEliminarId = null),
                    child: const Text('No'),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () => _desactivarTrabajador(trabajador),
                    child: const Text('Sí, desactivar', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: RemixColors.texto,
                        side: const BorderSide(color: RemixColors.borde),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _abrirModalTrabajador(
                        trabajador: trabajador as Map<String, dynamic>,
                      ),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Editar', style: TextStyle(fontSize: 12.5)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 42,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFB91C1C),
                      backgroundColor: const Color(0xFFFEF2F2),
                      side: const BorderSide(color: Color(0xFFFECACA)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: isSelf
                        ? null
                        : activo
                            ? () => setState(() => _confirmarEliminarId = id)
                            : () => _abrirModalTrabajador(
                                  trabajador: trabajador as Map<String, dynamic>,
                                ),
                    icon: Icon(
                      activo ? Icons.delete_outline : Icons.restore,
                      size: 16,
                    ),
                    label: Text(
                      activo ? 'Eliminar cuenta' : 'Reactivar',
                      style: const TextStyle(fontSize: 12.5),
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

/// Pantalla de perfil: datos del usuario y cambio de contraseña.
class PerfilScreen extends StatefulWidget {
  const PerfilScreen({super.key});

  @override
  State<PerfilScreen> createState() => _PerfilScreenState();
}

class _PerfilScreenState extends State<PerfilScreen> {
  final _nombreCtrl = TextEditingController();
  final _telefonoCtrl = TextEditingController();
  final _actualCtrl = TextEditingController();
  final _nuevaCtrl = TextEditingController();
  bool _cargando = true;
  bool _subiendoFoto = false;
  String? _avatarUrl;
  bool _biometricAvailable = false;
  bool _huellaActiva = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _telefonoCtrl.dispose();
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
        _avatarUrl = p['avatar_url'] as String?;
        SessionGlobal.avatarUrl = _avatarUrl;
      }
      final bioAvail = await BiometricService.isAvailable();
      final hasCreds = await BiometricService.hasCredentials();
      _biometricAvailable = bioAvail;
      _huellaActiva = bioAvail && hasCreds;
    } catch (_) {}
    if (mounted) setState(() => _cargando = false);
  }

  void _verFotoEnGrande() {
    if (_avatarUrl == null || _avatarUrl!.isEmpty) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            InteractiveViewer(
              child: Image.network(
                _avatarUrl!,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Padding(
                  padding: EdgeInsets.all(32),
                  child: Icon(Icons.broken_image, color: Colors.white, size: 48),
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _subirFoto() async {
    final picker = ImagePicker();
    final xfile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
      imageQuality: 85,
    );
    if (xfile == null) return;

    setState(() => _subiendoFoto = true);
    try {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('$apiBaseUrl/api/usuarios/perfil/avatar'),
      );
      if (ApiSession.token != null && ApiSession.token!.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer ${ApiSession.token}';
      }
      final bytes = await xfile.readAsBytes();
      req.files.add(
        http.MultipartFile.fromBytes('archivo', bytes, filename: xfile.name),
      );
      final streamed = await req.send();
      final body = await streamed.stream.bytesToString();
      if (!mounted) return;
      if (streamed.statusCode == 200) {
        final data = jsonDecode(body);
        final url = data['avatar_url'] as String?;
        setState(() => _avatarUrl = url);
        SessionGlobal.avatarUrl = url;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Foto de perfil actualizada')),
        );
      } else {
        String msg = 'No se pudo subir la foto';
        try {
          msg = jsonDecode(body)['detail'] ?? msg;
        } catch (_) {}
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: AppColors.rojo),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error al subir foto: $e'),
            backgroundColor: AppColors.rojo,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _subiendoFoto = false);
    }
  }

  Future<void> _guardar() async {
    try {
      final resp = await apiPost(
        Uri.parse('$apiBaseUrl/api/usuarios/perfil'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'nombre': _nombreCtrl.text.trim(),
          'telefono': _telefonoCtrl.text.trim(),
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
      return Scaffold(
        appBar: AppBar(title: const Text('Mi Perfil')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.drawerHeader,
        title: const Text('Mi Perfil'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RemixCard(
              padding: const EdgeInsets.all(16),
              radius: 18,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Mis datos',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: _verFotoEnGrande,
                        child: CircleAvatar(
                          radius: 28,
                          backgroundColor: AppColors.drawerHeader.withValues(alpha: 0.12),
                          backgroundImage: (_avatarUrl != null && _avatarUrl!.isNotEmpty)
                              ? NetworkImage(_avatarUrl!)
                              : null,
                          child: (_avatarUrl == null || _avatarUrl!.isEmpty)
                              ? const Icon(Icons.person, size: 28, color: AppColors.drawerHeader)
                              : null,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _subiendoFoto ? null : _subirFoto,
                          icon: _subiendoFoto
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.photo_camera_outlined),
                          label: Text(_subiendoFoto ? 'Subiendo...' : 'Cambiar foto de perfil'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nombreCtrl,
                    decoration: remixInput(
                      label: 'Nombre completo',
                      icon: Icons.badge_outlined,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _telefonoCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: remixInput(
                      label: 'Teléfono / WhatsApp',
                      icon: Icons.phone_outlined,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_biometricAvailable) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Inicio de sesión con huella'),
                      subtitle: Text(
                        _huellaActiva
                            ? 'Se pedirá tu huella al abrir la app'
                            : 'Actívala para entrar con tu huella',
                        style: const TextStyle(fontSize: 12),
                      ),
                      value: _huellaActiva,
                      onChanged: (val) async {
                        if (!val) {
                          await BiometricService.deleteCredentials();
                          await BiometricService.setDeclined(true);
                          if (mounted) {
                            setState(() => _huellaActiva = false);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Inicio con huella desactivado')),
                            );
                          }
                        } else {
                          await BiometricService.setDeclined(false);
                          if (mounted) {
                            setState(() => _huellaActiva = true);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Huella habilitada: se registrará en tu próximo inicio de sesión',
                                ),
                              ),
                            );
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.drawerHeader,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _guardar,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Guardar cambios'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            RemixCard(
              padding: const EdgeInsets.all(16),
              radius: 18,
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
                    decoration: remixInput(
                      label: 'Contraseña actual',
                      icon: Icons.lock_outline,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nuevaCtrl,
                    obscureText: true,
                    decoration: remixInput(
                      label: 'Contraseña nueva',
                      icon: Icons.lock_reset,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_biometricAvailable) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Inicio de sesión con huella'),
                      subtitle: Text(
                        _huellaActiva
                            ? 'Se pedirá tu huella al abrir la app'
                            : 'Actívala para entrar con tu huella',
                        style: const TextStyle(fontSize: 12),
                      ),
                      value: _huellaActiva,
                      onChanged: (val) async {
                        if (!val) {
                          await BiometricService.deleteCredentials();
                          await BiometricService.setDeclined(true);
                          if (mounted) {
                            setState(() => _huellaActiva = false);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Inicio con huella desactivado')),
                            );
                          }
                        } else {
                          await BiometricService.setDeclined(false);
                          if (mounted) {
                            setState(() => _huellaActiva = true);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Huella habilitada: se registrará en tu próximo inicio de sesión',
                                ),
                              ),
                            );
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.morado,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: _cambiarPassword,
                      icon: const Icon(Icons.key, size: 18),
                      label: const Text('Cambiar contraseña'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
