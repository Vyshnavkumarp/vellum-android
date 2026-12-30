import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/data/database/vellum_database.dart';
import 'package:vellum/data/export/markdown_exporter.dart';
import 'package:vellum/engine/optics/optics_theme.dart';
import 'package:vellum/engine/reflow/pdf_reflow_engine.dart';

void main() {
  group('PdfReflowEngine', () {
    test('strips headers/footers and stitches 2-column hyphenated text', () {
      const blocks = [
        ReflowTextBlock(x: 0.1, y: 0.02, width: 0.8, height: 0.02, text: 'JOURNAL HEADER'),
        ReflowTextBlock(x: 0.08, y: 0.15, width: 0.38, height: 0.02, text: 'First column hy-'),
        ReflowTextBlock(x: 0.08, y: 0.175, width: 0.38, height: 0.02, text: 'phenated text.'),
        ReflowTextBlock(x: 0.54, y: 0.15, width: 0.38, height: 0.02, text: 'Second column'),
        ReflowTextBlock(x: 0.54, y: 0.175, width: 0.38, height: 0.02, text: 'continues here.'),
        ReflowTextBlock(x: 0.48, y: 0.96, width: 0.05, height: 0.02, text: '12'),
      ];

      final out = PdfReflowEngine.reflowBlocksSync(blocks);
      expect(out, hasLength(1));
      expect(
        out.first,
        'First column hyphenated text. Second column continues here.',
      );
    });
  });

  group('VellumDatabase + FTS5', () {
    late VellumDatabase db;

    setUp(() {
      db = VellumDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('persists books, highlights, FTS5 search, and normalized ink strokes', () async {
      await db.upsertBook(const BooksCompanion(
        id: Value('b1'),
        title: Value('Optical Physics'),
        author: Value('A. Turing'),
        genre: Value('Physics & Optics'),
        format: Value('epub'),
        filePath: Value('/tmp/b1.epub'),
        totalPages: Value(10),
      ));

      await db.insertHighlight(const HighlightsCompanion(
        id: Value('h1'),
        bookId: Value('b1'),
        pageNumber: Value(2),
        cfiAnchor: Value('epubcfi(/6/4!/4/2)'),
        selectedText: Value('Refraction bends light across circadian boundaries.'),
        note: Value('Important shader note'),
        colorIndex: Value(1),
      ));

      final results = await db.searchHighlightsFts('circadian');
      expect(results, hasLength(1));
      expect(results.first.bookTitle, 'Optical Physics');
      expect(results.first.highlight.id, 'h1');

      final encodedPoints = NormalizedInkPoint.encodeList(const [
        NormalizedInkPoint(x: 0.1, y: 0.2, pressure: 0.8),
        NormalizedInkPoint(x: 0.5, y: 0.6, pressure: 0.9),
      ]);
      await db.insertInkStroke(InkStrokesCompanion(
        id: const Value('s1'),
        bookId: const Value('b1'),
        pageNumber: const Value(2),
        colorArgb: Value(Colors.black.toARGB32()),
        strokeWidth: const Value(3.0),
        brushType: const Value('pen'),
        pointsJson: Value(encodedPoints),
      ));

      final strokes = await db.getInkStrokesForBook('b1');
      expect(strokes, hasLength(1));
      final decoded = NormalizedInkPoint.decodeList(strokes.first.pointsJson);
      expect(decoded, hasLength(2));
      expect(decoded.first.x, 0.1);
    });
  });

  group('MarkdownExporter & Optics', () {
    test('exports clean Markdown with YAML frontmatter and CFI anchor', () {
      final book = Book(
        id: 'b1',
        title: 'The Tactile Page',
        author: 'Elena Vance',
        genre: 'Design',
        format: 'epub',
        filePath: '/tmp/book.epub',
        coverColorHex: '#2C241E',
        spineAccentHex: '#D4A373',
        totalPages: 12,
        currentPage: 3,
        progress: 0.33,
        lastReadAt: null,
        createdAt: DateTime(2026),
        isSample: true,
      );
      final hl = Highlight(
        id: 'h1',
        bookId: 'b1',
        pageNumber: 0,
        cfiAnchor: 'epubcfi(/6/2!/4/2)',
        selectedText: 'Proportional spreads anchor memory.',
        note: 'Great insight',
        colorIndex: 0,
        rectsJson: '[]',
        createdAt: DateTime(2026),
      );

      final md = MarkdownExporter.exportBookNotes(
        book: book,
        highlights: [hl],
        inkStrokes: const [],
      );
      expect(md, contains('title: "The Tactile Page"'));
      expect(md, contains('**[Amber Gold]**'));
      expect(md, contains('epubcfi(/6/2!/4/2)'));
      expect(md, contains('> Proportional spreads anchor memory.'));
      expect(md, contains('**Note:** Great insight'));
    });

    test('builds ColorFilter for all 4 optics modes', () {
      for (final mode in VellumOpticsMode.values) {
        final filter = VellumOpticsTheme.buildOpticsColorFilter(
          warmth: 0.4,
          contrast: 1.05,
          mode: mode,
        );
        expect(filter, isNotNull);
      }
    });
  });
}
