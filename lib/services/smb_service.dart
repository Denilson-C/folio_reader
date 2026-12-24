import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:smb_connect/smb_connect.dart';
// ignore: implementation_imports
import 'package:smb_connect/src/connect/impl/base_configuration.dart';
// ignore: implementation_imports
import 'package:smb_connect/src/exceptions.dart';
// ignore: implementation_imports
import 'package:smb_connect/src/smb/ntlm_password_authenticator.dart';
// ignore: implementation_imports
import 'package:smb_connect/src/smb_constants.dart';

import '../models/book.dart';
import 'comic_service.dart';
import 'database_service.dart';
import 'epub_service.dart';
import 'import_service.dart';
import 'path_classifier.dart';
import 'pdf_native_service.dart';
import 'preferences_service.dart';

class SmbSyncResult {
  final int downloadedBooks;
  final int mergedProgressCount;
  final int mergedHighlightsCount;
  final String message;

  const SmbSyncResult({
    required this.downloadedBooks,
    required this.mergedProgressCount,
    required this.mergedHighlightsCount,
    required this.message,
  });
}

/// Manages SMB NAS connections, browsing, offline book downloads, watched folders, and progress sync.
class SmbService {
  static final SmbService instance = SmbService._();
  SmbService._();

  static const syncFileName = 'folio_reader_sync.json';

  static String formatError(Object error) {
    if (error is SmbException) {
      return 'SMB: ${error.message}';
    }
    if (error is SmbConnectException) {
      return 'Conexão SMB: ${error.message}';
    }
    return error.toString();
  }

  Future<SmbConnect> connectServer(SmbServerConfig server) async {
    final password = await PreferencesService.instance.getSmbPassword(server.id);
    final cleanHost = server.host
        .trim()
        .replaceFirst(RegExp(r'^smb://', caseSensitive: false), '')
        .split('/')
        .first;
    var user = server.username.trim();
    var dom = server.domain.trim();
    if (user.contains('\\') && dom.isEmpty) {
      final parts = user.split('\\');
      dom = parts.first;
      user = parts.sublist(1).join('\\');
    }

    if (user.isEmpty) {
      try {
        return await SmbConnect.connect(
          BaseConfiguration(
            credentials: NtlmPasswordAuthenticator(),
            username: '',
            password: '',
            domain: '',
            bufferCacheSize: 0x1FFF,
          ),
          cleanHost,
        );
      } catch (_) {
        return SmbConnect.connectAuth(
          host: cleanHost,
          username: 'guest',
          password: '',
          domain: dom,
        );
      }
    }

    try {
      return await SmbConnect.connectAuth(
        host: cleanHost,
        username: user,
        password: password,
        domain: dom,
      );
    } on SmbAuthException {
      if (dom.isEmpty) {
        return SmbConnect.connectAuth(
          host: cleanHost,
          username: user,
          password: password,
          domain: 'WORKGROUP',
        );
      }
      rethrow;
    }
  }

  Future<bool> testConnection(SmbServerConfig server) async {
    SmbConnect? conn;
    try {
      conn = await connectServer(server);
      await conn.listShares();
      return true;
    } finally {
      await conn?.close();
    }
  }

