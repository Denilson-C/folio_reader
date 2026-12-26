import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/book.dart';
import 'comic_service.dart';
import 'database_service.dart';
import 'epub_service.dart';
import 'import_service.dart';
import 'pdf_native_service.dart';
import 'preferences_service.dart';

/// HTTP client that injects Google Sign-In OAuth headers into every request.
class _GoogleAuthClient extends http.BaseClient {
  final Map<String, String> _headers;
  final http.Client _inner = http.Client();

  _GoogleAuthClient(this._headers);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.addAll(_headers);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
  }
}

class _RemoteDriveEntry {
  final drive.File file;
  final String? seriesName;
  final BookCategory? categoryOverride;

  const _RemoteDriveEntry(
    this.file,
    this.seriesName,
    this.categoryOverride,
  );
}

class DriveSyncResult {
  final int indexedBooks;
  final int updatedProgressCount;
  final String? error;

  const DriveSyncResult({
    this.indexedBooks = 0,
    this.updatedProgressCount = 0,
    this.error,
  });

  bool get hasError => error != null;
}

/// Manages Google Drive authentication, recursive metadata indexing,
/// on-demand book downloads, and cross-device reading progress sync.
class GoogleDriveService extends ChangeNotifier {
  static final GoogleDriveService instance = GoogleDriveService._();
  GoogleDriveService._();

  static const String _folderName = 'FolioReader';
  static const String _folderMime = 'application/vnd.google-apps.folder';
  static const String _progressFileName = 'folio_progress.json';

