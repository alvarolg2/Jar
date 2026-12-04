import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:jar/models/parsed_label_data.dart';
import 'package:jar/services/label_parser_service.dart';

TextLine _line(String text, double left, double top, double width) => TextLine(
      text: text,
      elements: [],
      boundingBox: Rect.fromLTWH(left, top, width, 18),
      recognizedLanguages: const [],
      cornerPoints: const [],
      confidence: null,
      angle: null,
    );

RecognizedText _recognized(List<TextLine> lines) => RecognizedText(
      text: lines.map((l) => l.text).join('\n'),
      blocks: [
        TextBlock(
          text: lines.map((l) => l.text).join('\n'),
          lines: lines,
          boundingBox: const Rect.fromLTRB(0, 0, 1020, 1400),
          recognizedLanguages: const [],
          cornerPoints: const [],
        ),
      ],
    );

void main() {
  final service = LabelParserService();

  group('LabelParserService -', () {
    test('etiqueta BA Vidrio: descripción en columna derecha, no el Quant:',
        () {
      // Reproducción del escaneo real de la packing list de BA Vidrio.
      final recognized = _recognized([
        _line('Page 1 / 1', 750, 72, 120),
        _line('Sales Order:', 225, 100, 240),
        _line('Packing List: 7456412', 225, 125, 420),
        _line('From', 80, 148, 50),
        _line('To', 483, 165, 30),
        _line('BA Vidrio, SAU', 80, 178, 160),
        _line('Ctra. Zamora. Km. 5.5', 80, 190, 230),
        _line('E-24192 LEÓN', 80, 202, 150),
        _line('Archenera', 483, 190, 120),
        _line('Nave de La Archenera Logistica,', 483, 203, 360),
        _line('SDad. Co', 483, 216, 120),
        _line('Calle Melilla 4 Nave 19 , Polig.', 483, 229, 380),
        _line('Industrial Los Polvorines', 483, 242, 300),
        _line('Material Code:8123T030BRA01', 82, 236, 290),
        _line('Quant:', 163, 254, 70),
        _line('116,736', 252, 254, 80),
        _line('New Temporada HM319 (AN35/4864)', 462, 257, 300),
        _line('Customer Code: .', 85, 272, 170),
        _line('24 / PAL', 500, 279, 90),
        _line('GTIN: 5604704562274', 130, 330, 220),
        _line('Batch: 0426011008', 125, 352, 190),
        _line('Order:', 125, 374, 80),
        _line('Vendor:', 115, 396, 90),
        _line('Quant.: 116,736', 115, 418, 190),
        _line('(02)05604704562274(37)116736(10)0426011008', 370, 415, 400),
        _line('SSCC', 230, 510, 60),
        _line('Prod.Date', 455, 515, 100),
        _line('056047041164241630', 230, 530, 200),
        _line('12.10.2026', 405, 530, 100),
      ]);

      final parsed = service.parseRecognizedText(recognized);

      expect(parsed.product, '8123T030BRA01');
      expect(parsed.description, 'New Temporada HM319 (AN35/4864)');
      expect(parsed.lot, '0426011008');
      expect(parsed.pallets, '24');
    });

    test('clave Description: explícita sigue funcionando', () {
      final recognized = _recognized([
        _line('Ref: A555', 80, 100, 100),
        _line('Description: MANZANA ROJA', 80, 130, 260),
        _line('Lote: 12345', 80, 160, 120),
      ]);

      final parsed = service.parseRecognizedText(recognized);

      expect(parsed.product, 'A555');
      expect(parsed.description, 'MANZANA ROJA');
      expect(parsed.lot, '12345');
    });

    test('descripción multilínea bajo el producto se concatena', () {
      final recognized = _recognized([
        _line('Material Code: 8123T030BRA01', 80, 100, 300),
        _line('New Temporada HM319', 80, 122, 200),
        _line('AN35/4864', 80, 144, 120),
        _line('Batch: 0426011008', 80, 170, 200),
        _line('12 / PAL', 80, 195, 90),
      ]);

      final parsed = service.parseRecognizedText(recognized);

      expect(parsed.description, 'New Temporada HM319 AN35/4864');
      expect(parsed.pallets, '12');
    });

    test('nunca usa el lote o el producto como descripción', () {
      final recognized = _recognized([
        _line('Ref: A555', 80, 100, 100),
        _line('Lote: 99887766', 80, 126, 160),
      ]);

      final parsed = service.parseRecognizedText(recognized);

      expect(parsed.product, 'A555');
      expect(parsed.description, isNot('A555'));
      expect(parsed.lot, '99887766');
    });

    test('la IA no pisa la descripción offline con basura', () {
      final base = ParsedLabelData(
        product: '8123T030BRA01',
        description: 'New Temporada HM319 (AN35/4864)',
        lot: '0426011008',
        pallets: '24',
      );

      final merged = service.mergeAiResult(
        base,
        ParsedLabelData(
          product: '8123T030BRA01',
          description: 'Quant: 116,736',
          lot: '0426011008',
          pallets: '116,736',
        ),
      );

      expect(merged.description, 'New Temporada HM319 (AN35/4864)');
      expect(merged.pallets, '24');
    });

    test('la IA sí rellena campos que el offline no encontró', () {
      final base = ParsedLabelData(
        product: null,
        description: null,
        lot: null,
        pallets: null,
      );

      final merged = service.mergeAiResult(
        base,
        ParsedLabelData(
          product: ' A555 ',
          description: 'MANZANA ROJA',
          lot: ' 12345 ',
          pallets: '7',
        ),
      );

      expect(merged.product, 'A555');
      expect(merged.description, 'MANZANA ROJA');
      expect(merged.lot, '12345');
      expect(merged.pallets, '7');
    });
  });
}
