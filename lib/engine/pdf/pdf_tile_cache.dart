import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../data/database/vellum_database.dart';
import '../reflow/pdf_reflow_engine.dart';

class CachedPdfPage {
  final int pageIndex;
  final ui.Image image;
  final double aspectRatio;

  const CachedPdfPage({
    required this.pageIndex,
    required this.image,
    required this.aspectRatio,
  });
}

class GlyphSnapResult {
  final String text;
  final List<NormalizedRect> rects;

  const GlyphSnapResult({
    required this.text,
    required this.rects,
  });
}

/// Manages memory-mapped PDFium access and an LRU Pyramid Tile Cache
/// keeping peak RAM under 75MB by pre-rendering N-1..N+1 and evicting distant pages.
class PdfTileCache {
  final PdfDocument document;
  final int maxCachedPages = 6;
  final LinkedHashMap<int, CachedPdfPage> _cache = LinkedHashMap();
  final Map<int, Future<CachedPdfPage?>> _inFlight = {};
  final Map<int, PdfPageText> _textCache = {};

  PdfTileCache._(this.document);

  static Future<PdfTileCache> openFile(String filePath) async {
    final doc = await PdfDocument.openFile(filePath);
    return PdfTileCache._(doc);
  }

  int get pageCount => document.pages.length;

  /// Fetches a page texture, pre-warms N-1 and N+1, and evicts distant pages.
  Future<CachedPdfPage?> getPageTexture(
    int pageIndex, {
    double targetWidth = 1080,
  }) async {
    if (pageIndex < 0 || pageIndex >= pageCount) return null;

    if (_cache.containsKey(pageIndex)) {
      final hit = _cache.remove(pageIndex)!;
      _cache[pageIndex] = hit;
      _prewarmNeighbors(pageIndex, targetWidth);
      return hit;
    }

    final result = await _renderPage(pageIndex, targetWidth);
    _prewarmNeighbors(pageIndex, targetWidth);
    return result;
  }

  void _prewarmNeighbors(int centerIndex, double targetWidth) {
    for (final neighbor in [centerIndex + 1, centerIndex - 1]) {
      if (neighbor >= 0 &&
          neighbor < pageCount &&
          !_cache.containsKey(neighbor) &&
          !_inFlight.containsKey(neighbor)) {
        _renderPage(neighbor, targetWidth);
      }
    }
  }

  Future<CachedPdfPage?> _renderPage(int pageIndex, double targetWidth) {
    if (_inFlight.containsKey(pageIndex)) {
      return _inFlight[pageIndex]!;
    }

    final future = () async {
      try {
        final page = document.pages[pageIndex];
        final aspect = page.width / page.height;
        final renderW = targetWidth.round().clamp(480, 1800);
        final renderH = (renderW / aspect).round().clamp(480, 2600);

        final pdfImg = await page.render(
          width: renderW,
          height: renderH,
          backgroundColor: 0xFFFFFFFF,
        );
        if (pdfImg == null) return null;

        final uiImage = await pdfImg.createImage();
        pdfImg.dispose();

        final cached = CachedPdfPage(
          pageIndex: pageIndex,
          image: uiImage,
          aspectRatio: aspect,
        );

        _cache[pageIndex] = cached;
        _evictIfNeeded(centerIndex: pageIndex);
        return cached;
      } catch (e) {
        debugPrint('PdfTileCache render error on page $pageIndex: $e');
        return null;
      } finally {
        _inFlight.remove(pageIndex);
      }
    }();

    _inFlight[pageIndex] = future;
    return future;
  }

  void _evictIfNeeded({required int centerIndex}) {
    while (_cache.length > maxCachedPages) {
      int? furthestKey;
      int maxDist = -1;
      for (final key in _cache.keys) {
        final dist = (key - centerIndex).abs();
        if (dist > maxDist) {
          maxDist = dist;
          furthestKey = key;
        }
      }
      if (furthestKey != null) {
        final removed = _cache.remove(furthestKey);
        removed?.image.dispose();
      } else {
        break;
      }
    }
  }

  Future<PdfPageText?> _getPageText(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= pageCount) return null;
    if (_textCache.containsKey(pageIndex)) return _textCache[pageIndex];
    final page = document.pages[pageIndex];
    final structured = await page.loadStructuredText();
    _textCache[pageIndex] = structured;
    if (_textCache.length > 10) {
      _textCache.remove(_textCache.keys.first);
    }
    return structured;
  }

  /// Extracts flowing paragraphs for a PDF page using the Rust/Isolate reflow pipeline.
  Future<List<String>> extractReflowedParagraphs(int pageIndex) async {
    if (pageIndex < 0 || pageIndex >= pageCount) return const [];
    final page = document.pages[pageIndex];
    final structured = await _getPageText(pageIndex);
    if (structured == null) return const [];

    final pw = page.width;
    final ph = page.height;
    final blocks = <ReflowTextBlock>[];

    for (final frag in structured.fragments) {
      final t = frag.text.trim();
      if (t.isEmpty) continue;
      final b = frag.bounds;
      final normX = (b.left / pw).clamp(0.0, 1.0);
      final normY = ((ph - b.top) / ph).clamp(0.0, 1.0);
      final normW = ((b.right - b.left).abs() / pw).clamp(0.0, 1.0);
      final normH = ((b.top - b.bottom).abs() / ph).clamp(0.0, 1.0);

      blocks.add(ReflowTextBlock(
        x: normX,
        y: normY,
        width: normW,
        height: normH,
        text: t,
      ));
    }

    return PdfReflowEngine.reflowPage(blocks);
  }

  /// Snaps a normalized [0, 1] selection box to exact PDFium glyph bounding boxes.
  Future<GlyphSnapResult> snapToGlyphs(
    int pageIndex,
    ui.Rect normalizedSelection,
  ) async {
    if (pageIndex < 0 || pageIndex >= pageCount) {
      return const GlyphSnapResult(text: '', rects: []);
    }
    final page = document.pages[pageIndex];
    final structured = await _getPageText(pageIndex);
    if (structured == null) {
      return const GlyphSnapResult(text: '', rects: []);
    }

    final pw = page.width;
    final ph = page.height;
    final snappedRects = <NormalizedRect>[];
    final textBuf = StringBuffer();

    for (final frag in structured.fragments) {
      final b = frag.bounds;
      final normRect = ui.Rect.fromLTRB(
        (b.left / pw).clamp(0.0, 1.0),
        ((ph - b.top) / ph).clamp(0.0, 1.0),
        (b.right / pw).clamp(0.0, 1.0),
        ((ph - b.bottom) / ph).clamp(0.0, 1.0),
      );

      if (normRect.overlaps(normalizedSelection)) {
        snappedRects.add(NormalizedRect(
          left: normRect.left,
          top: normRect.top,
          right: normRect.right,
          bottom: normRect.bottom,
        ));
        if (textBuf.isNotEmpty) textBuf.write(' ');
        textBuf.write(frag.text.trim());
      }
    }

    return GlyphSnapResult(
      text: textBuf.toString().trim(),
      rects: snappedRects,
    );
  }

  void dispose() {
    for (final entry in _cache.values) {
      entry.image.dispose();
    }
    _cache.clear();
    _textCache.clear();
    document.dispose();
  }
}
