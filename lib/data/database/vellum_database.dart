import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'vellum_database.g.dart';

class Books extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get author => text()();
  TextColumn get genre => text()();
  TextColumn get format => text()(); // 'pdf' or 'epub'
  TextColumn get filePath => text()();
  TextColumn get coverColorHex => text().withDefault(const Constant('#2C241E'))();
  TextColumn get spineAccentHex => text().withDefault(const Constant('#C9A96E'))();
  IntColumn get totalPages => integer().withDefault(const Constant(1))();
  IntColumn get currentPage => integer().withDefault(const Constant(0))();
  RealColumn get progress => real().withDefault(const Constant(0.0))();
  DateTimeColumn get lastReadAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  BoolColumn get isSample => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

class Highlights extends Table {
  TextColumn get id => text()();
  TextColumn get bookId => text().references(Books, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageNumber => integer()();
  TextColumn get cfiAnchor => text().nullable()();
  TextColumn get selectedText => text()();
  TextColumn get note => text().nullable()();
  IntColumn get colorIndex => integer().withDefault(const Constant(0))(); // 0..3
  TextColumn get rectsJson => text().withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class InkStrokes extends Table {
  TextColumn get id => text()();
  TextColumn get bookId => text().references(Books, #id, onDelete: KeyAction.cascade)();
  IntColumn get pageNumber => integer()();
  IntColumn get colorArgb => integer()();
  RealColumn get strokeWidth => real().withDefault(const Constant(2.5))();
  TextColumn get brushType => text().withDefault(const Constant('pen'))();
  TextColumn get pointsJson => text()(); // Normalized [0, 1] points
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {id};
}

class NormalizedRect {
  final double left;
  final double top;
  final double right;
  final double bottom;

  const NormalizedRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  Map<String, dynamic> toJson() => {
        'l': left,
        't': top,
        'r': right,
        'b': bottom,
      };

  factory NormalizedRect.fromJson(Map<String, dynamic> json) => NormalizedRect(
        left: (json['l'] as num).toDouble(),
        top: (json['t'] as num).toDouble(),
        right: (json['r'] as num).toDouble(),
        bottom: (json['b'] as num).toDouble(),
      );

  static List<NormalizedRect> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => NormalizedRect.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String encodeList(List<NormalizedRect> rects) =>
      jsonEncode(rects.map((r) => r.toJson()).toList());
}

class NormalizedInkPoint {
  final double x;
  final double y;
  final double pressure;
  final int timestampMs;

  const NormalizedInkPoint({
    required this.x,
    required this.y,
    this.pressure = 0.5,
    this.timestampMs = 0,
  });

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'p': pressure,
        't': timestampMs,
      };

  factory NormalizedInkPoint.fromJson(Map<String, dynamic> json) =>
      NormalizedInkPoint(
        x: (json['x'] as num).toDouble(),
        y: (json['y'] as num).toDouble(),
        pressure: (json['p'] as num?)?.toDouble() ?? 0.5,
        timestampMs: (json['t'] as num?)?.toInt() ?? 0,
      );

  static List<NormalizedInkPoint> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => NormalizedInkPoint.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static String encodeList(List<NormalizedInkPoint> points) =>
      jsonEncode(points.map((pt) => pt.toJson()).toList());
}

class HighlightSearchResult {
  final Highlight highlight;
  final String bookTitle;
  final String snippet;

  const HighlightSearchResult({
    required this.highlight,
    required this.bookTitle,
    required this.snippet,
  });
}

@DriftDatabase(tables: [Books, Highlights, InkStrokes])
class VellumDatabase extends _$VellumDatabase {
  VellumDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _createFts5Index();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON;');
          await _createFts5Index();
        },
      );