  Future<List<SmbFile>> listEntries(
    SmbServerConfig server, {
    SmbFile? folder,
  }) async {
    final conn = await connectServer(server);
    try {
      if (folder == null) {
        final shares = await conn.listShares();
        return shares
            .where((s) => !s.name.endsWith('\$'))
            .map(
              (s) => SmbFile(
                '/${s.name}',
                '\\',
                s.name,
                s.createTime,
                s.lastModified,
                s.lastAccess,
                SmbConstants.ATTR_DIRECTORY,
                0,
                true,
              ),
            )
            .toList();
      }
      final target = folder.share == 'IPC\$'
          ? SmbFile(
              '/${folder.name}',
              '\\',
              folder.name,
              folder.createTime,
              folder.lastModified,
              folder.lastAccess,
              SmbConstants.ATTR_DIRECTORY,
              0,
              true,
            )
          : folder;
      final files = await conn.listFiles(target);
      files.sort((a, b) {
        if (a.isDirectory() != b.isDirectory()) {
          return a.isDirectory() ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return files;
    } finally {
      await conn.close();
    }
  }

  Future<Book> downloadAndImportSmbFile({
    required SmbServerConfig server,
    required SmbFile remoteFile,
    void Function(int received, int total)? onProgress,
  }) async {
    final ext = p.extension(remoteFile.name).toLowerCase();
    final format = BookFormatX.fromExtension(ext);
    if (format == null) {
      throw Exception('Formato não suportado: $ext');
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final booksDir = Directory(p.join(docsDir.path, 'library_files'));
    final coversDir = Directory(p.join(docsDir.path, 'covers'));
    await booksDir.create(recursive: true);
    await coversDir.create(recursive: true);

    final safeName = '${DateTime.now().millisecondsSinceEpoch}_${remoteFile.name}';
    final localPath = p.join(booksDir.path, safeName);
    final localFile = File(localPath);

    final conn = await connectServer(server);
    try {
      final stream = await conn.openRead(remoteFile);
      final sink = localFile.openWrite();
      var received = 0;
      await for (final chunk in stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, remoteFile.size);
      }
      await sink.flush();
      await sink.close();
    } finally {
      await conn.close();
    }

    return _indexImportedFile(
      localFile: localFile,
      originalName: remoteFile.name,
      format: format,
      coversDir: coversDir,
      smbServerId: server.id,
      smbPath: remoteFile.path,
    );
  }

  /// Syncs watched folder (if set) and performs bidirectional progress + highlights sync via JSON on NAS.
  Future<SmbSyncResult> syncWithServer(SmbServerConfig server) async {
    final db = DatabaseService.instance;
    final conn = await connectServer(server);
    var downloaded = 0;
    var mergedProgress = 0;
    var mergedHighlights = 0;

    try {
      // 1. Sync watched folders (supports multiple '|' separated paths)
      final watchedList = (server.watchedFolder ?? '')
          .split('|')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      for (final folderPath in watchedList) {
        final watchedDir = await conn.file(folderPath);
        if (watchedDir.isExists && watchedDir.isDirectory()) {
          final items = await conn.listFiles(watchedDir);
          final toDownload = <SmbFile>[];
          for (final item in items) {
            if (item.isDirectory()) continue;
            final format = BookFormatX.fromExtension(p.extension(item.name));
            if (format == null) continue;
            final existing = await db.findBookBySmbPath(item.path);
            if (existing == null || !File(existing.localPath).existsSync()) {
              toDownload.add(item);
            }
          }
          for (final item in toDownload) {
            await downloadAndImportSmbFile(server: server, remoteFile: item);
            downloaded++;
          }
        }
      }

      // 2. Determine share root for folio_reader_sync.json
      String? targetShare = server.defaultShare;
      if (targetShare == null || targetShare.isEmpty) {
        final shares = await conn.listShares();
        final usable = shares.where((s) => !s.name.endsWith('\$')).toList();
        if (usable.isNotEmpty) {
          targetShare = usable.first.name;
        }
      }

      if (targetShare != null && targetShare.isNotEmpty) {
        final remoteSyncPath = '/$targetShare/$syncFileName';
        Map<String, dynamic> remotePayload = {};
        try {
          final remoteFile = await conn.file(remoteSyncPath);
          if (remoteFile.isExists) {
            final stream = await conn.openRead(remoteFile);
            final bytes = <int>[];
            await for (final chunk in stream) {
              bytes.addAll(chunk);
            }
            if (bytes.isNotEmpty) {
              remotePayload = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
            }
          }
        } catch (_) {
          remotePayload = {};
        }

        // Merge reading logs
        final remoteLogs =
            (remotePayload['readingLogs'] as Map<String, dynamic>?) ?? {};
        for (final entry in remoteLogs.entries) {
          await db.mergeReadingSeconds(entry.key, (entry.value as num).toInt());
        }

        // Merge book progress by title/filename key
        final localBooks = await db.getBooks();
        final remoteProgress =
            (remotePayload['booksProgress'] as Map<String, dynamic>?) ?? {};
        final mergedProgressMap = <String, dynamic>{...remoteProgress};

        for (final book in localBooks) {
          final syncKey = '${book.title}::${book.format.name}';
          final remoteItem = remoteProgress[syncKey] as Map<String, dynamic>?;
          final localTs = book.lastReadAt?.millisecondsSinceEpoch ?? 0;
          final remoteTs = (remoteItem?['lastReadAt'] as int?) ?? 0;

          if (remoteItem != null && remoteTs > localTs) {
            final updated = book.copyWith(
              currentPage: (remoteItem['currentPage'] as int?) ?? book.currentPage,
              audioPositionMs:
                  (remoteItem['audioPositionMs'] as int?) ?? book.audioPositionMs,
              isFinished: (remoteItem['isFinished'] as bool?) ?? book.isFinished,
              lastReadAt: DateTime.fromMillisecondsSinceEpoch(remoteTs),
            );
            await db.upsertBook(updated);
            mergedProgress++;
          } else {
            mergedProgressMap[syncKey] = {
              'currentPage': book.currentPage,
              'audioPositionMs': book.audioPositionMs,
              'isFinished': book.isFinished,
              'lastReadAt': localTs,
            };
          }
        }

        // Merge highlights
        final localHighlights = await db.getHighlights();
        final localIds = {for (final h in localHighlights) h.id};
        final remoteHighlightsRaw =
            (remotePayload['highlights'] as List<dynamic>?) ?? [];
        final mergedHighlightsMap = <String, Map<String, dynamic>>{
          for (final h in localHighlights) h.id: h.toSyncJson(),
        };

        for (final raw in remoteHighlightsRaw) {
          final map = raw as Map<String, dynamic>;
          final h = HighlightNote.fromSyncJson(map);
          if (!localIds.contains(h.id)) {
            await db.addHighlight(h);
            mergedHighlightsMap[h.id] = map;
            mergedHighlights++;
          }
        }

        final allLogs = await db.getReadingLogsMap();
        final outPayload = jsonEncode({
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
          'readingLogs': allLogs,
          'booksProgress': mergedProgressMap,
          'highlights': mergedHighlightsMap.values.toList(),
        });

        var remoteFile = await conn.file(remoteSyncPath);
        if (!remoteFile.isExists) {
          remoteFile = await conn.createFile(remoteSyncPath);
        }
        final sink = await conn.openWrite(remoteFile);
        sink.add(utf8.encode(outPayload));
        await sink.flush();
        await sink.close();
      }

      final now = DateTime.now();
      await db.upsertSmbServer(server.copyWith(lastSyncAt: now));
      await PreferencesService.instance.markSyncedNow();

      return SmbSyncResult(
        downloadedBooks: downloaded,
        mergedProgressCount: mergedProgress,
        mergedHighlightsCount: mergedHighlights,
        message:
            'Sincronização concluída ($downloaded novos, $mergedProgress progressos, $mergedHighlights grifos).',
      );
    } finally {
      await conn.close();
    }
  }

  Future<Book> _indexImportedFile({
    required File localFile,
    required String originalName,
    required BookFormat format,
    required Directory coversDir,
    String? smbServerId,
    String? smbPath,
  }) async {
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final coverPath = p.join(coversDir.path, '$id.jpg');
    var title = p.basenameWithoutExtension(originalName);
    var author = 'Autor desconhecido';
    String? finalCover;
    var totalPages = 1;

    if (format == BookFormat.epub) {
      final meta = await EpubService.instance.parseEpub(
        localFile.path,
        coverSavePath: coverPath,
      );
      title = meta.title;
      author = meta.author;
      finalCover = meta.coverPath;
      totalPages = meta.chapters.length.clamp(1, 99999);
    } else if (format == BookFormat.pdf) {
      totalPages = await PdfNativeService.instance.getPageCount(localFile.path);
      final ok = await PdfNativeService.instance.renderCover(
        localFile.path,
        coverPath,
      );
      if (ok) finalCover = coverPath;
    } else if (format == BookFormat.cbz || format == BookFormat.cbr) {
      final count = await ComicService.instance.extractCoverAndCount(
        localFile.path,
        coverPath,
      );
      totalPages = count > 0 ? count : 1;
      if (File(coverPath).existsSync()) finalCover = coverPath;
    }

    // +18 e série vêm das pastas no NAS (smbPath); título é o fallback.
    final classification = classifyPath(smbPath ?? originalName);

    final book = Book(
      id: id,
      title: title,
      author: author,
      category: format.category,
      format: format,
      localPath: localFile.path,
      coverPath: finalCover,
      smbServerId: smbServerId,
      smbPath: smbPath,
      totalPages: totalPages,
      addedAt: DateTime.now(),
      fileSize: await localFile.length(),
      isAdult: classification.isAdult,
      seriesName:
          classification.seriesName ?? ImportService.inferSeriesName(title),
    );
    await DatabaseService.instance.upsertBook(book);
    return book;
  }
}
