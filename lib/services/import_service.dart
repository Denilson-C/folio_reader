import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/book.dart';
import 'comic_service.dart';
import 'database_service.dart';
import 'epub_service.dart';
import 'path_classifier.dart';
import 'pdf_native_service.dart';
import 'preferences_service.dart';

/// Handles importing EPUB, PDF, CBZ/CBR, and MP3/M4B files from Android device storage.
class ImportService {
  static final ImportService instance = ImportService._();
  ImportService._();

  static const _storageChannel = MethodChannel('dev.denil.folio_reader/storage');

  Future<bool> ensureAllFilesAccess({bool prompt = true}) async {
    if (!Platform.isAndroid) return true;
    try {
      final has =
          await _storageChannel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
      if (has) return true;
      if (prompt) {
        await _storageChannel.invokeMethod<bool>('requestAllFilesAccess');
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  Future<String?> pickWatchedDirectory() async {
    await ensureAllFilesAccess(prompt: true);
    // ignore: deprecated_member_use
    return FilePicker.getDirectoryPath(
      dialogTitle: 'Selecionar pasta vigiada',
    );
  }

  Future<List<Book>> scanWatchedLocalFolders({
    bool ignoreToggle = false,
    bool promptPermission = false,
  }) async {
    final prefs = PreferencesService.instance;
    if (!ignoreToggle && !prefs.watchedSyncEnabled) {
      return [];
    }
    if (prefs.watchedLocalFolders.isEmpty) {
      return [];
    }
    final hasPerm = await ensureAllFilesAccess(prompt: promptPermission);
    if (!hasPerm) {
      if (promptPermission) {
        throw Exception(
          'Permita "Acesso a todos os arquivos" nas configurações do Android e toque em Varrer agora novamente.',
        );
      }
      return [];
    }

    final existingBooks = await DatabaseService.instance.getBooks();
    final existingNames = {
      for (final b in existingBooks) '${b.title.toLowerCase()}::${b.format.name}'
    };

    final imported = <Book>[];
    for (final dirPath in prefs.watchedLocalFolders) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final format = BookFormatX.fromExtension(p.extension(name));
        if (format == null) continue;
        final baseTitle = p.basenameWithoutExtension(name).toLowerCase();
        if (existingNames.contains('$baseTitle::${format.name}')) continue;
        final book = await _importSingleFile(
          entity.path,
          name,
          format,
          rootPath: dirPath,
        );
        if (book != null) {
          imported.add(book);
          existingNames.add('${book.title.toLowerCase()}::${format.name}');
        }
      }
    }
    return imported;
  }

  Future<List<Book>> pickAndImportFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'pdf', 'cbz', 'cbr', 'mp3', 'm4b'],
    );
    if (files.isEmpty) return [];

    final imported = <Book>[];
    for (final picked in files) {
      final sourcePath = picked.path;
      if (sourcePath == null) continue;
      final format = BookFormatX.fromExtension(p.extension(picked.name));
      if (format == null) continue;
      final book = await _importSingleFile(sourcePath, picked.name, format);
      if (book != null) imported.add(book);
    }
    return imported;
  }

  Future<Book?> _importSingleFile(
    String sourcePath,
    String fileName,
    BookFormat format, {
    String? rootPath,
  }) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final booksDir = Directory(p.join(docsDir.path, 'library_files'));
    final coversDir = Directory(p.join(docsDir.path, 'covers'));
    await booksDir.create(recursive: true);
    await coversDir.create(recursive: true);

    final id = '${DateTime.now().microsecondsSinceEpoch}';
    final destPath = p.join(booksDir.path, '${id}_$fileName');
    final copied = await File(sourcePath).copy(destPath);
    final coverPath = p.join(coversDir.path, '$id.jpg');

    var title = p.basenameWithoutExtension(fileName);
    var author = 'Autor desconhecido';
    String? finalCover;
    var totalPages = 1;

    try {
      if (format == BookFormat.epub) {
        final meta = await EpubService.instance.parseEpub(
          copied.path,
          coverSavePath: coverPath,
        );
        title = meta.title;
        author = meta.author;
        finalCover = meta.coverPath;
        totalPages = meta.chapters.length.clamp(1, 99999);
      } else if (format == BookFormat.pdf) {
        totalPages = await PdfNativeService.instance.getPageCount(copied.path);
        final ok = await PdfNativeService.instance.renderCover(
          copied.path,
          coverPath,
        );
        if (ok) finalCover = coverPath;
      } else if (format == BookFormat.cbz || format == BookFormat.cbr) {
        final count = await ComicService.instance.extractCoverAndCount(
          copied.path,
          coverPath,
        );
        totalPages = count > 0 ? count : 1;
        if (File(coverPath).existsSync()) finalCover = coverPath;
      }
    } catch (_) {
      // Keep fallback title/cover if metadata parsing fails.
    }

    // +18 e série vêm das pastas do arquivo; título é o fallback da série.
    final classification = classifyPath(sourcePath, rootPath: rootPath);

    final book = Book(
      id: id,
      title: title,
      author: author,
      category: format.category,
      format: format,
      localPath: copied.path,
      coverPath: finalCover,
      totalPages: totalPages,
      addedAt: DateTime.now(),
      fileSize: await copied.length(),
      isAdult: classification.isAdult,
      seriesName: classification.seriesName ?? inferSeriesName(title),
    );
    await DatabaseService.instance.upsertBook(book);
    return book;
  }

  static String? inferSeriesName(String title) {
    final cleaned = title
        .replaceAll(
          RegExp(
            r'\s*(?:[-–—]?\s*(?:vol\.?|v\.?|cap\.?|ch\.?|cp\.?|#|parte)\s*\d+|\s+\d+)\s*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    if (cleaned.isNotEmpty && cleaned != title.trim()) {
      return cleaned;
    }
    return null;
  }
}
