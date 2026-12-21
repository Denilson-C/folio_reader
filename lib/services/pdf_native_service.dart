import 'package:flutter/services.dart';

/// Platform-channel bridge to Android's built-in PdfRenderer for crisp, zero-bloat PDF rendering.
class PdfNativeService {
  static final PdfNativeService instance = PdfNativeService._();
  PdfNativeService._();

  static const _channel = MethodChannel('dev.denil.folio_reader/pdf');

  final Map<String, Uint8List> _pageCache = {};
  final List<String> _lruKeys = [];
  static const int _maxCachedPages = 14;

  Future<int> getPageCount(String path) async {
    final count =
        await _channel.invokeMethod<int>('getPageCount', {'path': path});
    return count ?? 1;
  }

  Future<Uint8List?> renderPage(
    String path,
    int pageIndex, {
    int width = 1200,
  }) async {
    final key = '$path::$pageIndex::$width';
    if (_pageCache.containsKey(key)) {
      _lruKeys.remove(key);
      _lruKeys.add(key);
      return _pageCache[key];
    }
    final bytes = await _channel.invokeMethod<Uint8List>('renderPage', {
      'path': path,
      'pageIndex': pageIndex,
      'width': width,
    });
    if (bytes != null) {
      _pageCache[key] = bytes;
      _lruKeys.add(key);
      while (_lruKeys.length > _maxCachedPages) {
        final oldest = _lruKeys.removeAt(0);
        _pageCache.remove(oldest);
      }
    }
    return bytes;
  }

  Future<bool> renderCover(
    String path,
    String outputPath, {
    int width = 480,
  }) async {
    final ok = await _channel.invokeMethod<bool>('renderCover', {
      'path': path,
      'outputPath': outputPath,
      'width': width,
    });
    return ok ?? false;
  }
}
