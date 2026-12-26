import 'dart:convert';

/// High-level library tab category matching the Biblioteca segmented tabs.
enum BookCategory {
  book,
  audiobook,
  comic,
}

/// Supported local and NAS media formats.
enum BookFormat {
  epub,
  pdf,
  cbz,
  cbr,
  mp3,
  m4b,
}

extension BookFormatX on BookFormat {
  String get extensionName => name;

  BookCategory get category {
    switch (this) {
      case BookFormat.epub:
      case BookFormat.pdf:
        return BookCategory.book;
      case BookFormat.cbz:
      case BookFormat.cbr:
        return BookCategory.comic;
      case BookFormat.mp3:
      case BookFormat.m4b:
        return BookCategory.audiobook;
    }
  }

  static BookFormat? fromExtension(String ext) {
    final clean = ext.toLowerCase().replaceAll('.', '').trim();
    for (final value in BookFormat.values) {
      if (value.name == clean) return value;
    }
    return null;
  }
}

/// Represents a book, comic, or audiobook in the user's library.
class Book {
  final String id;
  final String title;
  final String author;
  final BookCategory category;
  final BookFormat format;
  final String localPath;
  final String? coverPath;
  final String? smbServerId;
  final String? smbPath;
  final String? driveFileId;
  final int totalPages;
  final int currentPage;
  final int audioDurationMs;
  final int audioPositionMs;
  final int readingSeconds;
  final DateTime addedAt;
  final DateTime? lastReadAt;
  final bool isFinished;
  final int fileSize;
  final bool isAdult;
  final String? seriesName;

  const Book({
    required this.id,
    required this.title,
    required this.author,
    required this.category,
    required this.format,
    required this.localPath,
    this.coverPath,
    this.smbServerId,
    this.smbPath,
    this.driveFileId,
    this.totalPages = 1,
    this.currentPage = 0,
    this.audioDurationMs = 0,
    this.audioPositionMs = 0,
    this.readingSeconds = 0,
    required this.addedAt,
    this.lastReadAt,
    this.isFinished = false,
    this.fileSize = 0,
    this.isAdult = false,
    this.seriesName,
  });

  double get progressFraction {
    if (isFinished) return 1.0;
    if (category == BookCategory.audiobook) {
      if (audioDurationMs <= 0) return 0.0;
      return (audioPositionMs / audioDurationMs).clamp(0.0, 1.0);
    }
    if (totalPages <= 1) return currentPage > 0 ? 1.0 : 0.0;
    return ((currentPage + 1) / totalPages).clamp(0.0, 1.0);
  }

  int get progressPercent => (progressFraction * 100).round();

  String get statusLabel {
    if (isFinished) return 'Lido';
    if (category == BookCategory.audiobook) {
      if (audioPositionMs <= 0) return 'Novo';
      return '$progressPercent%';
    }
    if (lastReadAt == null && currentPage == 0) return 'Novo';
    return 'Pág. ${currentPage + 1}';
  }

  bool get isCloudOnly => localPath.isEmpty;

  /// Normalized filename key (strips leading `<digits>_` timestamp prefix)
  /// so progress matches across devices even when local filenames differ.
  static String normalizeSyncKey(String pathOrName) {
    final base = pathOrName.split(RegExp(r'[/\\]')).last.trim().toLowerCase();
    return base.replaceFirst(RegExp(r'^\d+_'), '');
  }

  String get syncKey =>
      driveFileId ?? (localPath.isNotEmpty ? normalizeSyncKey(localPath) : id);

