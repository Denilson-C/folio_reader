import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:flutter/painting.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class EpubMetadata {
  final String title;
  final String author;
  final String? coverPath;
  final List<EpubChapter> chapters;

  const EpubMetadata({
    required this.title,
    required this.author,
    this.coverPath,
    required this.chapters,
  });
}

class EpubChapter {
  final String title;
  final String text;

  const EpubChapter({required this.title, required this.text});
}

class EpubPage {
  final int index;
  final String chapterTitle;
  final String text;

  const EpubPage({
    required this.index,
    required this.chapterTitle,
    required this.text,
  });
}

/// Parses EPUB archives, extracts metadata/cover, and paginates text for page-curl rendering.
class EpubService {
  static final EpubService instance = EpubService._();
  EpubService._();

  Future<EpubMetadata> parseEpub(
    String epubPath, {
    String? coverSavePath,
  }) async {
    final input = InputFileStream(epubPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final filesByPath = <String, ArchiveFile>{
        for (final f in archive.files)
          if (f.isFile) _normZipPath(f.name): f,
      };

      String? opfPath;
      final containerFile = filesByPath['META-INF/container.xml'];
      if (containerFile != null) {
        final containerXml =
            XmlDocument.parse(utf8.decode(containerFile.content as List<int>));
        final rootfiles = containerXml.findAllElements('rootfile');
        if (rootfiles.isNotEmpty) {
          opfPath = rootfiles.first.getAttribute('full-path');
        }
      }
      opfPath ??= filesByPath.keys
          .firstWhere((k) => k.endsWith('.opf'), orElse: () => '');

      String title = p.basenameWithoutExtension(epubPath);
      String author = 'Autor desconhecido';
      String? extractedCover;
      final chapters = <EpubChapter>[];

      if (opfPath.isNotEmpty && filesByPath.containsKey(_normZipPath(opfPath))) {
        final normOpf = _normZipPath(opfPath);
        final opfDir = p.posix.dirname(normOpf);
        final opfBytes = filesByPath[normOpf]!.content as List<int>;
        final opfDoc = XmlDocument.parse(utf8.decode(opfBytes, allowMalformed: true));

        final titleEls = opfDoc.findAllElements('title');
        if (titleEls.isNotEmpty && titleEls.first.innerText.trim().isNotEmpty) {
          title = titleEls.first.innerText.trim();
        } else {
          final dcTitles = opfDoc.findAllElements('dc:title');
          if (dcTitles.isNotEmpty && dcTitles.first.innerText.trim().isNotEmpty) {
            title = dcTitles.first.innerText.trim();
          }
        }

        final creatorEls = opfDoc.findAllElements('creator');
        if (creatorEls.isNotEmpty &&
            creatorEls.first.innerText.trim().isNotEmpty) {
          author = creatorEls.first.innerText.trim();
        } else {
          final dcCreators = opfDoc.findAllElements('dc:creator');
          if (dcCreators.isNotEmpty &&
              dcCreators.first.innerText.trim().isNotEmpty) {
            author = dcCreators.first.innerText.trim();
          }
        }

        final manifestById = <String, _ManifestItem>{};
        String? coverId;
        for (final meta in opfDoc.findAllElements('meta')) {
          if (meta.getAttribute('name') == 'cover') {
            coverId = meta.getAttribute('content');
            break;
          }
        }

        for (final item in opfDoc.findAllElements('item')) {
          final id = item.getAttribute('id') ?? '';
          final href = item.getAttribute('href') ?? '';
          final mediaType = item.getAttribute('media-type') ?? '';
          final props = item.getAttribute('properties') ?? '';
          if (id.isEmpty || href.isEmpty) continue;
          final resolved = _resolveOpfHref(opfDir, href);
          manifestById[id] = _ManifestItem(
            id: id,
            href: resolved,
            mediaType: mediaType,
            isCover: props.contains('cover-image') || id == coverId,
          );
        }

        // Extract cover image if requested
        if (coverSavePath != null) {
          _ManifestItem? coverItem;
          for (final item in manifestById.values) {
            if (item.isCover && item.mediaType.startsWith('image/')) {
              coverItem = item;
              break;
            }
          }
          coverItem ??= manifestById.values.cast<_ManifestItem?>().firstWhere(
                (i) =>
                    i != null &&
                    i.mediaType.startsWith('image/') &&
                    i.href.toLowerCase().contains('cover'),
                orElse: () => null,
              );
          if (coverItem != null && filesByPath.containsKey(coverItem.href)) {
            final bytes = filesByPath[coverItem.href]!.content as List<int>;
            final outFile = File(coverSavePath);
            await outFile.parent.create(recursive: true);
            await outFile.writeAsBytes(bytes);
            extractedCover = coverSavePath;
          }
        }

        // Extract spine HTML chapters in reading order
        for (final itemRef in opfDoc.findAllElements('itemref')) {
          final idref = itemRef.getAttribute('idref');
          if (idref == null) continue;
          final item = manifestById[idref];
          if (item == null) continue;
          final archiveFile = filesByPath[item.href];
          if (archiveFile == null) continue;
          final rawHtml = utf8.decode(
            archiveFile.content as List<int>,
            allowMalformed: true,
          );
          final parsed = _extractChapterText(rawHtml);
          if (parsed.text.trim().isNotEmpty) {
            chapters.add(parsed);
          }
        }
      }

      if (chapters.isEmpty) {
        final htmlKeys = filesByPath.keys
            .where((k) =>
                k.endsWith('.xhtml') ||
                k.endsWith('.html') ||
                k.endsWith('.htm'))
            .toList()
          ..sort();
        for (final key in htmlKeys) {
          final rawHtml = utf8.decode(
            filesByPath[key]!.content as List<int>,
            allowMalformed: true,
          );
          final parsed = _extractChapterText(rawHtml);
          if (parsed.text.trim().isNotEmpty) {
            chapters.add(parsed);
          }
        }
      }

      return EpubMetadata(
        title: title,
        author: author,
        coverPath: extractedCover,
        chapters: chapters,
      );
    } finally {
      await input.close();
    }
  }

