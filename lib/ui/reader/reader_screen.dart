import 'dart:async';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../data/database/vellum_database.dart';
import '../../engine/epub/epub_parser.dart';
import '../../engine/optics/optics_theme.dart';
import '../../engine/optics/page_curl_stage.dart';
import '../../engine/pdf/pdf_tile_cache.dart';
import '../../engine/stylus/stylus_bridge.dart';
import '../../state/vellum_providers.dart';
import 'notebook_drawer.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  final Book book;
  final int? initialPageOverride;

  const ReaderScreen({
    super.key,
    required this.book,
    this.initialPageOverride,
  });

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin {
  late int _currentPage;
  int _totalPages = 1;
  bool _hudVisible = false;
  bool _twoPageOverride = false;
  bool _twoPageInitialized = false;
  bool _notebookOpen = false;
  bool _glyphHighlightMode = false;

  // Document engines
  List<EpubPage> _epubPages = const [];
  PdfTileCache? _pdfCache;
  bool _loadingDoc = true;
  String? _loadError;

  // Page curl animation
  late final AnimationController _curlController;
  bool _isTurning = false;
  int _targetPage = 0;

  // PDF glyph selection drag
  Offset? _dragStartNorm;
  Offset? _dragEndNorm;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPageOverride ?? widget.book.currentPage;
    _totalPages = widget.book.totalPages;
    _curlController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _currentPage = _targetPage;
            _isTurning = false;
          });
          _curlController.reset();
          _persistProgress();
        }
      });

    _setZenSystemBars(false);
    _loadDocument();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_twoPageInitialized) {
      _twoPageInitialized = true;
      final width = MediaQuery.sizeOf(context).width;
      _twoPageOverride = width > 840;
      _notebookOpen = width > 1080;
    }
  }

  Future<void> _setZenSystemBars(bool showHud) async {
    if (showHud) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  Future<void> _loadDocument() async {
    try {
      if (widget.book.format == 'epub') {
        final content = await EpubParser.parseFile(widget.book.filePath);
        final pages = content.paginate();
        if (!mounted) return;
        setState(() {
          _epubPages = pages;
          _totalPages = pages.length;
          _currentPage = _currentPage.clamp(0, _totalPages - 1);
          _loadingDoc = false;
        });
      } else {
        final cache = await PdfTileCache.openFile(widget.book.filePath);
        if (!mounted) {
          cache.dispose();
          return;
        }
        setState(() {
          _pdfCache = cache;
          _totalPages = cache.pageCount;
          _currentPage = _currentPage.clamp(0, _totalPages - 1);
          _loadingDoc = false;
        });
      }
      _persistProgress();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.toString();
          _loadingDoc = false;
        });
      }
    }
  }

  Future<void> _persistProgress() async {
    await ref.read(databaseProvider).updateReadingProgress(
          bookId: widget.book.id,
          currentPage: _currentPage,
          totalPages: _totalPages,
        );
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _curlController.dispose();
    _pdfCache?.dispose();
    super.dispose();
  }

  void _turnPage(int delta) {
    if (_isTurning || _totalPages <= 1) return;
    final step = _twoPageOverride ? delta * 2 : delta;
    final next = (_currentPage + step).clamp(0, _totalPages - 1);
    if (next == _currentPage) return;

    if (delta > 0) {
      setState(() {
        _targetPage = next;
        _isTurning = true;
      });
      _curlController.forward(from: 0.0);
    } else {
      setState(() => _currentPage = next);
      _persistProgress();
    }
  }

  void _jumpToPage(int page) {
    final clamped = page.clamp(0, _totalPages - 1);
    setState(() => _currentPage = clamped);
    _persistProgress();
  }

  void _toggleHud() {
    setState(() => _hudVisible = !_hudVisible);
    _setZenSystemBars(_hudVisible);
  }

  Future<void> _showCreateHighlightDialog({
    required int pageNumber,
    required String selectedText,
    String? cfiAnchor,
    List<NormalizedRect> rects = const [],
  }) async {
    final noteController = TextEditingController();
    int selectedColor = 0;
    final theme = VellumOpticsTheme.fromMode(
      ref.read(opticsSettingsProvider).mode,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                16,
                20,
                MediaQuery.viewInsetsOf(ctx).bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add Highlight & Note',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: VellumHighlightPalette.colors[selectedColor]
                          .withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      selectedText,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'serif',
                        fontSize: 13,
                        color: theme.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: List.generate(4, (idx) {
                      final active = idx == selectedColor;
                      return GestureDetector(
                        onTap: () => setSheetState(() => selectedColor = idx),
                        child: Container(
                          margin: const EdgeInsets.only(right: 12),
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: VellumHighlightPalette.colors[idx],
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: active ? theme.ink : theme.border,
                              width: active ? 2.5 : 1,
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteController,
                    maxLines: 2,
                    style: TextStyle(color: theme.ink, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Optional margin note...',
                      hintStyle: TextStyle(color: theme.secondaryInk),
                      filled: true,
                      fillColor: theme.background,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: theme.border),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        await ref.read(databaseProvider).insertHighlight(
                              HighlightsCompanion(
                                id: Value(const Uuid().v4()),
                                bookId: Value(widget.book.id),
                                pageNumber: Value(pageNumber),
                                cfiAnchor: Value(cfiAnchor),
                                selectedText: Value(selectedText),
                                note: Value(
                                  noteController.text.trim().isEmpty
                                      ? null
                                      : noteController.text.trim(),
                                ),
                                colorIndex: Value(selectedColor),
                                rectsJson: Value(
                                  NormalizedRect.encodeList(rects),
                                ),
                              ),
                            );
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: theme.ink,
                        foregroundColor: theme.background,
                      ),
                      child: const Text('Save Highlight'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    noteController.dispose();
  }

  void _showOpticsSheet(VellumOpticsTheme theme) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: theme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return Consumer(
          builder: (context, ref, _) {
            final optics = ref.watch(opticsSettingsProvider);
            final notifier = ref.read(opticsSettingsProvider.notifier);
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Circadian Optics & Typography',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: theme.ink,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    children: VellumOpticsMode.values.map((m) {
                      final t = VellumOpticsTheme.fromMode(m);
                      final selected = optics.mode == m;
                      return ChoiceChip(
                        label: Text(t.label),
                        selected: selected,
                        onSelected: (_) => notifier.setMode(m),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text('Warmth', style: TextStyle(color: theme.ink)),
                      Expanded(
                        child: Slider(
                          value: optics.warmth,
                          onChanged: notifier.setWarmth,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text('Contrast', style: TextStyle(color: theme.ink)),
                      Expanded(
                        child: Slider(
                          value: optics.contrast,
                          min: 0.8,
                          max: 1.35,
                          onChanged: notifier.setContrast,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text('Text Size', style: TextStyle(color: theme.ink)),
                      Expanded(
                        child: Slider(
                          value: optics.fontSize,
                          min: 14,
                          max: 24,
                          onChanged: notifier.setFontSize,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final optics = ref.watch(opticsSettingsProvider);
    final theme = VellumOpticsTheme.fromMode(optics.mode);
    final stylusConfig = ref.watch(stylusConfigProvider);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 600;
    final isTablet = screenWidth >= 840;

    return Scaffold(
      backgroundColor: theme.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // GPU-level 4x5 ColorMatrix Optics wrapper
          ColorFiltered(
            colorFilter: VellumOpticsTheme.buildOpticsColorFilter(
              warmth: optics.warmth,
              contrast: optics.contrast,
              mode: optics.mode,
            ),
            child: Row(
              children: [
                Expanded(
                  child: _loadingDoc
                      ? const Center(child: CircularProgressIndicator())
                      : _loadError != null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(
                                  'Failed to open document:\n$_loadError',
                                  style: TextStyle(color: theme.ink),
                                ),
                              ),
                            )
                          : _buildReadingStage(
                              theme: theme,
                              optics: optics,
                              stylusConfig: stylusConfig,
                              isCompact: isCompact,
                            ),
                ),
                if (_notebookOpen && isTablet)
                  SizedBox(
                    width: 340,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: theme.border)),
                      ),
                      child: NotebookDrawer(
                        book: widget.book,
                        theme: theme,
                        onJumpToPage: _jumpToPage,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Edge-to-Edge Floating Zen HUD (top bar + bottom stylus/progress bar)
          if (_hudVisible) ...[
            Positioned(
              top: 0,
              left: 0,
              right: (_notebookOpen && isTablet) ? 340 : 0,
              child: SafeArea(
                bottom: false,
                child: Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: theme.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(Icons.arrow_back_rounded, color: theme.ink),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          widget.book.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontWeight: FontWeight.w600,
                            color: theme.ink,
                          ),
                        ),
                      ),
                      if (widget.book.format == 'pdf')
                        IconButton(
                          tooltip: 'Smart PDF Reflow',
                          icon: Icon(
                            optics.reflowMode
                                ? Icons.article_rounded
                                : Icons.article_outlined,
                            color: optics.reflowMode ? theme.accent : theme.ink,
                          ),
                          onPressed: () => ref
                              .read(opticsSettingsProvider.notifier)
                              .toggleReflow(),
                        ),
                      if (!isCompact)
                        IconButton(
                          tooltip: _twoPageOverride ? '1-Page Focus' : '2-Page Spread',
                          icon: Icon(
                            _twoPageOverride
                                ? Icons.chrome_reader_mode_outlined
                                : Icons.menu_book_rounded,
                            color: theme.ink,
                          ),
                          onPressed: () => setState(
                            () => _twoPageOverride = !_twoPageOverride,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Optics & Text',
                        icon: Icon(Icons.tune_rounded, color: theme.ink),
                        onPressed: () => _showOpticsSheet(theme),
                      ),
                      IconButton(
                        tooltip: 'Notebook Drawer',
                        icon: Icon(Icons.bookmarks_outlined, color: theme.ink),
                        onPressed: () {
                          if (isTablet) {
                            setState(() => _notebookOpen = !_notebookOpen);
                          } else {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: theme.surface,
                              builder: (_) => SizedBox(
                                height: MediaQuery.sizeOf(context).height * 0.72,
                                child: NotebookDrawer(
                                  book: widget.book,
                                  theme: theme,
                                  onJumpToPage: (p) {
                                    Navigator.pop(context);
                                    _jumpToPage(p);
                                  },
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Bottom Stylus + Scrubber Bar
            Positioned(
              bottom: 0,
              left: 0,
              right: (_notebookOpen && isTablet) ? 340 : 0,
              child: SafeArea(
                top: false,
                child: Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: theme.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          FilterChip(
                            label: const Text('Stylus'),
                            selected: stylusConfig.enabled,
                            avatar: const Icon(Icons.draw_rounded, size: 16),
                            onSelected: (_) => ref
                                .read(stylusConfigProvider.notifier)
                                .toggleEnabled(),
                          ),
                          const SizedBox(width: 8),
                          if (widget.book.format == 'pdf' && !optics.reflowMode)
                            FilterChip(
                              label: const Text('Snap Highlight'),
                              selected: _glyphHighlightMode,
                              avatar: const Icon(Icons.highlight_rounded, size: 16),
                              onSelected: (v) => setState(() {
                                _glyphHighlightMode = v;
                                if (v) {
                                  ref
                                      .read(stylusConfigProvider.notifier)
                                      .setEnabled(false);
                                }
                              }),
                            ),
                          if (stylusConfig.enabled) ...[
                            const SizedBox(width: 8),
                            FilterChip(
                              label: const Text('Palm Reject'),
                              selected: stylusConfig.palmRejection,
                              onSelected: (_) => ref
                                  .read(stylusConfigProvider.notifier)
                                  .togglePalmRejection(),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: 'Clear Page Ink',
                              icon: Icon(Icons.layers_clear_rounded, color: theme.ink),
                              onPressed: () => ref
                                  .read(databaseProvider)
                                  .clearInkStrokesForPage(
                                    widget.book.id,
                                    _currentPage,
                                  ),
                            ),
                          ] else ...[
                            const Spacer(),
                            Text(
                              'Page ${_currentPage + 1} / $_totalPages',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: theme.secondaryInk,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_totalPages > 1)
                        Slider(
                          value: _currentPage.toDouble().clamp(
                                0,
                                (_totalPages - 1).toDouble(),
                              ),
                          min: 0,
                          max: (_totalPages - 1).toDouble(),
                          onChanged: (v) => _jumpToPage(v.round()),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReadingStage({
    required VellumOpticsTheme theme,
    required OpticsSettings optics,
    required StylusConfig stylusConfig,
    required bool isCompact,
  }) {
    final currentSpread = _buildSpreadWidget(
      pageIndex: _currentPage,
      theme: theme,
      optics: optics,
      isTwoPage: _twoPageOverride && !isCompact,
    );

    final nextSpread = _buildSpreadWidget(
      pageIndex: (_currentPage + (_twoPageOverride && !isCompact ? 2 : 1))
          .clamp(0, _totalPages - 1),
      theme: theme,
      optics: optics,
      isTwoPage: _twoPageOverride && !isCompact,
    );

    final strokesAsync = ref.watch(
      inkStrokesForPageProvider((bookId: widget.book.id, pageNumber: _currentPage)),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (stylusConfig.enabled || _glyphHighlightMode)
          ? null
          : (details) {
              final vx = details.primaryVelocity ?? 0;
              if (vx < -250) {
                _turnPage(1);
              } else if (vx > 250) {
                _turnPage(-1);
              }
            },
      onTapUp: (stylusConfig.enabled || _glyphHighlightMode)
          ? null
          : (details) {
              final w = MediaQuery.sizeOf(context).width;
              final dx = details.localPosition.dx;
              // Center 50% toggles Zen HUD; Left 25% prev; Right 25% next
              if (dx < w * 0.25) {
                _turnPage(-1);
              } else if (dx > w * 0.75) {
                _turnPage(1);
              } else {
                _toggleHud();
              }
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _curlController,
            builder: (context, _) {
              return PageCurlStage(
                currentPage: currentSpread,
                nextPage: nextSpread,
                progress: _curlController.value,
                isTurning: _isTurning,
              );
            },
          ),

          // Normalized Vector Ink + Android androidx.ink layer
          strokesAsync.when(
            data: (strokes) => VellumInkCanvas(
              persistedStrokes: strokes,
              config: stylusConfig,
              onStrokeCompleted: (points, color, width, brush) async {
                await ref.read(databaseProvider).insertInkStroke(
                      InkStrokesCompanion(
                        id: Value(const Uuid().v4()),
                        bookId: Value(widget.book.id),
                        pageNumber: Value(_currentPage),
                        colorArgb: Value(color.toARGB32()),
                        strokeWidth: Value(width),
                        brushType: Value(brush.name),
                        pointsJson: Value(NormalizedInkPoint.encodeList(points)),
                      ),
                    );
              },
            ),
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildSpreadWidget({
    required int pageIndex,
    required VellumOpticsTheme theme,
    required OpticsSettings optics,
    required bool isTwoPage,
  }) {
    if (!isTwoPage) {
      return _buildSinglePage(
        pageIndex: pageIndex,
        theme: theme,
        optics: optics,
      );
    }

    final rightIndex = (pageIndex + 1).clamp(0, _totalPages - 1);
    return Container(
      color: theme.background,
      child: Row(
        children: [
          Expanded(
            child: _buildSinglePage(
              pageIndex: pageIndex,
              theme: theme,
              optics: optics,
            ),
          ),
          // Center book gutter shadow
          Container(
            width: 14,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.black.withValues(alpha: 0.08),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.06),
                ],
              ),
            ),
          ),
          Expanded(
            child: pageIndex + 1 < _totalPages
                ? _buildSinglePage(
                    pageIndex: rightIndex,
                    theme: theme,
                    optics: optics,
                  )
                : Container(color: theme.background),
          ),
        ],
      ),
    );
  }

  Widget _buildSinglePage({
    required int pageIndex,
    required VellumOpticsTheme theme,
    required OpticsSettings optics,
  }) {
    if (widget.book.format == 'epub') {
      final page = _epubPages[pageIndex.clamp(0, _epubPages.length - 1)];
      final highlights =
          ref.watch(highlightsForBookProvider(widget.book.id)).value ?? const [];
      final pageHighlights =
          highlights.where((h) => h.pageNumber == pageIndex).toList();

      return Container(
        color: theme.background,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              page.chapterTitle.toUpperCase(),
              style: TextStyle(
                fontSize: 10,
                letterSpacing: 1.4,
                fontWeight: FontWeight.w700,
                color: theme.secondaryInk,
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: page.paragraphs.map((para) {
                    final matched = pageHighlights
                        .where((h) => h.cfiAnchor == para.cfiAnchor)
                        .firstOrNull;
                    final bgColor = matched != null
                        ? VellumHighlightPalette
                            .colors[matched.colorIndex.clamp(0, 3)]
                            .withValues(alpha: 0.42)
                        : Colors.transparent;

                    return GestureDetector(
                      onLongPress: () => _showCreateHighlightDialog(
                        pageNumber: pageIndex,
                        selectedText: para.text,
                        cfiAnchor: para.cfiAnchor,
                      ),
                      child: Container(
                        margin: EdgeInsets.only(bottom: para.isHeading ? 14 : 16),
                        padding: matched != null
                            ? const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              )
                            : EdgeInsets.zero,
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          para.text,
                          style: TextStyle(
                            fontFamily: 'serif',
                            fontSize: para.isHeading
                                ? optics.fontSize + 4
                                : optics.fontSize,
                            fontWeight: para.isHeading
                                ? FontWeight.w700
                                : FontWeight.w400,
                            height: 1.62,
                            color: theme.ink,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${pageIndex + 1}',
                style: TextStyle(
                  fontSize: 11,
                  color: theme.secondaryInk,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // PDF: Smart Reflow Mode vs Tile Cache Page Mode
    if (optics.reflowMode && _pdfCache != null) {
      return FutureBuilder<List<String>>(
        future: _pdfCache!.extractReflowedParagraphs(pageIndex),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final paras = snap.data!;
          return Container(
            color: theme.background,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
            child: ListView.builder(
              itemCount: paras.length,
              itemBuilder: (_, idx) => GestureDetector(
                onLongPress: () => _showCreateHighlightDialog(
                  pageNumber: pageIndex,
                  selectedText: paras[idx],
                ),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    paras[idx],
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: optics.fontSize,
                      height: 1.6,
                      color: theme.ink,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    // PDF Page Texture + Glyph Bounding-Box Snap
    return _PdfPageCanvas(
      pdfCache: _pdfCache!,
      pageIndex: pageIndex,
      bookId: widget.book.id,
      theme: theme,
      glyphHighlightMode: _glyphHighlightMode,
      dragStartNorm: _dragStartNorm,
      dragEndNorm: _dragEndNorm,
      onDragUpdate: (start, end) => setState(() {
        _dragStartNorm = start;
        _dragEndNorm = end;
      }),
      onDragComplete: (rect) async {
        setState(() {
          _dragStartNorm = null;
          _dragEndNorm = null;
        });
        final snapped = await _pdfCache!.snapToGlyphs(pageIndex, rect);
        if (snapped.text.isNotEmpty && mounted) {
          await _showCreateHighlightDialog(
            pageNumber: pageIndex,
            selectedText: snapped.text,
            rects: snapped.rects,
          );
        }
      },
    );
  }
}

class _PdfPageCanvas extends ConsumerWidget {
  final PdfTileCache pdfCache;
  final int pageIndex;
  final String bookId;
  final VellumOpticsTheme theme;
  final bool glyphHighlightMode;
  final Offset? dragStartNorm;
  final Offset? dragEndNorm;
  final void Function(Offset start, Offset end) onDragUpdate;
  final ValueChanged<ui.Rect> onDragComplete;

  const _PdfPageCanvas({
    required this.pdfCache,
    required this.pageIndex,
    required this.bookId,
    required this.theme,
    required this.glyphHighlightMode,
    required this.dragStartNorm,
    required this.dragEndNorm,
    required this.onDragUpdate,
    required this.onDragComplete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final highlights = ref.watch(highlightsForBookProvider(bookId)).value ?? const [];
    final pageHighlights =
        highlights.where((h) => h.pageNumber == pageIndex).toList();

    return Container(
      color: theme.background,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: FutureBuilder<CachedPdfPage?>(
        future: pdfCache.getPageTexture(pageIndex),
        builder: (context, snapshot) {
          final cached = snapshot.data;
          if (cached == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return AspectRatio(
            aspectRatio: cached.aspectRatio,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                return GestureDetector(
                  onPanStart: glyphHighlightMode
                      ? (d) {
                          final norm = Offset(
                            (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                            (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                          );
                          onDragUpdate(norm, norm);
                        }
                      : null,
                  onPanUpdate: glyphHighlightMode
                      ? (d) {
                          if (dragStartNorm == null) return;
                          final norm = Offset(
                            (d.localPosition.dx / size.width).clamp(0.0, 1.0),
                            (d.localPosition.dy / size.height).clamp(0.0, 1.0),
                          );
                          onDragUpdate(dragStartNorm!, norm);
                        }
                      : null,
                  onPanEnd: glyphHighlightMode
                      ? (_) {
                          if (dragStartNorm == null || dragEndNorm == null) return;
                          final rect = ui.Rect.fromPoints(
                            dragStartNorm!,
                            dragEndNorm!,
                          );
                          onDragComplete(rect);
                        }
                      : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RawImage(
                        image: cached.image,
                        fit: BoxFit.contain,
                      ),
                      CustomPaint(
                        painter: _PdfHighlightPainter(
                          highlights: pageHighlights,
                          activeDrag: (dragStartNorm != null && dragEndNorm != null)
                              ? ui.Rect.fromPoints(dragStartNorm!, dragEndNorm!)
                              : null,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _PdfHighlightPainter extends CustomPainter {
  final List<Highlight> highlights;
  final ui.Rect? activeDrag;

  const _PdfHighlightPainter({
    required this.highlights,
    this.activeDrag,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final h in highlights) {
      final rects = NormalizedRect.decodeList(h.rectsJson);
      final color = VellumHighlightPalette.colors[h.colorIndex.clamp(0, 3)]
          .withValues(alpha: 0.38);
      final paint = Paint()
        ..color = color
        ..blendMode = ui.BlendMode.multiply;
      for (final r in rects) {
        canvas.drawRect(
          ui.Rect.fromLTRB(
            r.left * size.width,
            r.top * size.height,
            r.right * size.width,
            r.bottom * size.height,
          ),
          paint,
        );
      }
    }

    if (activeDrag != null) {
      final paint = Paint()
        ..color = const Color(0xFFFDE68A).withValues(alpha: 0.45)
        ..style = PaintingStyle.fill;
      canvas.drawRect(
        ui.Rect.fromLTRB(
          activeDrag!.left * size.width,
          activeDrag!.top * size.height,
          activeDrag!.right * size.width,
          activeDrag!.bottom * size.height,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PdfHighlightPainter oldDelegate) {
    return oldDelegate.highlights != highlights ||
        oldDelegate.activeDrag != activeDrag;
  }
}
