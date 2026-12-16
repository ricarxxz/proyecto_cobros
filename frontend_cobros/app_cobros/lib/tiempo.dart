/// Fecha y hora de Colombia (UTC-5, sin horario de verano).
///
/// El backend guarda los instantes en UTC (naive, sin sufijo); aquí se
/// convierten a hora colombiana y se muestran en formato de 12 horas, sin
/// segundos.
const Duration _desfaseColombia = Duration(hours: -5);

const List<String> _diasSemana = [
  'lunes',
  'martes',
  'miércoles',
  'jueves',
  'viernes',
  'sábado',
  'domingo',
];

/// Ahora en hora de Colombia.
DateTime ahoraColombia() => DateTime.now().toUtc().add(_desfaseColombia);

String _dos(int n) => n.toString().padLeft(2, '0');

/// Interpreta un valor ISO como UTC (salvo fechas puras) y lo pasa a Colombia.
DateTime? _aColombia(dynamic valor) {
  if (valor == null) return null;
  if (valor is DateTime) {
    return valor.toUtc().add(_desfaseColombia);
  }
  var texto = '$valor'.trim();
  if (texto.isEmpty) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(texto)) {
    return DateTime.tryParse(texto);
  }
  if (!texto.endsWith('Z') &&
      !texto.contains('+') &&
      !RegExp(r'-\d{2}:\d{2}$').hasMatch(texto)) {
    texto = '${texto}Z';
  }
  final fecha = DateTime.tryParse(texto);
  return fecha?.toUtc().add(_desfaseColombia);
}

/// dd/mm/aaaa de Colombia.
String fechaColombia(dynamic valor) {
  final fecha = _aColombia(valor);
  if (fecha == null) return '$valor';
  return '${_dos(fecha.day)}/${_dos(fecha.month)}/${fecha.year}';
}

/// hh:mm a. m. / p. m. de Colombia, sin segundos.
String horaColombia(dynamic valor) {
  final fecha = _aColombia(valor);
  if (fecha == null) return '';
  final hora12 = fecha.hour % 12 == 0 ? 12 : fecha.hour % 12;
  final sufijo = fecha.hour < 12 ? 'a. m.' : 'p. m.';
  return '$hora12:${_dos(fecha.minute)} $sufijo';
}

/// Fecha y hora juntas: dd/mm/aaaa · hh:mm a. m.
String fechaHoraColombia(dynamic valor) {
  final fecha = _aColombia(valor);
  if (fecha == null) return '$valor';
  return '${fechaColombia(valor)} · ${horaColombia(valor)}';
}

/// Nombre del día de la semana en Colombia.
String diaSemanaColombia([DateTime? fecha]) {
  final valor = fecha ?? ahoraColombia();
  return _diasSemana[valor.weekday - 1];
}

/// Clave de ruta del día en Colombia (sin tildes: lunes..domingo).
String diaClaveColombia([DateTime? fecha]) {
  const claves = [
    'lunes',
    'martes',
    'miercoles',
    'jueves',
    'viernes',
    'sabado',
    'domingo',
  ];
  final valor = fecha ?? ahoraColombia();
  return claves[valor.weekday - 1];
}

/// Fecha actual en Colombia en formato ISO yyyy-mm-dd.
String fechaIsoColombia([DateTime? fecha]) {
  final valor = fecha ?? ahoraColombia();
  return '${valor.year}-${_dos(valor.month)}-${_dos(valor.day)}';
}

/// Fecha larga con día: "martes, 15/12/2026".
String fechaLargaColombia([DateTime? fecha]) {
  final valor = fecha ?? ahoraColombia();
  return '${diaSemanaColombia(valor)}, ${_dos(valor.day)}/${_dos(valor.month)}/${valor.year}';
}

/// Hora actual de Colombia en 12 horas, sin segundos.
String horaActualColombia() => horaColombia(DateTime.now());