  /// Paginates EPUB chapters into exact viewport-fitting pages using TextPainter.
  List<EpubPage> paginateChapters({
    required List<EpubChapter> chapters,
    required Size viewportSize,
    required TextStyle textStyle,
  }) {
    final pages = <EpubPage>[];
    final maxWidth = (viewportSize.width - 44).clamp(160.0, 900.0);
    final maxHeight = (viewportSize.height - 130).clamp(200.0, 1400.0);

    for (final chapter in chapters) {
      final paragraphs = chapter.text.split('\n\n');
      final buffer = StringBuffer();

      void flushBuffer() {
        final content = buffer.toString().trim();
        if (content.isNotEmpty) {
          pages.add(EpubPage(
            index: pages.length,
            chapterTitle: chapter.title,
            text: content,
          ));
        }
        buffer.clear();
      }

      for (final rawPara in paragraphs) {
        final para = rawPara.trim();
        if (para.isEmpty) continue;
        final candidate =
            buffer.isEmpty ? para : '${buffer.toString()}\n\n$para';
        if (_fits(candidate, textStyle, maxWidth, maxHeight)) {
          buffer
            ..clear()
            ..write(candidate);
        } else {
          if (buffer.isNotEmpty) {
            flushBuffer();
          }
          if (_fits(para, textStyle, maxWidth, maxHeight)) {
            buffer.write(para);
          } else {
            // Split oversized paragraph across pages by binary-searching word boundaries
            final words = para.split(RegExp(r'\s+'));
            var start = 0;
            while (start < words.length) {
              var lo = start + 1;
              var hi = words.length;
              var best = start + 1;
              while (lo <= hi) {
                final mid = (lo + hi) >> 1;
                final slice = words.sublist(start, mid).join(' ');
                if (_fits(slice, textStyle, maxWidth, maxHeight)) {
                  best = mid;
                  lo = mid + 1;
                } else {
                  hi = mid - 1;
                }
              }
              final chunk = words.sublist(start, best).join(' ');
              pages.add(EpubPage(
                index: pages.length,
                chapterTitle: chapter.title,
                text: chunk,
              ));
              start = best;
            }
          }
        }
      }
      flushBuffer();
    }

    if (pages.isEmpty) {
      pages.add(const EpubPage(
        index: 0,
        chapterTitle: 'Início',
        text: 'Este arquivo EPUB não contém texto legível.',
      ));
    }
    return pages;
  }

  bool _fits(String text, TextStyle style, double maxWidth, double maxHeight) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);
    return tp.height <= maxHeight;
  }

  EpubChapter _extractChapterText(String rawHtml) {
    final doc = html_parser.parse(rawHtml);
    final heading = doc.querySelector('h1, h2, h3, title')?.text.trim() ?? '';
    final body = doc.body;
    if (body == null) return EpubChapter(title: heading, text: '');

    final blocks = <String>[];
    void collect(dom.Element el) {
      final tag = el.localName?.toLowerCase() ?? '';
      if (const {'script', 'style', 'svg'}.contains(tag)) return;
      if (const {'p', 'h1', 'h2', 'h3', 'h4', 'li', 'blockquote'}
          .contains(tag)) {
        final t = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (t.isNotEmpty) blocks.add(t);
        return;
      }
      if (el.children.isEmpty) {
        final t = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (t.isNotEmpty) blocks.add(t);
        return;
      }
      for (final child in el.children) {
        collect(child);
      }
    }

    collect(body);
    if (blocks.isEmpty) {
      final fallback = body.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (fallback.isNotEmpty) blocks.add(fallback);
    }

    return EpubChapter(
      title: heading.isEmpty ? 'Capítulo' : heading,
      text: blocks.join('\n\n'),
    );
  }

  static String _normZipPath(String raw) =>
      raw.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

  static String _resolveOpfHref(String opfDir, String href) {
    final cleanHref = Uri.decodeFull(href.split('#').first);
    if (opfDir == '.' || opfDir.isEmpty) return _normZipPath(cleanHref);
    return _normZipPath(p.posix.normalize(p.posix.join(opfDir, cleanHref)));
  }
}

class _ManifestItem {
  final String id;
  final String href;
  final String mediaType;
  final bool isCover;

  const _ManifestItem({
    required this.id,
    required this.href,
    required this.mediaType,
    required this.isCover,
  });
}
