import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_cobros/remix_ui.dart';
import 'package:app_cobros/tiempo.dart';

void main() {
  group('formatearMilesTexto y parseMilesTexto', () {
    test('formatea numeros con punto de mil', () {
      expect(formatearMilesTexto('0'), '0');
      expect(formatearMilesTexto('500'), '500');
      expect(formatearMilesTexto('1000'), '1.000');
      expect(formatearMilesTexto('150000'), '150.000');
      expect(formatearMilesTexto('1250000'), '1.250.000');
      expect(formatearMilesTexto('005000'), '5.000');
    });

    test('parsea textos formateados a numero', () {
      expect(parseMilesTexto('150.000'), 150000);
      expect(parseMilesTexto('1.250.000'), 1250000);
      expect(parseMilesTexto(''), 0);
    });
  });

  group('MilesInputFormatter', () {
    const formatter = MilesInputFormatter();

    test('agrega punto de mil al escribir y mantiene cursor al final', () {
      const oldVal = TextEditingValue(
        text: '150',
        selection: TextSelection.collapsed(offset: 3),
      );
      const newVal = TextEditingValue(
        text: '1500',
        selection: TextSelection.collapsed(offset: 4),
      );
      final res = formatter.formatEditUpdate(oldVal, newVal);
      expect(res.text, '1.500');
      expect(res.selection.baseOffset, 5);
    });

    test('mantiene el cursor al borrar un digito en el medio', () {
      const oldVal = TextEditingValue(
        text: '150.000',
        selection: TextSelection.collapsed(offset: 3),
      );
      const newVal = TextEditingValue(
        text: '15.000',
        selection: TextSelection.collapsed(offset: 2),
      );
      final res = formatter.formatEditUpdate(oldVal, newVal);
      expect(res.text, '15.000');
      expect(res.selection.baseOffset, 2);
    });
  });

  test('diaClaveColombia usa zona UTC-5 (martes 2026-12-15 21:21 -05:00)', () {
    final utc = DateTime.utc(2026, 12, 16, 2, 21);
    final colombia = utc.add(const Duration(hours: -5));
    expect(diaClaveColombia(colombia), 'martes');
    expect(fechaIsoColombia(colombia), '2026-12-15');
  });
}
