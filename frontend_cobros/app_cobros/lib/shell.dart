import 'package:flutter/material.dart';

import 'app_updater.dart';
import 'session.dart';
import 'theme.dart';
import 'widgets.dart';

/// Secciones del menú lateral.
enum AppSection {
  resumen,
  clientes,
  administrarClientes,
  vencidas,
  rutas,
  trabajadores,
}

/// Pestañas inferiores (móvil).
enum AppTab { clientes, vencidas, resumen }

/// Shell de la app: sidebar fijo en escritorio, drawer en móvil y 3 tabs.
///
/// Sigue el mockup "Remix Tu Cobro": header azul (morado en la sección de
/// rutas), tarjeta de usuario en el drawer y barra de tabs inferior en móvil.
/// El menú cambia según el rol: el administrador administra, el cobrador cobra.
class AppShell extends StatefulWidget {
  final String userName;
  final String userRole;
  final String? userEmail;
  final String? userAvatarUrl;
  final AppSection section;
  final AppTab tab;
  final int vencidasCount;
  final Widget child;
  final bool esAdmin;
  final List<String> rutasAsignadas;
  final VoidCallback? onRefresh;
  final ValueChanged<AppSection>? onSelectSection;
  final ValueChanged<AppTab>? onSelectTab;
  final VoidCallback? onAbrirCliente;
  final VoidCallback? onAdministrarClientes;
  final VoidCallback? onAbrirClienteAnterior;
  final VoidCallback? onPerfil;
  final VoidCallback? onCerrarSesion;