  Book copyWith({
    String? title,
    String? author,
    BookCategory? category,
    String? localPath,
    String? coverPath,
    String? smbServerId,
    String? smbPath,
    String? driveFileId,
    int? totalPages,
    int? currentPage,
    int? audioDurationMs,
    int? audioPositionMs,
    int? readingSeconds,
    DateTime? lastReadAt,
    bool? isFinished,
    int? fileSize,
    bool? isAdult,
    String? seriesName,
  }) {
    return Book(
      id: id,
      title: title ?? this.title,
      author: author ?? this.author,
      category: category ?? this.category,
      format: format,
      localPath: localPath ?? this.localPath,
      coverPath: coverPath ?? this.coverPath,
      smbServerId: smbServerId ?? this.smbServerId,
      smbPath: smbPath ?? this.smbPath,
      driveFileId: driveFileId ?? this.driveFileId,
      totalPages: totalPages ?? this.totalPages,
      currentPage: currentPage ?? this.currentPage,
      audioDurationMs: audioDurationMs ?? this.audioDurationMs,
      audioPositionMs: audioPositionMs ?? this.audioPositionMs,
      readingSeconds: readingSeconds ?? this.readingSeconds,
      addedAt: addedAt,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      isFinished: isFinished ?? this.isFinished,
      fileSize: fileSize ?? this.fileSize,
      isAdult: isAdult ?? this.isAdult,
      seriesName: seriesName ?? this.seriesName,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'author': author,
        'category': category.name,
        'format': format.name,
        'localPath': localPath,
        'coverPath': coverPath,
        'smbServerId': smbServerId,
        'smbPath': smbPath,
        'driveFileId': driveFileId,
        'totalPages': totalPages,
        'currentPage': currentPage,
        'audioDurationMs': audioDurationMs,
        'audioPositionMs': audioPositionMs,
        'readingSeconds': readingSeconds,
        'addedAt': addedAt.millisecondsSinceEpoch,
        'lastReadAt': lastReadAt?.millisecondsSinceEpoch,
        'isFinished': isFinished ? 1 : 0,
        'fileSize': fileSize,
        'isAdult': isAdult ? 1 : 0,
        'seriesName': seriesName,
      };

  factory Book.fromMap(Map<String, dynamic> map) {
    return Book(
      id: map['id'] as String,
      title: map['title'] as String,
      author: (map['author'] as String?) ?? 'Autor desconhecido',
      category: BookCategory.values.firstWhere(
        (e) => e.name == map['category'],
        orElse: () => BookCategory.book,
      ),
      format: BookFormat.values.firstWhere(
        (e) => e.name == map['format'],
        orElse: () => BookFormat.epub,
      ),
      localPath: (map['localPath'] as String?) ?? '',
      coverPath: map['coverPath'] as String?,
      smbServerId: map['smbServerId'] as String?,
      smbPath: map['smbPath'] as String?,
      driveFileId: map['driveFileId'] as String?,
      totalPages: (map['totalPages'] as int?) ?? 1,
      currentPage: (map['currentPage'] as int?) ?? 0,
      audioDurationMs: (map['audioDurationMs'] as int?) ?? 0,
      audioPositionMs: (map['audioPositionMs'] as int?) ?? 0,
      readingSeconds: (map['readingSeconds'] as int?) ?? 0,
      addedAt: DateTime.fromMillisecondsSinceEpoch((map['addedAt'] as int?) ?? 0),
      lastReadAt: map['lastReadAt'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['lastReadAt'] as int)
          : null,
      isFinished: ((map['isFinished'] as int?) ?? 0) == 1,
      fileSize: (map['fileSize'] as int?) ?? 0,
      isAdult: ((map['isAdult'] as int?) ?? 0) == 1,
      seriesName: map['seriesName'] as String?,
    );
  }
}

/// Highlight / notebook annotation attached to a book page.
class HighlightNote {
  final String id;
  final String bookId;
  final String bookTitle;
  final int pageIndex;
  final String excerpt;
  final String note;
  final int colorValue;
  final DateTime createdAt;

  const HighlightNote({
    required this.id,
    required this.bookId,
    required this.bookTitle,
    required this.pageIndex,
    required this.excerpt,
    this.note = '',
    this.colorValue = 0xFF8C6239,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'bookId': bookId,
        'bookTitle': bookTitle,
        'pageIndex': pageIndex,
        'excerpt': excerpt,
        'note': note,
        'colorValue': colorValue,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  factory HighlightNote.fromMap(Map<String, dynamic> map) {
    return HighlightNote(
      id: map['id'] as String,
      bookId: map['bookId'] as String,
      bookTitle: map['bookTitle'] as String,
      pageIndex: (map['pageIndex'] as int?) ?? 0,
      excerpt: map['excerpt'] as String,
      note: (map['note'] as String?) ?? '',
      colorValue: (map['colorValue'] as int?) ?? 0xFF8C6239,
      createdAt:
          DateTime.fromMillisecondsSinceEpoch((map['createdAt'] as int?) ?? 0),
    );
  }

  Map<String, dynamic> toSyncJson() => toMap();

  factory HighlightNote.fromSyncJson(Map<String, dynamic> json) =>
      HighlightNote.fromMap(json);
}

/// Saved SMB NAS server configuration (password is persisted in SecureStorage).
class SmbServerConfig {
  final String id;
  final String name;
  final String host;
  final String domain;
  final String username;
  final String? defaultShare;
  final String? watchedFolder;
  final DateTime? lastSyncAt;

  const SmbServerConfig({
    required this.id,
    required this.name,
    required this.host,
    this.domain = '',
    required this.username,
    this.defaultShare,
    this.watchedFolder,
    this.lastSyncAt,
  });

  SmbServerConfig copyWith({
    String? name,
    String? host,
    String? domain,
    String? username,
    String? defaultShare,
    String? watchedFolder,
    DateTime? lastSyncAt,
  }) {
    return SmbServerConfig(
      id: id,
      name: name ?? this.name,
      host: host ?? this.host,
      domain: domain ?? this.domain,
      username: username ?? this.username,
      defaultShare: defaultShare ?? this.defaultShare,
      watchedFolder: watchedFolder ?? this.watchedFolder,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'host': host,
        'domain': domain,
        'username': username,
        'defaultShare': defaultShare,
        'watchedFolder': watchedFolder,
        'lastSyncAt': lastSyncAt?.millisecondsSinceEpoch,
      };

  factory SmbServerConfig.fromMap(Map<String, dynamic> map) {
    return SmbServerConfig(
      id: map['id'] as String,
      name: map['name'] as String,
      host: map['host'] as String,
      domain: (map['domain'] as String?) ?? '',
      username: (map['username'] as String?) ?? '',
      defaultShare: map['defaultShare'] as String?,
      watchedFolder: map['watchedFolder'] as String?,
      lastSyncAt: map['lastSyncAt'] != null
          ? DateTime.fromMillisecondsSinceEpoch(map['lastSyncAt'] as int)
          : null,
    );
  }

  String toJsonString() => jsonEncode(toMap());
}
