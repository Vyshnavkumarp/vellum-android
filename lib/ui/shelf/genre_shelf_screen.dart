import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../data/database/vellum_database.dart';
import '../../engine/epub/epub_parser.dart';
import '../../engine/optics/optics_theme.dart';
import '../../engine/pdf/pdf_tile_cache.dart';
import '../../state/vellum_providers.dart';
import '../reader/reader_screen.dart';

class GenreShelfScreen extends ConsumerStatefulWidget {
  const GenreShelfScreen({super.key});

  @override
  ConsumerState<GenreShelfScreen> createState() => _GenreShelfScreenState();
}

class _GenreShelfScreenState extends ConsumerState<GenreShelfScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _importing = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importDocument() async {
    setState(() => _importing = true);
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'epub'],
      );
      if (files.isEmpty) return;

      final picked = files.first;
      final sourcePath = picked.path;
      if (sourcePath == null) return;

      final ext = p.extension(sourcePath).toLowerCase().replaceFirst('.', '');
      if (ext != 'pdf' && ext != 'epub') return;

      final docsDir = await getApplicationDocumentsDirectory();
      final libraryDir = Directory(p.join(docsDir.path, 'vellum_library'));
      if (!libraryDir.existsSync()) {
        libraryDir.createSync(recursive: true);
      }

      final id = const Uuid().v4();
      final destPath = p.join(libraryDir.path, '$id.$ext');
      await File(sourcePath).copy(destPath);

      String title = p.basenameWithoutExtension(picked.name);
      String author = 'Imported Volume';
      String genre = ext == 'pdf' ? 'PDF Papers' : 'Literature';
      int totalPages = 1;

      if (ext == 'epub') {
        final parsed = await EpubParser.parseFile(destPath);
        title = parsed.title;
        author = parsed.author;
        genre = parsed.genre;
        totalPages = parsed.paginate().length;
      } else {
        final cache = await PdfTileCache.openFile(destPath);
        totalPages = cache.pageCount;
        cache.dispose();
      }

      const coverPalette = [
        ('#2C241E', '#D4A373'),
        ('#1E2D2F', '#94D2BD'),
        ('#2B2129', '#E09F7D'),
        ('#1F2421', '#C9A96E'),
      ];
      final palette = coverPalette[title.hashCode.abs() % coverPalette.length];

      final db = ref.read(databaseProvider);
      await db.upsertBook(BooksCompanion(
        id: Value(id),
        title: Value(title),
        author: Value(author),
        genre: Value(genre),
        format: Value(ext),
        filePath: Value(destPath),
        coverColorHex: Value(palette.$1),
        spineAccentHex: Value(palette.$2),
        totalPages: Value(totalPages),
        currentPage: const Value(0),
        progress: const Value(0.0),
        isSample: const Value(false),
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import file: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _openBook(Book book, {int? initialPage}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          book: book,
          initialPageOverride: initialPage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(librarySeedProvider);
    final optics = ref.watch(opticsSettingsProvider);
    final theme = VellumOpticsTheme.fromMode(optics.mode);
    final booksAsync = ref.watch(booksStreamProvider);
    final searchQuery = ref.watch(ftsSearchQueryProvider);
    final searchResultsAsync = ref.watch(ftsSearchResultsProvider);

    return Scaffold(
      backgroundColor: theme.background,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'VELLUM',
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 3.2,
                            color: theme.ink,
                          ),
                        ),
                        Text(
                          'The Tactile Reading Sanctuary',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.secondaryInk,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    _OpticsModeQuickChip(theme: theme),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: _importing ? null : _importDocument,
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.ink,
                        foregroundColor: theme.background,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                      icon: _importing
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.background,
                              ),
                            )
                          : const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Import'),
                    ),
                  ],
                ),
              ),
            ),

            // Instant Offline FTS5 Search Bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) =>
                      ref.read(ftsSearchQueryProvider.notifier).setQuery(v),
                  style: TextStyle(color: theme.ink, fontSize: 14),
                  decoration: InputDecoration(
                    hintText: 'Search all highlights & margin notes (FTS5)...',
                    hintStyle: TextStyle(color: theme.secondaryInk, fontSize: 13),
                    prefixIcon: Icon(Icons.search_rounded, color: theme.secondaryInk),
                    suffixIcon: searchQuery.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.close_rounded, color: theme.secondaryInk),
                            onPressed: () {
                              _searchController.clear();
                              ref.read(ftsSearchQueryProvider.notifier).setQuery('');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: theme.surface,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: theme.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: theme.border),
                    ),
                  ),
                ),
              ),
            ),

            // Search Results Panel
            if (searchQuery.trim().isNotEmpty)
              searchResultsAsync.when(
                data: (results) {
                  if (results.isEmpty) {
                    return SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No matching highlights found.',
                          style: TextStyle(color: theme.secondaryInk),
                        ),
                      ),
                    );
                  }
                  return SliverList.builder(
                    itemCount: results.length,
                    itemBuilder: (context, idx) {
                      final r = results[idx];
                      final hlColor = VellumHighlightPalette.colors[
                          r.highlight.colorIndex.clamp(0, 3)];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 4,
                        ),
                        leading: Container(
                          width: 6,
                          height: 40,
                          decoration: BoxDecoration(
                            color: hlColor,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        title: Text(
                          '${r.bookTitle} · p.${r.highlight.pageNumber + 1}',
                          style: TextStyle(
                            color: theme.ink,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        subtitle: Text(
                          r.highlight.selectedText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: theme.secondaryInk, fontSize: 12),
                        ),
                        onTap: () async {
                          final book = await ref
                              .read(databaseProvider)
                              .getBookById(r.highlight.bookId);
                          if (book != null && context.mounted) {
                            _openBook(book, initialPage: r.highlight.pageNumber);
                          }
                        },
                      );
                    },
                  );
                },
                loading: () => const SliverToBoxAdapter(
                  child: Center(child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(),
                  )),
                ),
                error: (e, _) => SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Search error: $e', style: TextStyle(color: theme.ink)),
                  ),
                ),
              ),

            // Genre Digital Shelves
            booksAsync.when(
              data: (books) {
                final byGenre = <String, List<Book>>{};
                for (final b in books) {
                  byGenre.putIfAbsent(b.genre, () => []).add(b);
                }
                final genres = byGenre.keys.toList();

                return SliverList.builder(
                  itemCount: genres.length,
                  itemBuilder: (context, index) {
                    final genre = genres[index];
                    final shelfBooks = byGenre[genre]!;
                    return _GenreShelfRow(
                      genre: genre,
                      books: shelfBooks,
                      theme: theme,
                      onOpenBook: (book) => _openBook(book),
                    );
                  },
                );
              },
              loading: () => const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => SliverFillRemaining(
                child: Center(child: Text('Library error: $e')),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 36)),
          ],
        ),
      ),
    );
  }
}

