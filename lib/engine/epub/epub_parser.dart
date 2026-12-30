import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class EpubParagraph {
  final String text;
  final bool isHeading;
  final String cfiAnchor;

  const EpubParagraph({
    required this.text,
    required this.isHeading,
    required this.cfiAnchor,
  });
}

class EpubChapter {
  final String title;
  final int spineIndex;
  final List<EpubParagraph> paragraphs;

  const EpubChapter({
    required this.title,
    required this.spineIndex,
    required this.paragraphs,
  });
}

class EpubBookContent {
  final String title;
  final String author;
  final String genre;
  final List<EpubChapter> chapters;

  const EpubBookContent({
    required this.title,
    required this.author,
    required this.genre,
    required this.chapters,
  });

  /// Flattens chapters into paginated virtual pages (~1100 chars per page)
  /// preserving EPUB CFI anchors for every paragraph.
  List<EpubPage> paginate({int maxCharsPerPage = 1150}) {
    final pages = <EpubPage>[];
    for (final chapter in chapters) {
      var currentParas = <EpubParagraph>[];
      var charCount = 0;

      for (final para in chapter.paragraphs) {
        if (para.isHeading && currentParas.isNotEmpty) {
          pages.add(EpubPage(
            pageIndex: pages.length,
            chapterTitle: chapter.title,
            paragraphs: currentParas,
          ));
          currentParas = [];
          charCount = 0;
        }

        currentParas.add(para);
        charCount += para.text.length;

        if (charCount >= maxCharsPerPage) {
          pages.add(EpubPage(
            pageIndex: pages.length,
            chapterTitle: chapter.title,
            paragraphs: currentParas,
          ));
          currentParas = [];
          charCount = 0;
        }
      }

      if (currentParas.isNotEmpty) {
        pages.add(EpubPage(
          pageIndex: pages.length,
          chapterTitle: chapter.title,
          paragraphs: currentParas,
        ));
      }
    }

    if (pages.isEmpty) {
      pages.add(const EpubPage(
        pageIndex: 0,
        chapterTitle: 'Empty Document',
        paragraphs: [],
      ));
    }
    return pages;
  }
}

class EpubPage {
  final int pageIndex;
  final String chapterTitle;
  final List<EpubParagraph> paragraphs;

  const EpubPage({
    required this.pageIndex,
    required this.chapterTitle,
    required this.paragraphs,
  });
}

class EpubParser {
  /// Parses an EPUB 3 archive in a background Isolate with zero UI blocking.
  static Future<EpubBookContent> parseFile(String filePath) {
    return Isolate.run(() => _parseSync(filePath));
  }

  static EpubBookContent _parseSync(String filePath) {
    final bytes = File(filePath).readAsBytesSync();
    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? findEntry(String name) {
      final normalized = name.replaceAll('\\', '/');
      for (final file in archive.files) {
        if (file.name.replaceAll('\\', '/') == normalized) {
          return file;
        }
      }
      return null;
    }

    // 1. Locate OPF path from META-INF/container.xml
    String opfPath = 'OEBPS/content.opf';
    final containerFile = findEntry('META-INF/container.xml');
    if (containerFile != null) {
      final doc = XmlDocument.parse(utf8.decode(containerFile.content as List<int>));
      final rootfile = doc.findAllElements('rootfile').firstOrNull;
      final fullPath = rootfile?.getAttribute('full-path');
      if (fullPath != null && fullPath.isNotEmpty) {
        opfPath = fullPath;
      }
    }

    final opfFile = findEntry(opfPath);
    if (opfFile == null) {
      return const EpubBookContent(
        title: 'Untitled EPUB',
        author: 'Unknown Author',
        genre: 'General',
        chapters: [],
      );
    }

    final opfDir = p.posix.dirname(opfPath);
    final opfDoc = XmlDocument.parse(utf8.decode(opfFile.content as List<int>));

    String extractMeta(String localName, String fallback) {
      for (final el in opfDoc.descendants.whereType<XmlElement>()) {
        if (el.name.local == localName && el.innerText.trim().isNotEmpty) {
          return el.innerText.trim();
        }
      }
      return fallback;
    }

    final title = extractMeta('title', p.basenameWithoutExtension(filePath));
    final author = extractMeta('creator', 'Unknown Author');
    final genre = extractMeta('subject', 'Literature');

    // 2. Map manifest items
    final manifest = <String, String>{};
    for (final item in opfDoc.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id != null && href != null) {
        final resolved = opfDir == '.' ? href : p.posix.normalize(p.posix.join(opfDir, href));
        manifest[id] = resolved;
      }
    }

    // 3. Walk spine
    final chapters = <EpubChapter>[];
    var spineIdx = 0;
    for (final itemref in opfDoc.findAllElements('itemref')) {
      final idref = itemref.getAttribute('idref');
      if (idref == null) continue;
      final href = manifest[idref];
      if (href == null) continue;

      final entry = findEntry(href);
      if (entry == null) continue;

      final htmlStr = utf8.decode(entry.content as List<int>, allowMalformed: true);
      final parsed = _extractParagraphsFromXhtml(htmlStr, spineIdx);
      if (parsed.paragraphs.isNotEmpty) {
        chapters.add(EpubChapter(
          title: parsed.title ?? 'Chapter ${spineIdx + 1}',
          spineIndex: spineIdx,
          paragraphs: parsed.paragraphs,
        ));
      }
      spineIdx++;
    }

    return EpubBookContent(
      title: title,
      author: author,
      genre: genre,
      chapters: chapters,
    );
  }

  static ({String? title, List<EpubParagraph> paragraphs}) _extractParagraphsFromXhtml(
    String xhtml,
    int spineIndex,
  ) {
    final paragraphs = <EpubParagraph>[];
    String? chapterTitle;

    try {
      final doc = XmlDocument.parse(xhtml);
      var paraIdx = 0;
      for (final el in doc.descendants.whereType<XmlElement>()) {
        final tag = el.name.local.toLowerCase();
        if (tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'p' || tag == 'blockquote') {
          final text = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.isEmpty) continue;
          final isHeading = tag == 'h1' || tag == 'h2' || tag == 'h3';
          if (isHeading && chapterTitle == null) {
            chapterTitle = text;
          }
          final cfi = 'epubcfi(/6/${(spineIndex + 1) * 2}!/4/${(paraIdx + 1) * 2})';
          paragraphs.add(EpubParagraph(
            text: text,
            isHeading: isHeading,
            cfiAnchor: cfi,
          ));
          paraIdx++;
        }
      }
    } catch (_) {
      // Fallback regex strip for malformed HTML
      final stripped = xhtml
          .replaceAll(RegExp(r'<script[^>]*>.*?</script>', dotAll: true), ' ')
          .replaceAll(RegExp(r'<style[^>]*>.*?</style>', dotAll: true), ' ')
          .replaceAll(RegExp(r'<[^>]+>'), '\n')
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      for (var i = 0; i < stripped.length; i++) {
        paragraphs.add(EpubParagraph(
          text: stripped[i],
          isHeading: i == 0,
          cfiAnchor: 'epubcfi(/6/${(spineIndex + 1) * 2}!/4/${(i + 1) * 2})',
        ));
      }
    }

    return (title: chapterTitle, paragraphs: paragraphs);
  }
}
