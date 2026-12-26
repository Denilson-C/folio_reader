import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';

/// Handles CBZ (ZIP-based comic archives) and detects CBR files safely.
class ComicService {
  static final ComicService instance = ComicService._();
  ComicService._();

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  String? _cachedPath;
  InputFileStream? _cachedInput;
  Map<String, ArchiveFile>? _cachedFiles;
  List<String>? _cachedPages;

  Future<void> closeCache() async {
    try {
      await _cachedInput?.close();
    } catch (_) {}
    _cachedInput = null;
    _cachedFiles = null;
    _cachedPages = null;
    _cachedPath = null;
  }

  Future<bool> _ensureArchiveLoaded(String path) async {
    if (_cachedPath == path && _cachedFiles != null) {
      return true;
    }
    await closeCache();
    if (!await isZipArchive(path)) return false;

    final input = InputFileStream(path);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final filesMap = <String, ArchiveFile>{};
      final entries = <String>[];
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final lower = file.name.toLowerCase();
        if (lower.contains('__macosx')) continue;
        filesMap[file.name] = file;
        if (_imageExts.any(lower.endsWith)) {
          entries.add(file.name);
        }
      }
      entries.sort(_naturalCompare);
      _cachedPath = path;
      _cachedInput = input;
      _cachedFiles = filesMap;
      _cachedPages = entries;
      return true;
    } catch (_) {
      await input.close();
      return false;
    }
  }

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
    if (!await _ensureArchiveLoaded(path)) return [];
    return List<String>.from(_cachedPages ?? const <String>[]);
  }

  Future<Uint8List?> readComicPage(String path, String entryName) async {
    if (!await _ensureArchiveLoaded(path)) return null;
    final file = _cachedFiles?[entryName];
    if (file == null) return null;
    return Uint8List.fromList(file.content as List<int>);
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
