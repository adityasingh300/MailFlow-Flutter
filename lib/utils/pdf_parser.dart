import 'package:flutter/foundation.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

class PdfParser {
  static final RegExp _emailRegex = RegExp(
    r'[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}',
    caseSensitive: false,
  );

  /// Extracts unique, lowercased email addresses from plain text.
  static List<String> extractEmailsFromText(String text) {
    if (text.isEmpty) return [];
    final matches = _emailRegex.allMatches(text);
    final uniqueEmails = <String>{};
    for (final match in matches) {
      final email = match.group(0);
      if (email != null) {
        uniqueEmails.add(email.trim().toLowerCase());
      }
    }
    return uniqueEmails.toList();
  }

  /// Extracts all valid email addresses from raw PDF bytes (Web/Desktop/Mobile compatible).
  static Future<List<String>> extractEmailsFromPdfBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return [];
    try {
      final PdfDocument document = PdfDocument(inputBytes: bytes);
      try {
        final PdfTextExtractor extractor = PdfTextExtractor(document);
        final String text = extractor.extractText();
        return extractEmailsFromText(text);
      } finally {
        document.dispose();
      }
    } catch (e) {
      debugPrint('PdfParser error: $e');
      return [];
    }
  }
}
