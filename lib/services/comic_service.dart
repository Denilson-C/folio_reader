import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';

/// Handles CBZ (ZIP-based comic archives) and detects CBR files safely.
class ComicService {
  static final ComicService instance = ComicService._();
  ComicService._();

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  Future<bool> isZipArchive(String path) async {
    final raf = await File(path).open();
    try {
      final header = await raf.read(4);
      return header.length >= 2 && header[0] == 0x50 && header[1] == 0x4B;
    } finally {
      await raf.close();
    }
  }

  Future<List<String>> listComicPages(String path) async {
    if (!await isZipArchive(path)) {
      return [];
    }
    final input = InputFileStream(path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final entries = <String>[];
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final lower = file.name.toLowerCase();
        if (lower.contains('__macosx')) continue;
        if (_imageExts.any(lower.endsWith)) {
          entries.add(file.name);
        }
      }
      entries.sort(_naturalCompare);
      return entries;
    } finally {
      await input.close();
    }
  }

  Future<Uint8List?> readComicPage(String path, String entryName) async {
    if (!await isZipArchive(path)) return null;
    final input = InputFileStream(path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      for (final file in archive.files) {
        if (file.name == entryName && file.isFile) {
          return Uint8List.fromList(file.content as List<int>);
        }
      }
      return null;
    } finally {
      await input.close();
    }
  }

  Future<int> extractCoverAndCount(
    String path,
    String? coverOutputPath,
  ) async {
    final pages = await listComicPages(path);
    if (pages.isEmpty) return 0;
    if (coverOutputPath != null) {
      final bytes = await readComicPage(path, pages.first);
      if (bytes != null) {
        final out = File(coverOutputPath);
        await out.parent.create(recursive: true);
        await out.writeAsBytes(bytes);
      }
    }
    return pages.length;
  }

  static int _naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+)|(\D+)');
    final ma = reg.allMatches(a.toLowerCase()).toList();
    final mb = reg.allMatches(b.toLowerCase()).toList();
    final len = ma.length < mb.length ? ma.length : mb.length;
    for (var i = 0; i < len; i++) {
      final sa = ma[i].group(0)!;
      final sb = mb[i].group(0)!;
      final na = int.tryParse(sa);
      final nb = int.tryParse(sb);
      if (na != null && nb != null) {
        final cmp = na.compareTo(nb);
        if (cmp != 0) return cmp;
      } else {
        final cmp = sa.compareTo(sb);
        if (cmp != 0) return cmp;
      }
    }
    return ma.length.compareTo(mb.length);
  }
}
