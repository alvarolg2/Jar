import 'dart:ui';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:jar/app/app.locator.dart';
import 'package:jar/services/ai_label_parser_service.dart';
import 'package:jar/models/parsed_label_data.dart';

class LabelParserService {
  /// Claves de otros campos y texto de cabeceras/direcciones que nunca deben
  /// confundirse con una descripción.
  static final RegExp _fieldKeyRegex = RegExp(
    r'\b(quant|qty|cantidad|customer|gtin|sscc|batch|order|vendor|serie|'
    r'partida|page|net|gross|peso|fecha|date|pal|plt|pallets?|desc|lot|lote|'
    r'material|code|codigo|código|ref|art|nave|km|calle|ctra|ctra|carretera|'
    r'avenida|paseo|camino|ronda|polig|poligono|polígono|industrial)\b'
    r'|descrip|denominaci|d[ée]signation|libell',
    caseSensitive: false,
  );

  static final RegExp _hasNoLetters = RegExp(r'^[^A-Za-zÁÉÍÓÚÜÑáéíóúüñ]*$');
  static final RegExp _palletValue =
      RegExp(r'\b\d+\s*[/|\\]?\s*(pal|plt)\b', caseSensitive: false);
  static final RegExp _barcodePayload = RegExp(r'\(\d{2,4}\)\s*\d{6,}|\d{8,}');
  static final RegExp _dateOnly = RegExp(r'^\d{1,2}[./-]\d{1,2}[./-]\d{2,4}$');

  ParsedLabelData parseRecognizedText(RecognizedText recognizedText) {
    final productKeys = [
      'Material Code',
      'Material',
      'Código',
      'Code',
      'Ref',
      'Art.'
    ];
    final lotKeys = ['Batch', 'Lote', 'Lot', 'Partida', 'Serie', 'B.'];
    final descKeys = [
      'Description',
      'Desc',
      'Descripción',
      'Denominación',
      'Désignation',
      'Libellé'
    ];

    List<TextLine> allLines = _getAllLines(recognizedText);

    String? foundProduct;
    String? foundLot;
    String? foundDescription;
    String? foundPallets;
    Rect? productLabelRect;

    final productResult = _findValueSmart(allLines, productKeys);
    foundProduct = productResult?.value;
    productLabelRect = productResult?.labelRect;

    final lotResult = _findValueSmart(allLines, lotKeys);
    foundLot = lotResult?.value;

    if (productLabelRect != null) {
      foundDescription = _findDescriptionNearProduct(
        allLines,
        productLabelRect,
        foundProduct,
        foundLot,
      );
    }
    if (foundDescription == null) {
      final descResult = _findValueSmart(allLines, descKeys);
      foundDescription = descResult?.value;
    }

    foundPallets = _findPalletsGlobal(recognizedText);

    return ParsedLabelData(
      product: _cleanValue(foundProduct),
      description: _cleanDescription(foundDescription),
      lot: _cleanValue(foundLot),
      pallets: _cleanValue(foundPallets),
    );
  }

  Future<ParsedLabelData?> parseWithAi(String rawText) async {
    final aiService = locator<AiLabelParserService>();
    return await aiService.parseWithAi(rawText);
  }

  /// Fusiona el resultado de la IA sobre el calculado offline, descartando
  /// los valores de la IA que no sean plausibles (la IA trabaja solo sobre el
  /// texto plano, sin la información de layout, y puede devolver claves de
  /// otros campos o números en lugar de la descripción real).
  ParsedLabelData mergeAiResult(ParsedLabelData base, ParsedLabelData? ai) {
    if (ai == null) return base;
    final aiDescription = ai.description;
    final descriptionPlausible = aiDescription != null &&
        _looksLikeDescription(aiDescription,
            product: base.product, lot: base.lot);
    final aiPallets = ai.pallets;
    final palletsValid = aiPallets != null && int.tryParse(aiPallets) != null;
    return ParsedLabelData(
      product: ai.product?.trim() ?? base.product,
      description: descriptionPlausible ? aiDescription : base.description,
      lot: ai.lot?.trim() ?? base.lot,
      pallets: palletsValid ? aiPallets : base.pallets,
    );
  }