class _OpticsModeQuickChip extends ConsumerWidget {
  final VellumOpticsTheme theme;
  const _OpticsModeQuickChip({required this.theme});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(opticsSettingsProvider).mode;
    return PopupMenuButton<VellumOpticsMode>(
      tooltip: 'Optics Theme',
      onSelected: (mode) =>
          ref.read(opticsSettingsProvider.notifier).setMode(mode),
      itemBuilder: (_) => VellumOpticsMode.values
          .map((m) => PopupMenuItem(
                value: m,
                child: Text(VellumOpticsTheme.fromMode(m).label),
              ))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: theme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wb_sunny_outlined, size: 16, color: theme.accent),
            const SizedBox(width: 6),
            Text(
              VellumOpticsTheme.fromMode(current).label,
              style: TextStyle(
                color: theme.ink,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GenreShelfRow extends StatelessWidget {
  final String genre;
  final List<Book> books;
  final VellumOpticsTheme theme;
  final ValueChanged<Book> onOpenBook;

  const _GenreShelfRow({
    required this.genre,
    required this.books,
    required this.theme,
    required this.onOpenBook,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              children: [
                Text(
                  genre.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                    color: theme.secondaryInk,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '(${books.length})',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.secondaryInk.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 222,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              scrollDirection: Axis.horizontal,
              itemCount: books.length,
              separatorBuilder: (_, _) => const SizedBox(width: 18),
              itemBuilder: (context, idx) => _TactileBookCover(
                book: books[idx],
                theme: theme,
                onTap: () => onOpenBook(books[idx]),
              ),
            ),
          ),
          // Tactile shelf ledge
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 18),
            height: 6,
            decoration: BoxDecoration(
              color: theme.surface,
              borderRadius: BorderRadius.circular(3),
              border: Border(
                bottom: BorderSide(color: theme.border, width: 1.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TactileBookCover extends StatelessWidget {
  final Book book;
  final VellumOpticsTheme theme;
  final VoidCallback onTap;

  const _TactileBookCover({
    required this.book,
    required this.theme,
    required this.onTap,
  });

  Color _parseHex(String hex, Color fallback) {
    final clean = hex.replaceFirst('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final coverColor = _parseHex(book.coverColorHex, const Color(0xFF2C241E));
    final accentColor = _parseHex(book.spineAccentHex, const Color(0xFFD4A373));

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 142,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Transform(
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateY(-0.08),
              alignment: Alignment.centerLeft,
              child: Container(
                height: 178,
                decoration: BoxDecoration(
                  color: coverColor,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(4),
                    bottomLeft: Radius.circular(4),
                    topRight: Radius.circular(10),
                    bottomRight: Radius.circular(10),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 12,
                      offset: const Offset(4, 6),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    // Book spine crease
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 12,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.black.withValues(alpha: 0.35),
                              Colors.white.withValues(alpha: 0.12),
                              Colors.transparent,
                            ],
                          ),
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(4),
                            bottomLeft: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                    // Foil frame & typography
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: accentColor.withValues(alpha: 0.65),
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              book.format.toUpperCase(),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                                color: accentColor,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            book.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                              color: accentColor,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            book.author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Progress bar
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: book.progress.clamp(0.0, 1.0),
                minHeight: 3,
                backgroundColor: theme.border,
                valueColor: AlwaysStoppedAnimation(theme.accent),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              book.progress > 0
                  ? '${(book.progress * 100).round()}% · p.${book.currentPage + 1}/${book.totalPages}'
                  : '${book.totalPages} pages',
              style: TextStyle(
                fontSize: 11,
                color: theme.secondaryInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
