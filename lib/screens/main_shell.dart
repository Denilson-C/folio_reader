import 'dart:io';
import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/audio_player_service.dart';
import '../services/database_service.dart';
import '../services/google_drive_service.dart';
import '../services/import_service.dart';
import '../services/preferences_service.dart';
import '../services/smb_service.dart';
import '../widgets/book_cover_widget.dart';
import 'audiobook_player_screen.dart';
import 'book_reader_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import 'smb_servers_screen.dart';

/// Root 4-tab shell ("Início", "Biblioteca", "Buscar", "Você") + persistent mini audiobook bar.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tabIndex = 0;
  List<Book> _books = [];
  List<HighlightNote> _highlights = [];
  Map<String, int> _readingLogs = {};

  @override
  void initState() {
    super.initState();
    _reloadData();
    _scanWatchedOnLaunch();
    _syncDriveOnLaunch();
  }

  Future<void> _syncDriveOnLaunch() async {
    final drive = GoogleDriveService.instance;
    if (!drive.isSignedIn) return;
    final res = await drive.syncAll();
    if (!res.hasError &&
        (res.indexedBooks > 0 || res.updatedProgressCount > 0)) {
      await _reloadData();
    }
  }

  Future<void> _scanWatchedOnLaunch() async {
    final prefs = PreferencesService.instance;
    if (!prefs.watchedSyncEnabled) return;
    try {
      final localAdded = await ImportService.instance.scanWatchedLocalFolders();
      var totalAdded = localAdded.length;
      final servers = await DatabaseService.instance.getSmbServers();
      for (final s in servers) {
        if ((s.watchedFolder ?? '').trim().isNotEmpty) {
          try {
            final res = await SmbService.instance.syncWithServer(s);
            totalAdded += res.downloadedBooks;
          } catch (_) {}
        }
      }
      if (totalAdded > 0) {
        await _reloadData();
      }
    } catch (_) {}
  }

  Future<void> _reloadData() async {
    final db = DatabaseService.instance;
    final books = await db.getBooks();
    final highlights = await db.getHighlights();
    final logs = await db.getReadingLogsMap();
    if (mounted) {
      setState(() {
        _books = books;
        _highlights = highlights;
        _readingLogs = logs;
      });
    }
  }

  Future<void> _openBook(Book book) async {
    var target = book;
    final missingLocal =
        target.isCloudOnly || !File(target.localPath).existsSync();
    if (missingLocal) {
      if (target.driveFileId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Arquivo local não encontrado.')),
          );
        }
        return;
      }
      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Expanded(child: Text('Baixando do Google Drive...')),
            ],
          ),
        ),
      );
      final downloaded = await GoogleDriveService.instance.downloadBook(target);
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      if (downloaded == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Falha ao baixar arquivo do Drive.')),
          );
        }
        return;
      }
      target = downloaded;
      await _reloadData();
    }

    if (!mounted) return;
    if (target.category == BookCategory.audiobook) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AudiobookPlayerScreen(book: target)),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BookReaderScreen(book: target)),
      );
    }
    await _reloadData();
    GoogleDriveService.instance.syncProgressOnly();
  }

  Future<void> _importLocal() async {
    final imported = await ImportService.instance.pickAndImportFiles();
    if (imported.isNotEmpty) {
      await _reloadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${imported.length} item(ns) importado(s).'),
          ),
        );
      }
    }
  }

  Future<void> _openSmbServers() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SmbServersScreen(onLibraryChanged: _reloadData),
      ),
    );
    await _reloadData();
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioPlayerService.instance;
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                HomeScreen(
                  books: _books,
                  readingLogs: _readingLogs,
                  onOpenBook: _openBook,
                  onOpenImport: _importLocal,
                  onOpenSmb: _openSmbServers,
                ),
                LibraryScreen(
                  books: _books,
                  onOpenBook: _openBook,
                  onImportLocal: _importLocal,
                  onOpenSmb: _openSmbServers,
                  onLibraryChanged: _reloadData,
                ),
                SearchScreen(
                  books: _books,
                  highlights: _highlights,
                  onOpenBook: _openBook,
                  onRefresh: _reloadData,
                ),
                ProfileScreen(
                  books: _books,
                  highlights: _highlights,
                  readingLogs: _readingLogs,
                  onDataChanged: _reloadData,
                ),
              ],
            ),
          ),
          AnimatedBuilder(
            animation: audio,
            builder: (_, _) {
              final current = audio.currentBook;
              if (current == null) return const SizedBox.shrink();
              return InkWell(
                onTap: () => _openBook(current),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF17171B),
                    border: Border(top: BorderSide(color: Colors.white12)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 32,
                        height: 44,
                        child: BookCoverWidget(book: current, borderRadius: 4),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              current.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              current.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white54,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          audio.isPlaying ? Icons.pause : Icons.play_arrow,
                        ),
                        onPressed: audio.togglePlayPause,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        backgroundColor: const Color(0xFF0B0B0D),
        indicatorColor: Colors.white12,
        height: 64,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Início',
          ),
          NavigationDestination(
            icon: Icon(Icons.library_books_outlined),
            selectedIcon: Icon(Icons.library_books_rounded),
            label: 'Biblioteca',
          ),
          NavigationDestination(
            icon: Icon(Icons.search),
            selectedIcon: Icon(Icons.search_rounded),
            label: 'Buscar',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Você',
          ),
        ],
      ),
    );
  }
}
