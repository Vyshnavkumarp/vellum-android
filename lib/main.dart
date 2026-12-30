import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine/optics/optics_theme.dart';
import 'state/vellum_providers.dart';
import 'ui/shelf/genre_shelf_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const ProviderScope(child: VellumApp()));
}

class VellumApp extends ConsumerWidget {
  const VellumApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final optics = ref.watch(opticsSettingsProvider);
    final vellumTheme = VellumOpticsTheme.fromMode(optics.mode);

    return MaterialApp(
      title: 'Vellum',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: vellumTheme.isDark ? Brightness.dark : Brightness.light,
        scaffoldBackgroundColor: vellumTheme.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: vellumTheme.accent,
          brightness: vellumTheme.isDark ? Brightness.dark : Brightness.light,
        ),
      ),
      home: const GenreShelfScreen(),
    );
  }
}