  final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: <String>[drive.DriveApi.driveScope],
  );

  GoogleSignInAccount? _currentUser;
  bool _isSyncing = false;
  final Set<String> _downloadingBookIds = <String>{};
  String? _lastError;

  GoogleSignInAccount? get currentUser => _currentUser;
  bool get isSignedIn => _currentUser != null;
  bool get isSyncing => _isSyncing;
  String? get lastError => _lastError;

  bool isDownloading(String bookId) => _downloadingBookIds.contains(bookId);

  Future<void> init() async {
    try {
      _currentUser = await _googleSignIn.signInSilently();
      notifyListeners();
    } catch (e) {
      debugPrint('GoogleDriveService silent sign-in failed: $e');
    }
  }

  Future<GoogleSignInAccount?> signIn() async {
    _lastError = null;
    try {
      _currentUser = await _googleSignIn.signIn();
      notifyListeners();
      return _currentUser;
    } catch (e) {
      _lastError = e.toString();
      notifyListeners();
      return null;
    }
  }

  Future<void> signOut() async {
    await _googleSignIn.signOut();
    _currentUser = null;
    _lastError = null;
    notifyListeners();
  }

  Future<drive.DriveApi?> _getDriveApi() async {
    final user = _currentUser ?? await _googleSignIn.signInSilently();
    if (user == null) return null;
    _currentUser = user;
    final headers = await user.authHeaders;
    return drive.DriveApi(_GoogleAuthClient(headers));
  }

  Future<String?> _getOrCreateFolderId(drive.DriveApi api) async {
    final query =
        "name = '$_folderName' and mimeType = '$_folderMime' and trashed = false";
    final result = await api.files.list(
      q: query,
      spaces: 'drive',
      $fields: 'files(id, name)',
    );
    if (result.files != null && result.files!.isNotEmpty) {
      return result.files!.first.id;
    }

    final folder = drive.File()
      ..name = _folderName
      ..mimeType = _folderMime;
    final created = await api.files.create(folder, $fields: 'id');
    return created.id;
  }

  static BookCategory? _categoryFromFolderName(String folderName) {
    final norm = folderName.trim().toLowerCase();
    switch (norm) {
      case 'livros':
      case 'livro':
      case 'books':
      case 'book':
        return BookCategory.book;
      case 'audiobook':
      case 'audiobooks':
      case 'audiolivro':
      case 'audiolivros':
        return BookCategory.audiobook;
      case 'hqs':
      case 'hq':
      case 'comics':
      case 'comic':
      case 'mangas':
      case 'mangás':
      case 'manga':
        return BookCategory.comic;
      default:
        return null;
    }
  }

  /// Recursively lists all files inside [folderId], classifying by root
  /// category folders (`Livros`, `Audiobook`, `HQs`) and tagging files in
  /// subfolders with the subfolder's name as [seriesName].
  Future<void> _scanFolderRecursive(
    drive.DriveApi api,
    String folderId, {
    String? seriesName,
    BookCategory? categoryOverride,
    required List<_RemoteDriveEntry> outEntries,
    required List<drive.File> outRootFiles,
    bool isRoot = false,
  }) async {
    String? pageToken;
    do {
      final res = await api.files.list(
        q: "'$folderId' in parents and trashed = false",
        spaces: 'drive',
        pageSize: 200,
        pageToken: pageToken,
        $fields:
            'nextPageToken, files(id, name, mimeType, size, thumbnailLink, modifiedTime)',
      );
      final files = res.files ?? <drive.File>[];
      for (final f in files) {
        if (f.id == null || f.name == null) continue;
        if (f.mimeType == _folderMime) {
          final folderCat = _categoryFromFolderName(f.name!);
          final nextCat = folderCat ?? categoryOverride;
          final nextSeries = folderCat != null ? seriesName : f.name!.trim();
          await _scanFolderRecursive(
            api,
            f.id!,
            seriesName: nextSeries,
            categoryOverride: nextCat,
            outEntries: outEntries,
            outRootFiles: outRootFiles,
          );
        } else {
          if (isRoot) outRootFiles.add(f);
          outEntries.add(_RemoteDriveEntry(f, seriesName, categoryOverride));
        }
      }
      pageToken = res.nextPageToken;
    } while (pageToken != null);
  }

  Future<String?> _extractRemoteCbzCover(
    String driveId,
    int fileSize,
    Directory coversDir,
  ) async {
    final coverFile = File(p.join(coversDir.path, 'drive_$driveId.jpg'));
    if (await coverFile.exists()) return coverFile.path;

    try {
      final headers = await _currentUser?.authHeaders;
      if (headers == null) return null;

      // Fetch up to the first 2 MB of the CBZ using an HTTP Range request.
      final endByte = fileSize > 0
          ? (fileSize < 2 * 1024 * 1024 ? fileSize - 1 : 2 * 1024 * 1024 - 1)
          : 2 * 1024 * 1024 - 1;
      final url = Uri.parse(
        'https://www.googleapis.com/drive/v3/files/$driveId?alt=media',
      );
      final resp = await http.get(
        url,
        headers: {
          ...headers,
          'Range': 'bytes=0-$endByte',
        },
      ).timeout(const Duration(seconds: 12));

      if (resp.statusCode != 200 && resp.statusCode != 206) return null;
      final bytes = resp.bodyBytes;
      final coverBytes = _extractFirstImageFromZipPrefix(bytes);
      if (coverBytes != null && coverBytes.isNotEmpty) {
        await coverFile.writeAsBytes(coverBytes);
        return coverFile.path;
      }
    } catch (_) {}
    return null;
  }

  Uint8List? _extractFirstImageFromZipPrefix(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    var offset = 0;
    while (offset + 30 <= bytes.length) {
      final sig = bd.getUint32(offset, Endian.little);
      if (sig != 0x04034B50) break; // PK\x03\x04 local file header

      final method = bd.getUint16(offset + 8, Endian.little);
      final compSize = bd.getUint32(offset + 18, Endian.little);
      final nameLen = bd.getUint16(offset + 26, Endian.little);
      final extraLen = bd.getUint16(offset + 28, Endian.little);

      final nameStart = offset + 30;
      final dataStart = nameStart + nameLen + extraLen;
      if (nameStart + nameLen > bytes.length || compSize == 0) break;

      final entryName =
          utf8.decode(bytes.sublist(nameStart, nameStart + nameLen), allowMalformed: true)
              .toLowerCase();
      final dataEnd = dataStart + compSize;
      if (dataEnd > bytes.length) break;

      final isImage = entryName.endsWith('.jpg') ||
          entryName.endsWith('.jpeg') ||
          entryName.endsWith('.png') ||
          entryName.endsWith('.webp');

      if (isImage && (method == 0 || method == 8)) {
        final raw = bytes.sublist(dataStart, dataEnd);
        if (method == 0) return raw;
        return Uint8List.fromList(ZLibDecoder(raw: true).convert(raw));
      }
      offset = dataEnd;
    }
    return null;
  }

  Future<String?> _downloadThumbnail(
    String? thumbnailLink,
    String driveId,
    Directory coversDir,
  ) async {
    if (thumbnailLink == null || thumbnailLink.isEmpty) return null;
    final coverFile = File(p.join(coversDir.path, 'drive_$driveId.jpg'));
    if (await coverFile.exists()) return coverFile.path;
    try {
      final headers = await _currentUser?.authHeaders;
      final resp = await http
          .get(Uri.parse(thumbnailLink), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        await coverFile.writeAsBytes(resp.bodyBytes);
        return coverFile.path;
      }
    } catch (_) {}
    return null;
  }

  /// Fast sync: recursively indexes Drive books (metadata + cover thumbnail only,
  /// no full file downloads) and merges reading progress (`folio_progress.json`).
  Future<DriveSyncResult> syncAll() async {
    if (_isSyncing) {
      return const DriveSyncResult(error: 'Sincronização já em andamento.');
    }
    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final api = await _getDriveApi();
      if (api == null) {
        _lastError = 'Conta Google não conectada.';
        return DriveSyncResult(error: _lastError);
      }

      final folderId = await _getOrCreateFolderId(api);
      if (folderId == null) {
        _lastError = 'Não foi possível acessar a pasta $_folderName no Drive.';
        return DriveSyncResult(error: _lastError);
      }

      final entries = <_RemoteDriveEntry>[];
      final rootFiles = <drive.File>[];
      await _scanFolderRecursive(
        api,
        folderId,
        outEntries: entries,
        outRootFiles: rootFiles,
        isRoot: true,
      );

      final localBooks = await DatabaseService.instance.getBooks();
      final byDriveId = <String, Book>{
        for (final b in localBooks)
          if (b.driveFileId != null) b.driveFileId!: b,
      };
      final byNormName = <String, Book>{
        for (final b in localBooks)
          if (b.localPath.isNotEmpty) Book.normalizeSyncKey(b.localPath): b,
      };

      final appDir = await getApplicationDocumentsDirectory();
      final coversDir = Directory(p.join(appDir.path, 'covers'));
      if (!await coversDir.exists()) {
        await coversDir.create(recursive: true);
      }

      int indexed = 0;

      for (final entry in entries) {
        final rf = entry.file;
        final name = rf.name!;
        final driveId = rf.id!;
        if (name == _progressFileName) continue;

        final format = BookFormatX.fromExtension(p.extension(name));
        if (format == null) continue;

        final normName = name.toLowerCase();
        final existing = byDriveId[driveId] ?? byNormName[normName];

        final title = p.basenameWithoutExtension(name);
        final resolvedSeries =
            entry.seriesName ?? ImportService.inferSeriesName(title);
        final resolvedCategory = entry.categoryOverride ?? format.category;
        final parsedSize = int.tryParse(rf.size ?? '0') ?? 0;

        Future<String?> resolveCover() async {
          final thumb =
              await _downloadThumbnail(rf.thumbnailLink, driveId, coversDir);
          if (thumb != null) return thumb;
          if (format == BookFormat.cbz) {
            return _extractRemoteCbzCover(driveId, parsedSize, coversDir);
          }
          return null;
        }

        if (existing != null) {
          // Link existing book to its Drive ID, folder category, series, and cover without duplicating.
          var newCover = existing.coverPath;
          if (newCover == null || !File(newCover).existsSync()) {
            newCover = await resolveCover();
          }
          final needsUpdate = existing.driveFileId != driveId ||
              existing.category != resolvedCategory ||
              (entry.seriesName != null &&
                  existing.seriesName != entry.seriesName) ||
              newCover != existing.coverPath;
          if (needsUpdate) {
            final updated = existing.copyWith(
              driveFileId: driveId,
              category: resolvedCategory,
              seriesName: entry.seriesName ?? existing.seriesName,
              coverPath: newCover,
            );
            await DatabaseService.instance.upsertBook(updated);
          }
          continue;
        }

        final coverPath = await resolveCover();
        final cloudBook = Book(
          id: 'drive_$driveId',
          title: title,
          author: 'Google Drive',
          category: resolvedCategory,
          format: format,
          localPath: '',
          coverPath: coverPath,
          driveFileId: driveId,
          addedAt: rf.modifiedTime ?? DateTime.now(),
          fileSize: parsedSize,
          seriesName: resolvedSeries,
        );
        await DatabaseService.instance.upsertBook(cloudBook);
        indexed++;
      }

      drive.File? remoteProgressFile;
      for (final f in rootFiles) {
        if (f.name == _progressFileName) {
          remoteProgressFile = f;
          break;
        }
      }

      final updatedProgress = await _syncProgressInternal(
        api,
        folderId,
        remoteProgressFile,
      );

      await PreferencesService.instance.markSyncedNow();

      return DriveSyncResult(
        indexedBooks: indexed,
        updatedProgressCount: updatedProgress,
      );
    } catch (e) {
      _lastError = e.toString();
      return DriveSyncResult(error: _lastError);
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  /// Downloads a single cloud-only book on demand, preserving its ID,
  /// series, reading progress, and reading time.
  Future<Book?> downloadBook(Book book) async {
    final driveId = book.driveFileId;
    if (driveId == null) return null;
    if (_downloadingBookIds.contains(book.id)) return null;

    _downloadingBookIds.add(book.id);
    notifyListeners();

    try {
      final api = await _getDriveApi();
      if (api == null) return null;

      final metaFile = await api.files.get(
        driveId,
        $fields: 'id, name, size',
      ) as drive.File;
      final fileName = metaFile.name ?? '${book.title}.${book.format.name}';

      final appDir = await getApplicationDocumentsDirectory();
      final driveCacheDir = Directory(p.join(appDir.path, 'drive_books'));
      final coversDir = Directory(p.join(appDir.path, 'covers'));
      await driveCacheDir.create(recursive: true);
      await coversDir.create(recursive: true);

      final targetPath = p.join(driveCacheDir.path, '${driveId}_$fileName');
      final media = await api.files.get(
        driveId,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ) as drive.Media;

      final outFile = File(targetPath);
      final sink = outFile.openWrite();
      await media.stream.pipe(sink);
      await sink.flush();
      await sink.close();

      var title = book.title;
      var author = book.author;
      var coverPath = book.coverPath;
      var totalPages = book.totalPages;
      final localCoverPath = p.join(coversDir.path, '${book.id}.jpg');

      try {
        if (book.format == BookFormat.epub) {
          final meta = await EpubService.instance.parseEpub(
            targetPath,
            coverSavePath: localCoverPath,
          );
          if (meta.title.isNotEmpty) title = meta.title;
          if (meta.author.isNotEmpty) author = meta.author;
          if (meta.coverPath != null) coverPath = meta.coverPath;
          totalPages = meta.chapters.length.clamp(1, 99999);
        } else if (book.format == BookFormat.pdf) {
          totalPages = await PdfNativeService.instance.getPageCount(targetPath);
          final ok = await PdfNativeService.instance.renderCover(
            targetPath,
            localCoverPath,
          );
          if (ok) coverPath = localCoverPath;
        } else if (book.format == BookFormat.cbz ||
            book.format == BookFormat.cbr) {
          final count = await ComicService.instance.extractCoverAndCount(
            targetPath,
            localCoverPath,
          );
          if (count > 0) totalPages = count;
          if (File(localCoverPath).existsSync()) coverPath = localCoverPath;
        }
      } catch (_) {}

      final updated = book.copyWith(
        title: title,
        author: author,
        localPath: targetPath,
        coverPath: coverPath,
        totalPages: totalPages,
        fileSize: await outFile.length(),
      );
      await DatabaseService.instance.upsertBook(updated);
      return updated;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('GoogleDriveService.downloadBook error: $e');
      return null;
    } finally {
      _downloadingBookIds.remove(book.id);
      notifyListeners();
    }
  }

  /// Lightweight sync of `folio_progress.json` only (e.g. when closing or finishing a book).
  Future<void> syncProgressOnly() async {
    if (_isSyncing || !isSignedIn) return;
    try {
      final api = await _getDriveApi();
      if (api == null) return;
      final folderId = await _getOrCreateFolderId(api);
      if (folderId == null) return;

      final res = await api.files.list(
        q: "'$folderId' in parents and name = '$_progressFileName' and trashed = false",
        spaces: 'drive',
        $fields: 'files(id, name)',
      );
      final progressFile =
          (res.files != null && res.files!.isNotEmpty) ? res.files!.first : null;

      await _syncProgressInternal(api, folderId, progressFile);
      await PreferencesService.instance.markSyncedNow();
    } catch (e) {
      debugPrint('GoogleDriveService.syncProgressOnly error: $e');
    }
  }

  Future<int> _syncProgressInternal(
    drive.DriveApi api,
    String folderId,
    drive.File? remoteProgressFile,
  ) async {
    Map<String, dynamic> remoteMap = <String, dynamic>{};

    if (remoteProgressFile?.id != null) {
      final media = await api.files.get(
        remoteProgressFile!.id!,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ) as drive.Media;
      final bytes = await media.stream.fold<List<int>>(
        <int>[],
        (prev, element) => prev..addAll(element),
      );
      if (bytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) {
          remoteMap = decoded;
        }
      }
    }

    final localBooks = await DatabaseService.instance.getBooks();
    int updatedLocally = 0;

    for (final book in localBooks) {
      final primaryKey = book.syncKey;
      final nameKey = book.localPath.isNotEmpty
          ? Book.normalizeSyncKey(book.localPath)
          : '${book.title.toLowerCase()}.${book.format.name}';

      final remoteRaw = remoteMap[primaryKey] ?? remoteMap[nameKey];
      final localLastRead = book.lastReadAt?.millisecondsSinceEpoch ?? 0;

      if (remoteRaw is Map<String, dynamic>) {
        final remoteLastRead = (remoteRaw['lastReadAt'] as int?) ?? 0;
        final remoteFinished = (remoteRaw['isFinished'] as bool?) ?? false;
        final remoteReadingSec = (remoteRaw['readingSeconds'] as int?) ?? 0;

        if (remoteLastRead > localLastRead ||
            (remoteFinished && !book.isFinished && remoteLastRead >= localLastRead)) {
          final updated = book.copyWith(
            currentPage: (remoteRaw['currentPage'] as int?) ?? book.currentPage,
            totalPages: (remoteRaw['totalPages'] as int?) ?? book.totalPages,
            audioPositionMs:
                (remoteRaw['audioPositionMs'] as int?) ?? book.audioPositionMs,
            audioDurationMs:
                (remoteRaw['audioDurationMs'] as int?) ?? book.audioDurationMs,
            isFinished: remoteFinished || book.isFinished,
            readingSeconds: remoteReadingSec > book.readingSeconds
                ? remoteReadingSec
                : book.readingSeconds,
            lastReadAt: remoteLastRead > 0
                ? DateTime.fromMillisecondsSinceEpoch(remoteLastRead)
                : book.lastReadAt,
          );
          await DatabaseService.instance.upsertBook(updated);
          updatedLocally++;

          // Ensure canonical key is also stored in remoteMap
          remoteMap[primaryKey] = <String, dynamic>{
            'currentPage': updated.currentPage,
            'totalPages': updated.totalPages,
            'audioPositionMs': updated.audioPositionMs,
            'audioDurationMs': updated.audioDurationMs,
            'isFinished': updated.isFinished,
            'readingSeconds': updated.readingSeconds,
            'lastReadAt': remoteLastRead,
          };
          continue;
        }
      }

      // Local is newer or remote doesn't have this book yet
      remoteMap[primaryKey] = <String, dynamic>{
        'currentPage': book.currentPage,
        'totalPages': book.totalPages,
        'audioPositionMs': book.audioPositionMs,
        'audioDurationMs': book.audioDurationMs,
        'isFinished': book.isFinished,
        'readingSeconds': book.readingSeconds,
        'lastReadAt': localLastRead,
      };
    }

    final jsonBytes = utf8.encode(jsonEncode(remoteMap));
    final media = drive.Media(Stream.value(jsonBytes), jsonBytes.length);

    if (remoteProgressFile?.id != null) {
      await api.files.update(
        drive.File()..name = _progressFileName,
        remoteProgressFile!.id!,
        uploadMedia: media,
      );
    } else {
      await api.files.create(
        drive.File()
          ..name = _progressFileName
          ..parents = <String>[folderId],
        uploadMedia: media,
      );
    }

    return updatedLocally;
  }
}
