import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Formatea un texto numérico con puntos de miles (`150000` -> `150.000`).
String formatearMilesTexto(String raw) {
  var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';
  digits = digits.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write('.');
    buf.write(digits[i]);
  }
  return buf.toString();
}

/// Convierte un texto con puntos de miles a número (`150.000` -> `150000`).
double parseMilesTexto(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  return double.tryParse(digits) ?? 0;
}

/// Formatea dígitos con puntos de miles en tiempo real manteniendo el cursor.
class MilesInputFormatter extends TextInputFormatter {
  const MilesInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cursorOffset = newValue.selection.end;
    var digitsBeforeCursor = 0;
    if (cursorOffset > 0) {
      final safeEnd = cursorOffset.clamp(0, newValue.text.length);
      for (var i = 0; i < safeEnd; i++) {
        final code = newValue.text.codeUnitAt(i);
        if (code >= 48 && code <= 57) digitsBeforeCursor++;
      }
    }

    final formatted = formatearMilesTexto(newValue.text);
    if (formatted.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final totalDigits = formatted.replaceAll('.', '').length;
    final targetDigits = digitsBeforeCursor.clamp(0, totalDigits);

    var newCursor = 0;
    var seenDigits = 0;
    while (newCursor < formatted.length && seenDigits < targetDigits) {
      final code = formatted.codeUnitAt(newCursor);
      if (code >= 48 && code <= 57) seenDigits++;
      newCursor++;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: newCursor),
    );
  }
}

/// Colores y piezas visuales tomadas del mockup "Remix Tu Cobro".
///
/// Este archivo solo contiene presentación: no ejecuta ni altera lógica.
class RemixColors {
  const RemixColors._();

  static const Color fondo = Color(0xFFF4F6FA);
  static const Color azul = Color(0xFF3B82F6);
  static const Color azulLogin = Color(0xFF435B8C);
  static const Color azulLoginOscuro = Color(0xFF364D7C);
  static const Color morado = Color(0xFF6B3FA0);
  static const Color moradoOscuro = Color(0xFF593287);
  static const Color moradoNoche = Color(0xFF261742);
  static const Color moradoHover = Color(0xFF311F54);
  static const Color verde = Color(0xFF43A047);
  static const Color verdeOscuro = Color(0xFF388E3C);
  static const Color gastos = Color(0xFF44618E);
  static const Color gastosOscuro = Color(0xFF38527A);
  static const Color celeste = Color(0xFFBBDDF7);
  static const Color celesteBorde = Color(0xFF9CCBF0);
  static const Color drawer = Color(0xFF4E6893);
  static const Color drawerOscuro = Color(0xFF3E557B);
  static const Color texto = Color(0xFF0F172A);
  static const Color textoSuave = Color(0xFF64748B);
  static const Color textoTenue = Color(0xFF94A3B8);
  static const Color borde = Color(0xFFE2E8F0);
  static const Color bordeSuave = Color(0xFFEAEFF5);
  static const Color caja = Color(0xFFF4F6FA);
  static const Color ambarFondo = Color(0xFFFEF3C7);
  static const Color ambarTexto = Color(0xFF92400E);
}

/// Tarjeta blanca redondeada con borde suave (rounded-2xl del zip).
class RemixCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color;
  final Color? borderColor;

  const RemixCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.radius = 20,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? RemixColors.borde),
      ),
      child: child,
    );
  }
}

/// Caja gris/celeste para métricas y desgloses (bg-[#F4F6FA] del zip).
class RemixStatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool alignEnd;
  final Color? color;

  const RemixStatBox({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.alignEnd = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color ?? RemixColors.caja,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment:
            alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: RemixColors.textoSuave,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            textAlign: alignEnd ? TextAlign.end : TextAlign.start,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: valueColor ?? RemixColors.texto,
            ),
          ),
        ],
      ),
    );
  }
}

/// Encabezado de acordeón con fondo oscuro (Abrir/Cerrar del zip).
class RemixAccordionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool expanded;
  final VoidCallback onTap;
  final Color color;

  const RemixAccordionHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.expanded,
    required this.onTap,
    this.color = RemixColors.moradoNoche,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.15)),
                ),
                child: Icon(icon, color: const Color(0xFFE9D5FF), size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFE9D5FF),
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(
                  Icons.keyboard_arrow_down,
                  color: Color(0xFFE9D5FF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal reutilizable con cabecera, subtítulo y botón cerrar.
class RemixModalCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  final VoidCallback onClose;

  const RemixModalCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: RemixColors.texto,
                            ),
                          ),
                          if (subtitle != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                subtitle!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: RemixColors.textoSuave,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: onClose,
                      icon: const Icon(
                        Icons.close,
                        size: 20,
                        color: RemixColors.textoSuave,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: RemixColors.bordeSuave),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Abre un modal con el estilo del mockup y devuelve el resultado del pop.
Future<T?> showRemixModal<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: const Color(0x881E293B),
    builder: (ctx) => RemixModalCard(
      title: title,
      subtitle: subtitle,
      onClose: () => Navigator.pop(ctx),
      child: builder(ctx),
    ),
  );
}

/// Botón principal tipo zip (altura 46–52, esquinas 12–16).
class RemixButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final Color color;
  final Color foreground;
  final IconData? icon;
  final double height;
  final double radius;

  const RemixButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.color = RemixColors.morado,
    this.foreground = Colors.white,
    this.icon,
    this.height = 48,
    this.radius = 14,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: foreground,
          disabledBackgroundColor: color.withValues(alpha: 0.4),
          disabledForegroundColor: foreground.withValues(alpha: 0.8),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
        ),
        onPressed: onPressed,
        icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 18),
        label: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
    );
  }
}

/// Decoración de campo de texto con el estilo del zip.
InputDecoration remixInput({
  String? label,
  String? hint,
  IconData? icon,
  Widget? suffix,
  String? counterText,
}) {
  OutlineInputBorder border(Color color, [double width = 1]) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: icon == null ? null : Icon(icon),
    suffixIcon: suffix,
    counterText: counterText,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    border: border(RemixColors.borde),
    enabledBorder: border(RemixColors.borde),
    focusedBorder: border(RemixColors.azul, 2),
    errorBorder: border(const Color(0xFFE53935)),
    focusedErrorBorder: border(const Color(0xFFE53935), 2),
  );
}

/// Etiqueta pequeña en mayúsculas sobre un campo o sección.
class RemixLabel extends StatelessWidget {
  final String text;
  const RemixLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Color(0xFF334155),
        ),
      ),
    );
  }
}