  /// Busca la descripción en la(s) fila(s) del código de producto: suele estar
  /// en la columna derecha de la misma fila o justo debajo, ignorando líneas
  /// que en realidad son otros campos (Quant:, fechas, pallets, códigos de
  /// barras...) y admitiendo descripciones multilínea contiguas.
  String? _findDescriptionNearProduct(
    List<TextLine> lines,
    Rect productRect,
    String? product,
    String? lot,
  ) {
    final rows = _groupLinesInRows(lines);

    int? productRow;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].any((l) => l.boundingBox == productRect)) {
        productRow = i;
        break;
      }
    }
    if (productRow == null) {
      double best = double.infinity;
      for (var i = 0; i < rows.length; i++) {
        final dy = (rows[i]
                        .map((l) => l.boundingBox.center.dy)
                        .reduce((a, b) => a + b) /
                    rows[i].length -
                productRect.center.dy)
            .abs();
        if (dy < best) {
          best = dy;
          productRow = i;
        }
      }
    }
    if (productRow == null) return null;

    String? description;
    Rect? descriptionRect;
    final maxRows = rows.length < productRow + 4 ? rows.length : productRow + 4;
    for (var r = productRow; r < maxRows; r++) {
      final descBefore = description;
      var appendedThisRow = false;
      for (final line in rows[r]) {
        if (line.boundingBox == productRect) continue;
        if (!_looksLikeDescription(line.text, product: product, lot: lot)) {
          continue;
        }
        if (description == null) {
          description = line.text;
          descriptionRect = line.boundingBox;
          appendedThisRow = true;
        } else if (_overlapsHorizontally(descriptionRect!, line.boundingBox)) {
          description = '$description ${line.text}';
          descriptionRect = _unionRect(descriptionRect, line.boundingBox);
          appendedThisRow = true;
        }
      }
      if (descBefore != null && !appendedThisRow) break;
    }
    return description;
  }

  bool _overlapsHorizontally(Rect a, Rect b) =>
      a.left < b.right && a.right > b.left;

  bool _looksLikeDescription(String text, {String? product, String? lot}) {
    final t = text.trim();
    if (t.length < 3) return false;
    if (_hasNoLetters.hasMatch(t)) return false;
    if (_fieldKeyRegex.hasMatch(t)) return false;
    if (_palletValue.hasMatch(t)) return false;
    if (_barcodePayload.hasMatch(t)) return false;
    if (_dateOnly.hasMatch(t)) return false;
    if (product != null && t.toLowerCase() == product.trim().toLowerCase()) {
      return false;
    }
    if (lot != null && t.toLowerCase() == lot.trim().toLowerCase()) {
      return false;
    }
    return true;
  }

  /// Agrupa líneas OCR en filas visuales: una línea pertenece a una fila si su
  /// centro vertical está a menos de media altura de la primera línea de la
  /// fila (ancla fija para no "arrastrar" la fila hacia abajo).
  List<List<TextLine>> _groupLinesInRows(List<TextLine> lines) {
    final sorted = [...lines]..sort(
        (a, b) => a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy));

    final rows = <List<TextLine>>[];
    for (final line in sorted) {
      final dy = line.boundingBox.center.dy;
      List<TextLine>? target;
      for (final row in rows) {
        final anchor = row.first.boundingBox.center.dy;
        final h = row.first.boundingBox.height;
        if ((anchor - dy).abs() <= h * 0.5) {
          target = row;
          break;
        }
      }
      if (target == null) {
        rows.add([line]);
      } else {
        target.add(line);
      }
    }
    for (final row in rows) {
      row.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
    }
    return rows;
  }

  Rect _unionRect(Rect? a, Rect b) {
    if (a == null) return b;
    return Rect.fromLTRB(
      a.left < b.left ? a.left : b.left,
      a.top < b.top ? a.top : b.top,
      a.right > b.right ? a.right : b.right,
      a.bottom > b.bottom ? a.bottom : b.bottom,
    );
  }

  _ResultWithRect? _findValueSmart(List<TextLine> lines, List<String> keys) {
    for (var line in lines) {
      String text = line.text.trim();

      bool isKey =
          keys.any((k) => text.toLowerCase().contains(k.toLowerCase()));

      if (isKey) {
        String cleanText = text;
        for (var k in keys) {
          cleanText = cleanText.replaceAll(RegExp(k, caseSensitive: false), '');
        }
        cleanText = cleanText.replaceAll(RegExp(r'[:\.\-]'), '').trim();

        if (cleanText.length > 2) {
          return _ResultWithRect(cleanText, line.boundingBox);
        }

        TextLine? rightNeighbor =
            _findNearestNeighbor(line, lines, SearchDirection.right);
        if (rightNeighbor != null) {
          return _ResultWithRect(rightNeighbor.text, line.boundingBox);
        }

        TextLine? bottomNeighbor =
            _findNearestNeighbor(line, lines, SearchDirection.below);
        if (bottomNeighbor != null) {
          return _ResultWithRect(bottomNeighbor.text, line.boundingBox);
        }
      }
    }
    return null;
  }

  TextLine? _findNearestNeighbor(
      TextLine target, List<TextLine> allLines, SearchDirection direction) {
    TextLine? bestMatch;
    double minDistance = double.infinity;
    Rect tRect = target.boundingBox;

    final double relativeHeight = tRect.height;

    for (var candidate in allLines) {
      if (candidate == target) continue;
      Rect cRect = candidate.boundingBox;

      bool isCandidate = false;
      double distance = double.infinity;

      if (direction == SearchDirection.right) {
        bool sameRow =
            (cRect.center.dy - tRect.center.dy).abs() < (relativeHeight * 1.5);
        bool isRight = cRect.left > tRect.left;

        if (sameRow && isRight) {
          isCandidate = true;
          distance = cRect.left - tRect.right;
        }
      } else {
        bool sameCol =
            (cRect.center.dx - tRect.center.dx).abs() < (tRect.width * 2.0);
        bool isBelow = cRect.top > tRect.bottom;

        if (sameCol && isBelow) {
          isCandidate = true;
          distance = cRect.top - tRect.bottom;
        }
      }
      if (isCandidate &&
          distance >= 0 &&
          distance < (relativeHeight * 3.5) &&
          distance < minDistance) {
        minDistance = distance;
        bestMatch = candidate;
      }
    }
    return bestMatch;
  }

  String? _findPalletsGlobal(RecognizedText text) {
    final palletPattern =
        RegExp(r'(\d+)\s*[\/\|\\]?\s*(?:PAL|PLT)', caseSensitive: false);

    for (var block in text.blocks) {
      for (var line in block.lines) {
        final match = palletPattern.firstMatch(line.text);
        if (match != null && match.group(1) != null) {
          return match.group(1);
        }
      }
    }
    return null;
  }

  List<TextLine> _getAllLines(RecognizedText text) {
    List<TextLine> lines = [];
    for (var block in text.blocks) {
      lines.addAll(block.lines);
    }
    return lines;
  }

  String? _cleanValue(String? text) {
    if (text == null) return null;
    return text.replaceAll(RegExp(r'[^\w\d\-\.\s]'), '').trim();
  }

  String? _cleanDescription(String? text) {
    if (text == null) return null;
    return text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }
}

enum SearchDirection { right, below }

class _ResultWithRect {
  final String value;
  final Rect labelRect;
  _ResultWithRect(this.value, this.labelRect);
}
