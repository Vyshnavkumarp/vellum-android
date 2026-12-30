import '../database/vellum_database.dart';

class MarkdownExporter {
  static const List<String> _colorNames = [
    'Amber Gold',
    'Sage Leaf',
    'Terracotta Rose',
    'Cerulean Ink',
  ];

  static String exportBookNotes({
    required Book book,
    required List<Highlight> highlights,
    required List<InkStroke> inkStrokes,
  }) {
    final buf = StringBuffer();
    final nowIso = DateTime.now().toIso8601String();

    buf.writeln('---');
    buf.writeln('title: "${_escapeYaml(book.title)}"');
    buf.writeln('author: "${_escapeYaml(book.author)}"');
    buf.writeln('genre: "${_escapeYaml(book.genre)}"');
    buf.writeln('format: ${book.format.toUpperCase()}');
    buf.writeln('progress: ${(book.progress * 100).toStringAsFixed(1)}%');
    buf.writeln('exported_at: $nowIso');
    buf.writeln('source: Vellum Reading Sanctuary');
    buf.writeln('---');
    buf.writeln();
    buf.writeln('# ${book.title}');
    buf.writeln('**Author:** ${book.author} · **Genre:** ${book.genre}');
    buf.writeln();

    if (highlights.isEmpty && inkStrokes.isEmpty) {
      buf.writeln('_No annotations recorded yet._');
      return buf.toString();
    }

    if (highlights.isNotEmpty) {
      buf.writeln('## Highlights & Margin Notes (${highlights.length})');
      buf.writeln();

      final grouped = <int, List<Highlight>>{};
      for (final h in highlights) {
        grouped.putIfAbsent(h.pageNumber, () => []).add(h);
      }

      final sortedPages = grouped.keys.toList()..sort();
      for (final page in sortedPages) {
        buf.writeln('### Page ${page + 1}');
        buf.writeln();
        for (final h in grouped[page]!) {
          final colorName =
              _colorNames[h.colorIndex.clamp(0, _colorNames.length - 1)];
          final anchor =
              h.cfiAnchor != null ? ' · Anchor: `${h.cfiAnchor}`' : '';
          buf.writeln('- **[$colorName]**$anchor');
          buf.writeln('  > ${h.selectedText.replaceAll('\n', '\n  > ')}');
          if (h.note != null && h.note!.trim().isNotEmpty) {
            buf.writeln();
            buf.writeln('  **Note:** ${h.note!.trim()}');
          }
          buf.writeln();
        }
      }
    }

    if (inkStrokes.isNotEmpty) {
      final pagesWithInk = inkStrokes.map((s) => s.pageNumber + 1).toSet().toList()
        ..sort();
      buf.writeln('## Stylus Vector Ink Summary');
      buf.writeln();
      buf.writeln(
        '- **Total Strokes:** ${inkStrokes.length} (stored in normalized `[0, 1]` page coordinates)',
      );
      buf.writeln(
        '- **Annotated Pages:** ${pagesWithInk.map((p) => 'p.$p').join(', ')}',
      );
      buf.writeln();
    }

    return buf.toString();
  }

  static String _escapeYaml(String value) =>
      value.replaceAll('"', '\\"').replaceAll('\n', ' ');
}
