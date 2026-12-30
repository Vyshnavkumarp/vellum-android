import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/database/vellum_database.dart';
import '../../data/export/markdown_exporter.dart';
import '../../engine/optics/optics_theme.dart';
import '../../state/vellum_providers.dart';

class NotebookDrawer extends ConsumerWidget {
  final Book book;
  final VellumOpticsTheme theme;
  final ValueChanged<int> onJumpToPage;

  const NotebookDrawer({
    super.key,
    required this.book,
    required this.theme,
    required this.onJumpToPage,
  });

  Future<void> _exportMarkdown(
    BuildContext context,
    WidgetRef ref,
    List<Highlight> highlights,
  ) async {
    final strokes = await ref.read(databaseProvider).getInkStrokesForBook(book.id);
    final md = MarkdownExporter.exportBookNotes(
      book: book,
      highlights: highlights,
      inkStrokes: strokes,
    );

    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.surface,
        title: Text(
          'Markdown Export',
          style: TextStyle(color: theme.ink, fontFamily: 'serif'),
        ),
        content: SizedBox(
          width: 460,
          height: 340,
          child: SingleChildScrollView(
            child: SelectableText(
              md,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: theme.ink,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Close', style: TextStyle(color: theme.secondaryInk)),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              await SharePlus.instance.share(
                ShareParams(
                  text: md,
                  subject: '${book.title} — Vellum Notes',
                ),
              );
            },
            style: FilledButton.styleFrom(
              backgroundColor: theme.ink,
              foregroundColor: theme.background,
            ),
            icon: const Icon(Icons.ios_share_rounded, size: 16),
            label: const Text('Share .md'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final highlightsAsync = ref.watch(highlightsForBookProvider(book.id));

    return Container(
      color: theme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
            child: Row(
              children: [
                Icon(Icons.menu_book_rounded, size: 18, color: theme.accent),
                const SizedBox(width: 8),
                Text(
                  'Notebook',
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: theme.ink,
                  ),
                ),
                const Spacer(),
                highlightsAsync.maybeWhen(
                  data: (list) => TextButton.icon(
                    onPressed: () => _exportMarkdown(context, ref, list),
                    icon: Icon(Icons.download_rounded, size: 16, color: theme.accent),
                    label: Text(
                      'Export .md',
                      style: TextStyle(color: theme.accent, fontSize: 12),
                    ),
                  ),
                  orElse: () => const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: theme.border),
          Expanded(
            child: highlightsAsync.when(
              data: (highlights) {
                if (highlights.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Tap any paragraph or drag across PDF text to create 4-color highlights and margin notes.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: theme.secondaryInk,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(14),
                  itemCount: highlights.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, idx) {
                    final h = highlights[idx];
                    final color = VellumHighlightPalette.colors[
                        h.colorIndex.clamp(0, 3)];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: theme.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () => onJumpToPage(h.pageNumber),
                                child: Text(
                                  'Page ${h.pageNumber + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: theme.accent,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 16,
                                  color: theme.secondaryInk,
                                ),
                                constraints: const BoxConstraints(),
                                padding: EdgeInsets.zero,
                                onPressed: () => ref
                                    .read(databaseProvider)
                                    .deleteHighlight(h.id),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            h.selectedText,
                            style: TextStyle(
                              fontFamily: 'serif',
                              fontSize: 13,
                              color: theme.ink,
                              height: 1.4,
                            ),
                          ),
                          if (h.note != null && h.note!.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: theme.surface,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                h.note!,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontStyle: FontStyle.italic,
                                  color: theme.secondaryInk,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Error: $e')),
            ),
          ),
        ],
      ),
    );
  }
}