  Future<void> _createFts5Index() async {
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS highlights_fts USING fts5(
        highlight_id UNINDEXED,
        book_id UNINDEXED,
        selected_text,
        note,
        tokenize='unicode61'
      );
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS highlights_ai AFTER INSERT ON highlights BEGIN
        INSERT INTO highlights_fts(highlight_id, book_id, selected_text, note)
        VALUES (new.id, new.book_id, new.selected_text, COALESCE(new.note, ''));
      END;
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS highlights_ad AFTER DELETE ON highlights BEGIN
        DELETE FROM highlights_fts WHERE highlight_id = old.id;
      END;
    ''');

    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS highlights_au AFTER UPDATE ON highlights BEGIN
        DELETE FROM highlights_fts WHERE highlight_id = old.id;
        INSERT INTO highlights_fts(highlight_id, book_id, selected_text, note)
        VALUES (new.id, new.book_id, new.selected_text, COALESCE(new.note, ''));
      END;
    ''');
  }

  // --- Books ---

  Stream<List<Book>> watchAllBooks() {
    return (select(books)
          ..orderBy([
            (t) => OrderingTerm(expression: t.lastReadAt, mode: OrderingMode.desc),
            (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
        .watch();
  }

  Future<List<Book>> getAllBooks() => select(books).get();

  Future<Book?> getBookById(String id) =>
      (select(books)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> upsertBook(BooksCompanion book) =>
      into(books).insertOnConflictUpdate(book);

  Future<void> updateReadingProgress({
    required String bookId,
    required int currentPage,
    required int totalPages,
  }) async {
    final safeTotal = totalPages <= 0 ? 1 : totalPages;
    final progress = ((currentPage + 1) / safeTotal).clamp(0.0, 1.0);
    await (update(books)..where((t) => t.id.equals(bookId))).write(
      BooksCompanion(
        currentPage: Value(currentPage),
        totalPages: Value(safeTotal),
        progress: Value(progress),
        lastReadAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> deleteBook(String bookId) =>
      (delete(books)..where((t) => t.id.equals(bookId))).go();

  // --- Highlights ---

  Stream<List<Highlight>> watchHighlightsForBook(String bookId) {
    return (select(highlights)
          ..where((t) => t.bookId.equals(bookId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageNumber)]))
        .watch();
  }

  Future<List<Highlight>> getHighlightsForBook(String bookId) {
    return (select(highlights)
          ..where((t) => t.bookId.equals(bookId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageNumber)]))
        .get();
  }

  Future<void> insertHighlight(HighlightsCompanion highlight) =>
      into(highlights).insertOnConflictUpdate(highlight);

  Future<void> updateHighlightNote(String highlightId, String? note) async {
    await (update(highlights)..where((t) => t.id.equals(highlightId)))
        .write(HighlightsCompanion(note: Value(note)));
  }

  Future<void> updateHighlightColor(String highlightId, int colorIndex) async {
    await (update(highlights)..where((t) => t.id.equals(highlightId)))
        .write(HighlightsCompanion(colorIndex: Value(colorIndex)));
  }

  Future<void> deleteHighlight(String highlightId) =>
      (delete(highlights)..where((t) => t.id.equals(highlightId))).go();

  Future<List<HighlightSearchResult>> searchHighlightsFts(String rawQuery) async {
    final sanitized = rawQuery
        .trim()
        .replaceAll('"', ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => '"$w"*')
        .join(' ');
    if (sanitized.isEmpty) return [];

    final rows = await customSelect(
      '''
      SELECT h.*, b.title AS book_title,
             snippet(highlights_fts, 2, '[', ']', '...', 18) AS fts_snippet
      FROM highlights_fts f
      JOIN highlights h ON h.id = f.highlight_id
      JOIN books b ON b.id = h.book_id
      WHERE highlights_fts MATCH ?
      ORDER BY bm25(highlights_fts)
      LIMIT 50;
      ''',
      variables: [Variable.withString(sanitized)],
      readsFrom: {highlights, books},
    ).get();

    return rows.map((row) {
      final highlight = Highlight(
        id: row.read<String>('id'),
        bookId: row.read<String>('book_id'),
        pageNumber: row.read<int>('page_number'),
        cfiAnchor: row.readNullable<String>('cfi_anchor'),
        selectedText: row.read<String>('selected_text'),
        note: row.readNullable<String>('note'),
        colorIndex: row.read<int>('color_index'),
        rectsJson: row.read<String>('rects_json'),
        createdAt: row.read<DateTime>('created_at'),
      );
      return HighlightSearchResult(
        highlight: highlight,
        bookTitle: row.read<String>('book_title'),
        snippet: row.read<String>('fts_snippet'),
      );
    }).toList();
  }

  // --- Ink Strokes ---

  Stream<List<InkStroke>> watchInkStrokesForPage(String bookId, int pageNumber) {
    return (select(inkStrokes)
          ..where((t) => t.bookId.equals(bookId) & t.pageNumber.equals(pageNumber))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  Future<List<InkStroke>> getInkStrokesForBook(String bookId) {
    return (select(inkStrokes)
          ..where((t) => t.bookId.equals(bookId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageNumber)]))
        .get();
  }

  Future<void> insertInkStroke(InkStrokesCompanion stroke) =>
      into(inkStrokes).insertOnConflictUpdate(stroke);

  Future<void> deleteInkStroke(String strokeId) =>
      (delete(inkStrokes)..where((t) => t.id.equals(strokeId))).go();

  Future<void> clearInkStrokesForPage(String bookId, int pageNumber) =>
      (delete(inkStrokes)
            ..where(
              (t) => t.bookId.equals(bookId) & t.pageNumber.equals(pageNumber),
            ))
          .go();
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, 'vellum_sanctuary.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
