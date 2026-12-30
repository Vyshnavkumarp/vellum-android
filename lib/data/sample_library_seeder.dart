import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'database/vellum_database.dart';

class SampleLibrarySeeder {
  static Future<void> seedIfEmpty(VellumDatabase db) async {
    final existing = await db.getAllBooks();
    if (existing.isNotEmpty) return;

    final docsDir = await getApplicationDocumentsDirectory();
    final samplesDir = Directory(p.join(docsDir.path, 'vellum_samples'));
    if (!samplesDir.existsSync()) {
      samplesDir.createSync(recursive: true);
    }

    final samples = [
      (
        id: 'sample-ergonomics-01',
        title: 'The Tactile Page',
        author: 'Elena Vance',
        genre: 'Design & Ergonomics',
        coverHex: '#2C241E',
        accentHex: '#D4A373',
        chapters: [
          (
            'I. Physical Ergonomics of the Open Spread',
            [
              'A physical codex invites the eye through proportion, paper grain, and spatial memory. Unlike endless vertical scrollbars, a two-page spread anchors every thought to a left or right leaf.',
              'When digital reading respects circadian optics—attenuating harsh blue wavelengths and calibrating contrast—long-form study becomes restful rather than fatiguing.',
              'Touch zones should honor one-handed thumb arcs on compact phones while expanding into an open book spread with a companion notebook on tablets.',
            ]
          ),
          (
            'II. Margin Notes as Second Brain',
            [
              'Annotating in the margins transforms passive reading into active dialogue. Storing vector ink in normalized coordinates ensures a sketch drawn on a phone scales cleanly on a tablet.',
              'Every highlight, anchored by a deterministic EPUB CFI or PDF glyph bounding box, becomes instantly searchable offline and exportable to Markdown.',
            ]
          ),
        ],
      ),
      (
        id: 'sample-optics-02',
        title: 'Circadian Optics & Shaders',
        author: 'Dr. Marcus Chen',
        genre: 'Physics & Optics',
        coverHex: '#1E2D2F',
        accentHex: '#94D2BD',
        chapters: [
          (
            'I. Cylinder Deformation at 120Hz',
            [
              'To evoke the weight of archival paper, a page turn wraps planar texture coordinates onto a virtual cylinder whose axis sweeps smoothly across the spread.',
              'By executing the deformation and a 4x5 ColorMatrix inside an Impeller fragment shader, frame times remain under 2.1 milliseconds with zero CPU overhead.',
            ]
          ),
          (
            'II. Sub-8ms Stylus-to-Photon',
            [
              'Front-buffered rendering on Android via androidx.ink bypasses the standard view composition pipeline, predicting motion trajectories so ink appears physically attached to the stylus nib.',
            ]
          ),
        ],
      ),
      (
        id: 'sample-systems-03',
        title: 'Reflow & Tile Pyramids',
        author: 'Sora Takahashi',
        genre: 'Systems & Graphics',
        coverHex: '#2B2129',
        accentHex: '#E09F7D',
        chapters: [
          (
            'I. Memory-Mapped Document Streams',
            [
              'A thousand-page technical manual must never exhaust mobile memory. By memory-mapping the file and pre-rendering only N-1 and N+1 page textures, peak RAM stays below 75 megabytes.',
              'Two-column academic PDFs are parsed off the main thread: running headers and footers are stripped, columns are ordered, and hyphenated lines are stitched into flowing prose.',
            ]
          ),
        ],
      ),
      (
        id: 'sample-literature-04',
        title: 'Letters from the Sanctuary',
        author: 'Clara Moreau',
        genre: 'Literature',
        coverHex: '#1F2421',
        accentHex: '#C9A96E',
        chapters: [
          (
            'I. The Quiet Desk',
            [
              'Morning light fell across the linen-bound volume like warm sepia wash. No notifications stirred the room; only the soft turn of a leaf marked the passage of an hour.',
              'In the sanctuary of unhurried thought, a single sentence lingered: we read not to finish pages, but to inhabit them.',
            ]
          ),
        ],
      ),
    ];

    for (final s in samples) {
      final epubPath = p.join(samplesDir.path, '${s.id}.epub');
      await _writeSampleEpub(
        filePath: epubPath,
        title: s.title,
        author: s.author,
        genre: s.genre,
        chapters: s.chapters,
      );

      await db.upsertBook(BooksCompanion(
        id: Value(s.id),
        title: Value(s.title),
        author: Value(s.author),
        genre: Value(s.genre),
        format: const Value('epub'),
        filePath: Value(epubPath),
        coverColorHex: Value(s.coverHex),
        spineAccentHex: Value(s.accentHex),
        totalPages: Value(s.chapters.length),
        currentPage: const Value(0),
        progress: const Value(0.0),
        isSample: const Value(true),
      ));
    }

    // Seed one sample highlight so FTS5 search works immediately out of the box
    await db.insertHighlight(const HighlightsCompanion(
      id: Value('sample-hl-01'),
      bookId: Value('sample-ergonomics-01'),
      pageNumber: Value(0),
      cfiAnchor: Value('epubcfi(/6/2!/4/2)'),
      selectedText: Value(
        'A physical codex invites the eye through proportion, paper grain, and spatial memory.',
      ),
      note: Value('Core design principle for 2-page spreads and tactile curl.'),
      colorIndex: Value(0),
    ));
  }

  static Future<void> _writeSampleEpub({
    required String filePath,
    required String title,
    required String author,
    required String genre,
    required List<(String, List<String>)> chapters,
  }) async {
    final archive = Archive();

    void addTextFile(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    addTextFile('mimetype', 'application/epub+zip');
    addTextFile(
      'META-INF/container.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
    );

    final manifestItems = StringBuffer();
    final spineItems = StringBuffer();

    for (var i = 0; i < chapters.length; i++) {
      final chFile = 'chapter_$i.xhtml';
      manifestItems.writeln(
        '    <item id="ch$i" href="$chFile" media-type="application/xhtml+xml"/>',
      );
      spineItems.writeln('    <itemref idref="ch$i"/>');

      final (chTitle, paras) = chapters[i];
      final bodyBuf = StringBuffer()..writeln('  <h1>$chTitle</h1>');
      for (final para in paras) {
        bodyBuf.writeln('  <p>$para</p>');
      }

      addTextFile(
        'OEBPS/$chFile',
        '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>$chTitle</title></head>
<body>
$bodyBuf
</body>
</html>''',
      );
    }

    addTextFile(
      'OEBPS/content.opf',
      '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>$title</dc:title>
    <dc:creator>$author</dc:creator>
    <dc:subject>$genre</dc:subject>
    <dc:language>en</dc:language>
  </metadata>
  <manifest>
$manifestItems  </manifest>
  <spine>
$spineItems  </spine>
</package>''',
    );

    final encoded = ZipEncoder().encode(archive);
    await File(filePath).writeAsBytes(encoded, flush: true);
  }
}
