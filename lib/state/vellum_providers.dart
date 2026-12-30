import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/vellum_database.dart';
import '../data/sample_library_seeder.dart';
import '../engine/optics/optics_theme.dart';
import '../engine/stylus/stylus_bridge.dart';

final databaseProvider = Provider<VellumDatabase>((ref) {
  final db = VellumDatabase();
  ref.onDispose(db.close);
  return db;
});

final librarySeedProvider = FutureProvider<void>((ref) async {
  final db = ref.watch(databaseProvider);
  await SampleLibrarySeeder.seedIfEmpty(db);
});

final booksStreamProvider = StreamProvider<List<Book>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.watchAllBooks();
});

final highlightsForBookProvider =
    StreamProvider.family<List<Highlight>, String>((ref, bookId) {
  final db = ref.watch(databaseProvider);
  return db.watchHighlightsForBook(bookId);
});

final inkStrokesForPageProvider = StreamProvider.family<
    List<InkStroke>, ({String bookId, int pageNumber})>((ref, key) {
  final db = ref.watch(databaseProvider);
  return db.watchInkStrokesForPage(key.bookId, key.pageNumber);
});

class OpticsSettings {
  final VellumOpticsMode mode;
  final double warmth;
  final double contrast;
  final double fontSize;
  final bool reflowMode;

  const OpticsSettings({
    this.mode = VellumOpticsMode.paper,
    this.warmth = 0.25,
    this.contrast = 1.0,
    this.fontSize = 18.0,
    this.reflowMode = false,
  });

  OpticsSettings copyWith({
    VellumOpticsMode? mode,
    double? warmth,
    double? contrast,
    double? fontSize,
    bool? reflowMode,
  }) {
    return OpticsSettings(
      mode: mode ?? this.mode,
      warmth: warmth ?? this.warmth,
      contrast: contrast ?? this.contrast,
      fontSize: fontSize ?? this.fontSize,
      reflowMode: reflowMode ?? this.reflowMode,
    );
  }
}

class OpticsSettingsNotifier extends Notifier<OpticsSettings> {
  @override
  OpticsSettings build() => const OpticsSettings();

  void setMode(VellumOpticsMode mode) {
    state = state.copyWith(mode: mode);
  }

  void setWarmth(double warmth) {
    state = state.copyWith(warmth: warmth.clamp(0.0, 1.0));
  }

  void setContrast(double contrast) {
    state = state.copyWith(contrast: contrast.clamp(0.8, 1.35));
  }

  void setFontSize(double fontSize) {
    state = state.copyWith(fontSize: fontSize.clamp(13.0, 26.0));
  }

  void toggleReflow() {
    state = state.copyWith(reflowMode: !state.reflowMode);
  }
}

final opticsSettingsProvider =
    NotifierProvider<OpticsSettingsNotifier, OpticsSettings>(
  OpticsSettingsNotifier.new,
);

class StylusConfigNotifier extends Notifier<StylusConfig> {
  @override
  StylusConfig build() => const StylusConfig();

  void toggleEnabled() {
    state = state.copyWith(enabled: !state.enabled);
  }

  void setEnabled(bool enabled) {
    state = state.copyWith(enabled: enabled);
  }

  void togglePalmRejection() {
    state = state.copyWith(palmRejection: !state.palmRejection);
  }

  void setBrushType(StylusBrushType type) {
    state = state.copyWith(brushType: type);
  }

  void setColor(dynamic uiColor) {
    state = state.copyWith(color: uiColor);
  }

  void setStrokeWidth(double width) {
    state = state.copyWith(strokeWidth: width);
  }
}

final stylusConfigProvider =
    NotifierProvider<StylusConfigNotifier, StylusConfig>(
  StylusConfigNotifier.new,
);

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
}

final ftsSearchQueryProvider =
    NotifierProvider<SearchQueryNotifier, String>(SearchQueryNotifier.new);

final ftsSearchResultsProvider =
    FutureProvider<List<HighlightSearchResult>>((ref) async {
  final query = ref.watch(ftsSearchQueryProvider);
  if (query.trim().isEmpty) return const [];
  final db = ref.watch(databaseProvider);
  return db.searchHighlightsFts(query);
});
