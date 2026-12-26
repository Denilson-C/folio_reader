import 'dart:async';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/book.dart';

/// Local SQLite persistence for library items, highlights, SMB servers, and daily reading logs.
class DatabaseService {
  static final DatabaseService instance = DatabaseService._();
  DatabaseService._();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(docsDir.path, 'folio_reader.db');
    _db = await openDatabase(
      dbPath,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE books (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            author TEXT,
            category TEXT NOT NULL,
            format TEXT NOT NULL,
            localPath TEXT NOT NULL,
            coverPath TEXT,
            smbServerId TEXT,
            smbPath TEXT,
            driveFileId TEXT,
            totalPages INTEGER DEFAULT 1,
            currentPage INTEGER DEFAULT 0,
            audioDurationMs INTEGER DEFAULT 0,
            audioPositionMs INTEGER DEFAULT 0,
            readingSeconds INTEGER DEFAULT 0,
            addedAt INTEGER NOT NULL,
            lastReadAt INTEGER,
            isFinished INTEGER DEFAULT 0,
            fileSize INTEGER DEFAULT 0,
            isAdult INTEGER DEFAULT 0,
            seriesName TEXT
          )
        ''');

        await db.execute('''
          CREATE TABLE highlights (
            id TEXT PRIMARY KEY,
            bookId TEXT NOT NULL,
            bookTitle TEXT NOT NULL,
            pageIndex INTEGER DEFAULT 0,
            excerpt TEXT NOT NULL,
            note TEXT,
            colorValue INTEGER DEFAULT 4287390265,
            createdAt INTEGER NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE smb_servers (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            host TEXT NOT NULL,
            domain TEXT,
            username TEXT,
            defaultShare TEXT,
            watchedFolder TEXT,
            lastSyncAt INTEGER
          )
        ''');

        await db.execute('''
          CREATE TABLE reading_logs (
            dateKey TEXT PRIMARY KEY,
            seconds INTEGER DEFAULT 0
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE books ADD COLUMN isAdult INTEGER DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE books ADD COLUMN seriesName TEXT',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE books ADD COLUMN driveFileId TEXT',
          );
          await db.execute(
            'ALTER TABLE books ADD COLUMN readingSeconds INTEGER DEFAULT 0',
          );
        }
      },
    );
    return _db!;
  }

  static String dateKeyFor(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<List<Book>> getBooks({BookCategory? category}) async {
    final db = await database;
    final rows = await db.query(
      'books',
      where: category != null ? 'category = ?' : null,
      whereArgs: category != null ? [category.name] : null,
      orderBy: 'COALESCE(lastReadAt, addedAt) DESC',
    );
    return rows.map(Book.fromMap).toList();
  }

  Future<Book?> getBookById(String id) async {
    final db = await database;
    final rows = await db.query('books', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return Book.fromMap(rows.first);
  }

  Future<Book?> findBookBySmbPath(String smbPath) async {
    final db = await database;
    final rows =
        await db.query('books', where: 'smbPath = ?', whereArgs: [smbPath]);
    if (rows.isEmpty) return null;
    return Book.fromMap(rows.first);
  }

  Future<void> upsertBook(Book book) async {
    final db = await database;
    await db.insert(
      'books',
      book.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteBook(String id) async {
    final db = await database;
    await db.delete('books', where: 'id = ?', whereArgs: [id]);
    await db.delete('highlights', where: 'bookId = ?', whereArgs: [id]);
  }

  Future<void> deleteBooks(List<String> ids) async {
    if (ids.isEmpty) return;
    final db = await database;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.delete('books', where: 'id IN ($placeholders)', whereArgs: ids);
    await db.delete('highlights', where: 'bookId IN ($placeholders)', whereArgs: ids);
  }

  Future<void> addHighlight(HighlightNote highlight) async {
    final db = await database;
    await db.insert(
      'highlights',
      highlight.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<HighlightNote>> getHighlights({String? query}) async {
    final db = await database;
    if (query == null || query.trim().isEmpty) {
      final rows = await db.query('highlights', orderBy: 'createdAt DESC');
      return rows.map(HighlightNote.fromMap).toList();
    }
    final q = '%${query.trim()}%';
    final rows = await db.query(
      'highlights',
      where: 'excerpt LIKE ? OR note LIKE ? OR bookTitle LIKE ?',
      whereArgs: [q, q, q],
      orderBy: 'createdAt DESC',
    );
    return rows.map(HighlightNote.fromMap).toList();
  }

  Future<void> deleteHighlight(String id) async {
    final db = await database;
    await db.delete('highlights', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<SmbServerConfig>> getSmbServers() async {
    final db = await database;
    final rows = await db.query('smb_servers', orderBy: 'name ASC');
    return rows.map(SmbServerConfig.fromMap).toList();
  }

  Future<void> upsertSmbServer(SmbServerConfig server) async {
    final db = await database;
    await db.insert(
      'smb_servers',
      server.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSmbServer(String id) async {
    final db = await database;
    await db.delete('smb_servers', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> addReadingSeconds(int seconds, {DateTime? date}) async {
    if (seconds <= 0) return;
    final db = await database;
    final key = dateKeyFor(date ?? DateTime.now());
    await db.rawInsert('''
      INSERT INTO reading_logs (dateKey, seconds) VALUES (?, ?)
      ON CONFLICT(dateKey) DO UPDATE SET seconds = seconds + excluded.seconds
    ''', [key, seconds]);
  }

  Future<Map<String, int>> getReadingLogsMap() async {
    final db = await database;
    final rows = await db.query('reading_logs');
    return {
      for (final r in rows) r['dateKey'] as String: (r['seconds'] as int?) ?? 0,
    };
  }

  Future<int> getTodayReadingSeconds() async {
    final db = await database;
    final key = dateKeyFor(DateTime.now());
    final rows = await db
        .query('reading_logs', where: 'dateKey = ?', whereArgs: [key]);
    if (rows.isEmpty) return 0;
    return (rows.first['seconds'] as int?) ?? 0;
  }

  Future<void> mergeReadingSeconds(String dateKey, int remoteSeconds) async {
    final db = await database;
    await db.rawInsert('''
      INSERT INTO reading_logs (dateKey, seconds) VALUES (?, ?)
      ON CONFLICT(dateKey) DO UPDATE SET seconds = MAX(seconds, excluded.seconds)
    ''', [dateKey, remoteSeconds]);
  }
}