  AppShell({
    super.key,
    required this.userName,
    required this.userRole,
    required this.section,
    required this.tab,
    required this.child,
    this.userEmail,
    this.userAvatarUrl,
    this.vencidasCount = 0,
    this.esAdmin = true,
    this.rutasAsignadas = const [],
    this.onRefresh,
    this.onSelectSection,
    this.onSelectTab,
    this.onAbrirCliente,
    this.onAdministrarClientes,
    this.onAbrirClienteAnterior,
    this.onPerfil,
    this.onCerrarSesion,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool _drawerAbierto = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) verificarActualizacionApp(context);
    });
  }

  String get _titulo {
    switch (widget.section) {
      case AppSection.resumen:
        return 'Resumen del Día';
      case AppSection.clientes:
        return widget.userName.trim().isEmpty
            ? 'Mis Cobros'
            : 'Bienvenido, ${widget.userName.trim()}';
      case AppSection.administrarClientes:
        return 'Administrar Clientes';
      case AppSection.vencidas:
        return 'Cuotas Vencidas';
      case AppSection.rutas:
        return 'Rutas: Abrir y Cerrar';
      case AppSection.trabajadores:
        return 'Trabajadores';
    }
  }

  void _ir(AppSection seccion) {
    setState(() => _drawerAbierto = false);
    if (seccion == AppSection.clientes ||
        seccion == AppSection.vencidas ||
        seccion == AppSection.resumen) {
      widget.onSelectTab?.call(AppTab.values.firstWhere(
        (t) => t.name == seccion.name,
      ));
    }
    widget.onSelectSection?.call(seccion);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final escritorio = constraints.maxWidth >= 900;

        final contenido = Column(
          children: [
            _barraSuperior(),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  escritorio ? 24 : 16,
                  16,
                  escritorio ? 24 : 16,
                  escritorio ? 24 : 96,
                ),
                child: widget.child,
              ),
            ),
          ],
        );

        if (escritorio) {
          return Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 288,
                  child: _menuLateral(escritorio: true),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: contenido),
              ],
            ),
          );
        }

        return Scaffold(
          body: Stack(
            children: [
              contenido,
              if (_drawerAbierto) ...[
                Positioned.fill(
                  child: GestureDetector(
                    onTap: () => setState(() => _drawerAbierto = false),
                    child: Container(color: Colors.black.withValues(alpha: 0.45)),
                  ),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  left: 0,
                  width: MediaQuery.of(context).size.width * 0.82,
                  child: _menuLateral(escritorio: false),
                ),
              ],
            ],
          ),
          bottomNavigationBar: _tabsInferiores(),
        );
      },
    );
  }

  Widget _barraSuperior() {
    final esRutas = widget.section == AppSection.rutas;
    final topPad = MediaQuery.of(context).padding.top;
    return Container(
      height: 56 + topPad,
      padding: EdgeInsets.fromLTRB(8, topPad, 8, 0),
      color: esRutas ? AppColors.headerRutas : AppColors.header,
      child: Row(
        children: [
          if (MediaQuery.of(context).size.width < 900)
            IconButton(
              icon: const Icon(Icons.menu, color: Colors.white),
              onPressed: () => setState(() => _drawerAbierto = true),
            ),
          Expanded(
            child: Text(
              _titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (widget.onRefresh != null)
            IconButton(
              icon: const Icon(Icons.refresh, color: Colors.white),
              onPressed: widget.onRefresh,
            ),
        ],
      ),
    );
  }

  Widget _menuLateral({required bool escritorio}) {
    final items = widget.esAdmin
        ? <Widget>[
            _ItemMenu(
              icono: Icons.manage_accounts_outlined,
              color: const Color(0xFF9333EA),
              texto: 'Trabajadores',
              activo: widget.section == AppSection.trabajadores,
              onTap: () => _ir(AppSection.trabajadores),
            ),
            _ItemMenu(
              icono: Icons.calendar_month_outlined,
              color: const Color(0xFFD97706),
              texto: 'Rutas: Abrir y Cerrar',
              activo: widget.section == AppSection.rutas,
              onTap: () => _ir(AppSection.rutas),
            ),
            _ItemMenu(
              icono: Icons.person_add_alt,
              color: const Color(0xFF059669),
              texto: 'Registrar Cliente',
              onTap: () {
                setState(() => _drawerAbierto = false);
                widget.onAbrirCliente?.call();
              },
            ),
            _ItemMenu(
              icono: Icons.groups_outlined,
              color: const Color(0xFF2563EB),
              texto: 'Administrar Clientes',
              activo: widget.section == AppSection.administrarClientes,
              onTap: () => _ir(AppSection.administrarClientes),
            ),
            _ItemMenu(
              icono: Icons.menu_book_outlined,
              color: const Color(0xFF92400E),
              texto: 'Cliente Anterior',
              onTap: () {
                setState(() => _drawerAbierto = false);
                widget.onAbrirClienteAnterior?.call();
              },
            ),
            _ItemMenu(
              icono: Icons.bar_chart_rounded,
              color: const Color(0xFF047857),
              texto: 'Resumen del Día',
              activo: widget.section == AppSection.resumen,
              onTap: () => _ir(AppSection.resumen),
            ),
          ]
        : <Widget>[
            _ItemMenu(
              icono: Icons.people_alt_outlined,
              color: AppColors.header,
              texto: 'Mis Cobros',
              activo: widget.section == AppSection.clientes,
              onTap: () => _ir(AppSection.clientes),
            ),
            _ItemMenu(
              icono: Icons.bar_chart_rounded,
              color: const Color(0xFF2E7D32),
              texto: 'Resumen del Día',
              activo: widget.section == AppSection.resumen,
              onTap: () => _ir(AppSection.resumen),
            ),
          ];

    final topPad = MediaQuery.of(context).padding.top;
    final avatarUrl = (widget.userAvatarUrl != null && widget.userAvatarUrl!.isNotEmpty)
        ? widget.userAvatarUrl
        : SessionGlobal.avatarUrl;

    return Material(
      color: Colors.white,
      child: Column(
          children: [
            Container(
              width: double.infinity,
              color: AppColors.drawerHeader,
              padding: EdgeInsets.fromLTRB(20, 20 + topPad, 20, 16),
              child: InkWell(
                onTap: () {
                  setState(() => _drawerAbierto = false);
                  widget.onPerfil?.call();
                },
                borderRadius: BorderRadius.circular(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 28,
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.drawerHeader,
                          child: avatarUrl != null && avatarUrl.isNotEmpty
                              ? ClipOval(
                                  child: Image.network(
                                    avatarUrl,
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Icon(
                                      Icons.person,
                                      size: 32,
                                      color: AppColors.drawerHeader,
                                    ),
                                  ),
                                )
                              : const Icon(Icons.person, size: 32),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.userName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (widget.userEmail != null &&
                                  widget.userEmail!.isNotEmpty)
                                Text(
                                  widget.userEmail!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              Text(
                                'Rol: ${widget.esAdmin ? 'Administrador' : 'Cobrador'}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              if (!widget.esAdmin)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    widget.rutasAsignadas.isNotEmpty
                                        ? 'Rutas: ${widget.rutasAsignadas.join(', ')}'
                                        : 'Sin rutas abiertas',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.only(top: 10),
                      decoration: const BoxDecoration(
                        border: Border(
                          top: BorderSide(color: Color(0x26FFFFFF)),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Editar perfil',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.underline,
                              decorationColor: Colors.white,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: Colors.white70,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: items,
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout, color: AppColors.rojo),
              title: const Text(
                'Cerrar sesión',
                style: TextStyle(color: AppColors.rojo, fontWeight: FontWeight.w600),
              ),
              onTap: widget.onCerrarSesion,
            ),
          ],
        ),
    );
  }

  Widget _tabsInferiores() {
    final secciones = <AppTab, ({IconData icono, String etiqueta, int badge})>{
      AppTab.clientes: (icono: Icons.people_alt_outlined, etiqueta: 'Clientes', badge: 0),
      AppTab.vencidas: (
        icono: Icons.warning_amber_rounded,
        etiqueta: 'Vencidas',
        badge: widget.vencidasCount
      ),
      AppTab.resumen: (icono: Icons.trending_up_rounded, etiqueta: 'Resumen', badge: 0),
    };

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.borde)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: secciones.entries.map((e) {
              final activo = widget.tab == e.key;
              final datos = e.value;
              return Expanded(
                child: InkWell(
                  onTap: () => widget.onSelectTab?.call(e.key),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: activo
                                  ? const Color(0xFFDCE6F9)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Icon(
                              datos.icono,
                              size: 22,
                              color: activo
                                  ? AppColors.texto
                                  : const Color(0xFF64748B),
                            ),
                          ),
                          if (datos.badge > 0)
                            Positioned(
                              top: -4,
                              right: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.rojo,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${datos.badge}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        datos.etiqueta,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: activo ? FontWeight.bold : FontWeight.w500,
                          color: activo ? AppColors.texto : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}

class _ItemMenu extends StatelessWidget {
  final IconData icono;
  final Color color;
  final String texto;
  final bool activo;
  final VoidCallback onTap;

  const _ItemMenu({
    required this.icono,
    required this.color,
    required this.texto,
    required this.onTap,
    this.activo = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        color: activo ? const Color(0xFFEFF6FF) : Colors.transparent,
        child: Row(
          children: [
            Icon(icono, size: 20, color: color),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                texto,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: activo ? FontWeight.w600 : FontWeight.w500,
                  color: activo ? const Color(0xFF1E3A8A) : const Color(0xFF334155),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
