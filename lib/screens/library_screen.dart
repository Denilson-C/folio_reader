import 'dart:io';
import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../services/google_drive_service.dart';
import '../services/import_service.dart';
import '../services/preferences_service.dart';
import '../services/smb_service.dart';
import '../widgets/book_cover_widget.dart';

enum LibraryFilter { all, reading, unread, finished }

enum LibrarySort { recent, title }

class _LibraryEntry {
  final Book primary;
  final List<Book> seriesBooks;
  final String? seriesName;

  bool get isSeriesStack => seriesBooks.length > 1;
  bool get isAllFinished => seriesBooks.every((b) => b.isFinished);

  const _LibraryEntry({
    required this.primary,
    required this.seriesBooks,
    this.seriesName,
  });
}

/// Library tab ("Biblioteca"): Livros | Audiolivros | HQs, series stacking, hidden +18 comics, and watched folders.
class LibraryScreen extends StatefulWidget {
  final List<Book> books;
  final ValueChanged<Book> onOpenBook;
  final VoidCallback onImportLocal;
  final VoidCallback onOpenSmb;
  final VoidCallback onLibraryChanged;

  const LibraryScreen({
    super.key,
    required this.books,
    required this.onOpenBook,
    required this.onImportLocal,
    required this.onOpenSmb,
    required this.onLibraryChanged,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  BookCategory _category = BookCategory.book;
  LibraryFilter _filter = LibraryFilter.all;
  LibrarySort _sort = LibrarySort.recent;
  bool _isGrid = true;
  bool _showAdultComics = false;
  bool _selectionMode = false;
  bool _syncingDrive = false;
  final Set<String> _selectedIds = <String>{};

  Future<void> _syncDriveFromLibrary() async {
    if (_syncingDrive) return;
    final drive = GoogleDriveService.instance;
    if (!drive.isSignedIn) {
      final account = await drive.signIn();
      if (account == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Conecte sua conta do Google Drive para sincronizar.'),
          ),
        );
        return;
      }
    }
    setState(() => _syncingDrive = true);
    final res = await drive.syncAll();
    if (!mounted) return;
    setState(() => _syncingDrive = false);
    widget.onLibraryChanged();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.hasError
              ? 'Erro na sincronização: ${res.error}'
              : 'Biblioteca atualizada (${res.indexedBooks} novo(s), '
                  '${res.updatedProgressCount} progresso(s)).',
        ),
      ),
    );
  }

  void _toggleEntrySelection(_LibraryEntry entry) {
    setState(() {
      _selectionMode = true;
      final ids = entry.seriesBooks.map((b) => b.id).toList();
      final allSelected = ids.every(_selectedIds.contains);
      if (allSelected) {
        _selectedIds.removeAll(ids);
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectedIds.addAll(ids);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _downloadSingleBook(Book book) async {
    if (book.driveFileId == null) return;
    final res = await GoogleDriveService.instance.downloadBook(book);
    if (!mounted) return;
    widget.onLibraryChanged();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res != null
              ? '"${book.title}" baixado para leitura offline.'
              : 'Falha ao baixar "${book.title}".',
        ),
      ),
    );
  }

  Future<void> _bulkDownloadSelected() async {
    final targets = widget.books
        .where((b) => _selectedIds.contains(b.id) && b.isCloudOnly && b.driveFileId != null)
        .toList();
    if (targets.isEmpty) return;
    var okCount = 0;
    for (final b in targets) {
      final res = await GoogleDriveService.instance.downloadBook(b);
      if (res != null) okCount++;
    }
    if (!mounted) return;
    widget.onLibraryChanged();
    _exitSelectionMode();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$okCount de ${targets.length} item(ns) baixado(s).')),
    );
  }

  Future<void> _bulkToggleFinished(bool finished) async {
    final targets = widget.books.where((b) => _selectedIds.contains(b.id)).toList();
    for (final b in targets) {
      await DatabaseService.instance.upsertBook(
        b.copyWith(isFinished: finished, lastReadAt: DateTime.now()),
      );
    }
    GoogleDriveService.instance.syncProgressOnly();
    if (!mounted) return;
    widget.onLibraryChanged();
    _exitSelectionMode();
  }

  Future<void> _bulkDeleteSelected() async {
    final targets = widget.books.where((b) => _selectedIds.contains(b.id)).toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir selecionados'),
        content: Text(
          'Deseja remover ${targets.length} item(ns) da biblioteca local?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await DatabaseService.instance.deleteBooks(targets.map((b) => b.id).toList());
    for (final b in targets) {
      if (b.localPath.isNotEmpty) {
        try {
          final f = File(b.localPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    if (!mounted) return;
    widget.onLibraryChanged();
    _exitSelectionMode();
  }

  List<Book> get _filteredBooks {
    var list = widget.books.where((b) => b.category == _category).toList();
    if (_category == BookCategory.comic) {
      list = list.where((b) => b.isAdult == _showAdultComics).toList();
    } else {
      list = list.where((b) => !b.isAdult).toList();
    }

    switch (_filter) {
      case LibraryFilter.all:
        break;
      case LibraryFilter.reading:
        list = list.where((b) => !b.isFinished && b.currentPage > 0).toList();
      case LibraryFilter.unread:
        list = list
            .where((b) =>
                !b.isFinished && b.currentPage == 0 && b.lastReadAt == null)
            .toList();
      case LibraryFilter.finished:
        list = list.where((b) => b.isFinished).toList();
    }
    if (_sort == LibrarySort.title) {
      list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    } else {
      list.sort((a, b) =>
          (b.lastReadAt ?? b.addedAt).compareTo(a.lastReadAt ?? a.addedAt));
    }
    return list;
  }

  List<_LibraryEntry> _buildEntries(List<Book> books, bool stackSeries) {
    if (!stackSeries) {
      return books
          .map((b) => _LibraryEntry(primary: b, seriesBooks: [b]))
          .toList();
    }

    final grouped = <String, List<Book>>{};
    final orderKeys = <String>[];
    for (final b in books) {
      final sName =
          (b.seriesName?.trim().isNotEmpty == true)
              ? b.seriesName!.trim()
              : ImportService.inferSeriesName(b.title);
      final key = sName != null ? 'series::${sName.toLowerCase()}' : 'id::${b.id}';
      if (!grouped.containsKey(key)) {
        grouped[key] = [];
        orderKeys.add(key);
      }
      grouped[key]!.add(b);
    }

    return orderKeys.map((key) {
      final list = grouped[key]!;
      list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      final primary = list.reduce((a, b) =>
          (a.lastReadAt ?? a.addedAt).isAfter(b.lastReadAt ?? b.addedAt)
              ? a
              : b);
      final sName = key.startsWith('series::')
          ? (primary.seriesName?.trim().isNotEmpty == true
              ? primary.seriesName!.trim()
              : ImportService.inferSeriesName(primary.title))
          : null;
      return _LibraryEntry(
        primary: primary,
        seriesBooks: list,
        seriesName: sName,
      );
    }).toList();
  }

  String _categoryNoun(int count) {
    switch (_category) {
      case BookCategory.book:
        return count == 1 ? 'livro' : 'livros';
      case BookCategory.audiobook:
        return count == 1 ? 'audiolivro' : 'audiolivros';
      case BookCategory.comic:
        if (_showAdultComics) {
          return count == 1 ? 'HQ adulto' : 'HQs adultos';
        }
        return count == 1 ? 'HQ' : 'HQs';
    }
  }

  void _showAddSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: const Text('Dispositivo: selecionar arquivos'),
              subtitle: const Text('EPUB, PDF, CBZ, CBR, MP3 ou M4B'),
              onTap: () {
                Navigator.pop(ctx);
                widget.onImportLocal();
              },
            ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('Dispositivo: pastas vigiadas'),
              subtitle: const Text(
                'Selecionar múltiplas pastas para varredura automática',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _showLocalWatchedFoldersSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.dns_outlined),
              title: const Text('NAS (SMB): servidores e pastas vigiadas'),
              subtitle: const Text(
                'Explorar rede, baixar ou marcar múltiplas pastas no NAS',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _showNasAddSubmenu();
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _showLocalWatchedFoldersSheet() {
    final prefs = PreferencesService.instance;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => AnimatedBuilder(
        animation: prefs,
        builder: (_, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pastas vigiadas do dispositivo',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ativar varredura automática'),
                  value: prefs.watchedSyncEnabled,
                  onChanged: prefs.setWatchedSyncEnabled,
                ),
                const Divider(height: 16),
                if (prefs.watchedLocalFolders.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nenhuma pasta selecionada. Adicione uma ou mais pastas abaixo.',
                      style: TextStyle(color: Colors.white60),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: prefs.watchedLocalFolders.length,
                      itemBuilder: (_, i) {
                        final folder = prefs.watchedLocalFolders[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.folder,
                              color: Colors.amberAccent),
                          title: Text(
                            folder,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () =>
                                prefs.removeWatchedLocalFolder(folder),
                          ),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await ImportService.instance
                              .pickWatchedDirectory();
                          if (picked != null) {
                            await prefs.addWatchedLocalFolder(picked);
                            await prefs.setWatchedSyncEnabled(true);
                          }
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Adicionar pasta'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          try {
                            final added = await ImportService.instance
                                .scanWatchedLocalFolders(
                              ignoreToggle: true,
                              promptPermission: true,
                            );
                            widget.onLibraryChanged();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Varredura concluída: ${added.length} novo(s) livro(s).',
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(e.toString()),
                                  duration: const Duration(seconds: 5),
                                ),
                              );
                            }
                          }
                        },
                        icon: const Icon(Icons.sync),
                        label: const Text('Varrer agora'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showNasAddSubmenu() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.folder_shared_outlined),
              title: const Text('Explorar servidores & marcar pastas vigiadas'),
              subtitle: const Text(
                'Navegue no NAS e toque em "Vigiar pasta" em quantas pastas quiser',
              ),
              onTap: () {
                Navigator.pop(ctx);
                widget.onOpenSmb();
              },
            ),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('Sincronizar pastas vigiadas do NAS agora'),
              subtitle: const Text(
                'Baixa novos arquivos das pastas marcadas e sincroniza progresso',
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final servers = await DatabaseService.instance.getSmbServers();
                if (servers.isEmpty) {
                  widget.onOpenSmb();
                  return;
                }
                var count = 0;
                for (final s in servers) {
                  try {
                    final res = await SmbService.instance.syncWithServer(s);
                    count += res.downloadedBooks;
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${s.name}: ${SmbService.formatError(e)}',
                          ),
                        ),
                      );
                    }
                  }
                }
                widget.onLibraryChanged();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'NAS sincronizado ($count novo(s) arquivo(s)).',
                      ),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _showSeriesBottomSheet(_LibraryEntry stack) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141418),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Text(
                stack.seriesName ?? stack.primary.title,
                style: const TextStyle(
                  fontFamily: 'serif',
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${stack.seriesBooks.length} volumes',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 230,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: stack.seriesBooks.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final vol = stack.seriesBooks[i];
                    return GestureDetector(
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onOpenBook(vol);
                      },
                      onLongPress: () {
                        Navigator.pop(ctx);
                        _showBookActions(vol);
                      },
                      child: SizedBox(
                        width: 124,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: BookCoverWidget(
                                book: vol,
                                grayscale: vol.isFinished,
                                showFinishedTick: vol.isFinished,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              vol.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              vol.statusLabel,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white54,
                              ),
                            ),
                            if (vol.isCloudOnly)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 26,
                                  child: OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6),
                                      textStyle: const TextStyle(fontSize: 11),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      _downloadSingleBook(vol);
                                    },
                                    icon: const Icon(Icons.download, size: 13),
                                    label: const Text('Baixar'),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editSeriesName(Book book) async {
    final ctrl = TextEditingController(
      text: book.seriesName ?? ImportService.inferSeriesName(book.title) ?? '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nome da série / coleção'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'Ex: One Piece, Duna...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await DatabaseService.instance.upsertBook(
        book.copyWith(seriesName: ctrl.text.trim()),
      );
      widget.onLibraryChanged();
    }
  }

  Future<void> _showBookActions(Book book) async {
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle:
                  Text('${book.author} • ${book.format.name.toUpperCase()}'),
            ),
            ListTile(
              leading: Icon(book.isFinished
                  ? Icons.restart_alt
                  : Icons.check_circle_outline),
              title: Text(
                book.isFinished ? 'Marcar como não lido' : 'Marcar como lido',
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await DatabaseService.instance.upsertBook(
                  book.copyWith(isFinished: !book.isFinished),
                );
                widget.onLibraryChanged();
              },
            ),
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('Definir / editar série'),
              onTap: () {
                Navigator.pop(ctx);
                _editSeriesName(book);
              },
            ),
            if (book.category == BookCategory.comic)
              ListTile(
                leading: Icon(
                  book.isAdult ? Icons.visibility : Icons.visibility_off_outlined,
                ),
                title: Text(
                  book.isAdult
                      ? 'Mover para HQs padrão'
                      : 'Mover para HQs Adulto (+18 oculto)',
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await DatabaseService.instance.upsertBook(
                    book.copyWith(isAdult: !book.isAdult),
                  );
                  widget.onLibraryChanged();
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Remover da biblioteca',
                  style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.pop(ctx);
                await DatabaseService.instance.deleteBook(book.id);
                try {
                  final f = File(book.localPath);
                  if (await f.exists()) await f.delete();
                } catch (_) {}
                widget.onLibraryChanged();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = PreferencesService.instance;
    return AnimatedBuilder(
      animation: prefs,
      builder: (context, _) {
        final filtered = _filteredBooks;
        final entries = _buildEntries(filtered, prefs.stackSeries);
        final activeEntries =
            entries.where((e) => !e.isAllFinished).toList();
        final finishedEntries =
            entries.where((e) => e.isAllFinished).toList();
        final width = MediaQuery.of(context).size.width;
        final crossAxisCount = width >= 900 ? 5 : (width >= 600 ? 4 : 3);

        return SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
                child: Row(
                  children: [
                    const Text(
                      'Biblioteca',
                      style: TextStyle(
                        fontFamily: 'serif',
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_category == BookCategory.comic && _showAdultComics) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: Colors.redAccent.withValues(alpha: 0.5)),
                        ),
                        child: const Text(
                          '+18',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.redAccent,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    IconButton(
                      tooltip: 'Atualizar / Sincronizar Drive',
                      onPressed: _syncingDrive ? null : _syncDriveFromLibrary,
                      icon: _syncingDrive
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync, size: 22),
                    ),
                    const SizedBox(width: 6),
                    Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _showAddSheet,
                        child: const SizedBox(
                          width: 38,
                          height: 38,
                          child: Icon(Icons.add, color: Colors.black, size: 22),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                child: _CategoryTabs(
                  selected: _category,
                  onChanged: (c) => setState(() => _category = c),
                  onComicLongPress: () => setState(() {
                    _category = BookCategory.comic;
                    _showAdultComics = !_showAdultComics;
                  }),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
                child: Row(
                  children: [
                    PopupMenuButton<String>(
                      onSelected: (val) {
                        if (val == 'toggle_adult') {
                          setState(() => _showAdultComics = !_showAdultComics);
                        } else {
                          setState(() {
                            _filter = LibraryFilter.values
                                .firstWhere((f) => f.name == val);
                          });
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'all', child: Text('Todos')),
                        const PopupMenuItem(
                            value: 'reading', child: Text('Lendo')),
                        const PopupMenuItem(
                            value: 'unread', child: Text('Novos')),
                        const PopupMenuItem(
                            value: 'finished', child: Text('Lidos')),
                        if (_category == BookCategory.comic) ...[
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'toggle_adult',
                            child: Text(_showAdultComics
                                ? 'Voltar para HQs padrão'
                                : 'Subcategoria oculta (+18)'),
                          ),
                        ],
                      ],
                      child: Row(
                        children: [
                          Text(
                            switch (_filter) {
                              LibraryFilter.all => 'Todos',
                              LibraryFilter.reading => 'Lendo',
                              LibraryFilter.unread => 'Novos',
                              LibraryFilter.finished => 'Lidos',
                            },
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_down, size: 18),
                        ],
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: _selectionMode
                          ? 'Cancelar seleção'
                          : 'Seleção múltipla',
                      onPressed: () {
                        if (_selectionMode) {
                          _exitSelectionMode();
                        } else {
                          setState(() => _selectionMode = true);
                        }
                      },
                      icon: Icon(
                        _selectionMode
                            ? Icons.close
                            : Icons.checklist_rounded,
                        size: 20,
                        color: _selectionMode ? Colors.amberAccent : null,
                      ),
                    ),
                    IconButton(
                      tooltip: prefs.stackSeries
                          ? 'Desempilhar séries'
                          : 'Empilhar séries',
                      onPressed: () =>
                          prefs.setStackSeries(!prefs.stackSeries),
                      icon: Icon(
                        Icons.layers_outlined,
                        size: 20,
                        color:
                            prefs.stackSeries ? Colors.white : Colors.white38,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Ordenar',
                      onPressed: () => setState(() {
                        _sort = _sort == LibrarySort.recent
                            ? LibrarySort.title
                            : LibrarySort.recent;
                      }),
                      icon: Icon(
                        _sort == LibrarySort.recent
                            ? Icons.swap_vert
                            : Icons.sort_by_alpha,
                        size: 20,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Alternar visualização',
                      onPressed: () => setState(() => _isGrid = !_isGrid),
                      icon: Icon(
                        _isGrid
                            ? Icons.grid_view_rounded
                            : Icons.view_list_rounded,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
              if (_selectionMode)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C22),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '${_selectedIds.length} selecionado(s)',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Selecionar tudo',
                        icon: const Icon(Icons.select_all, size: 20),
                        onPressed: () {
                          setState(() {
                            if (_selectedIds.length == filtered.length) {
                              _selectedIds.clear();
                            } else {
                              _selectedIds
                                  .addAll(filtered.map((b) => b.id));
                            }
                          });
                        },
                      ),
                      IconButton(
                        tooltip: 'Baixar selecionados',
                        icon: const Icon(Icons.download_outlined, size: 20),
                        onPressed: _selectedIds.isEmpty
                            ? null
                            : _bulkDownloadSelected,
                      ),
                      IconButton(
                        tooltip: 'Marcar como lido',
                        icon: const Icon(Icons.done_all, size: 20),
                        onPressed: _selectedIds.isEmpty
                            ? null
                            : () => _bulkToggleFinished(true),
                      ),
                      IconButton(
                        tooltip: 'Excluir selecionados',
                        icon: const Icon(Icons.delete_outline,
                            size: 20, color: Colors.redAccent),
                        onPressed: _selectedIds.isEmpty
                            ? null
                            : _bulkDeleteSelected,
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text(
                          'Nenhum item em ${_categoryNoun(2)}',
                          style: const TextStyle(color: Colors.white54),
                        ),
                      )
                    : _isGrid
                        ? CustomScrollView(
                            slivers: [
                              if (activeEntries.isNotEmpty)
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  sliver: SliverGrid(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: crossAxisCount,
                                      mainAxisSpacing: 16,
                                      crossAxisSpacing: 12,
                                      childAspectRatio: 0.62,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (ctx, i) =>
                                          _buildGridItem(activeEntries[i]),
                                      childCount: activeEntries.length,
                                    ),
                                  ),
                                ),
                              if (finishedEntries.isNotEmpty) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 18, 16, 8),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.check_circle_outline,
                                          size: 16,
                                          color: Colors.white54,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Lidos (${finishedEntries.length})',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white54,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        const Expanded(
                                          child: Divider(
                                            color: Colors.white12,
                                            height: 1,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  sliver: SliverGrid(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: crossAxisCount,
                                      mainAxisSpacing: 16,
                                      crossAxisSpacing: 12,
                                      childAspectRatio: 0.62,
                                    ),
                                    delegate: SliverChildBuilderDelegate(
                                      (ctx, i) =>
                                          _buildGridItem(finishedEntries[i]),
                                      childCount: finishedEntries.length,
                                    ),
                                  ),
                                ),
                              ],
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 20),
                                  child: Center(
                                    child: Text(
                                      '${filtered.length} ${_categoryNoun(filtered.length)}',
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 8),
                            children: [
                              ...activeEntries.map(_buildListItem),
                              if (finishedEntries.isNotEmpty) ...[
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(4, 18, 4, 8),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.check_circle_outline,
                                        size: 16,
                                        color: Colors.white54,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Lidos (${finishedEntries.length})',
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white54,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Divider(
                                          color: Colors.white12,
                                          height: 1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ...finishedEntries.map(_buildListItem),
                              ],
                            ],
                          ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGridItem(_LibraryEntry entry) {
    final b = entry.primary;
    final finished = entry.isAllFinished;
    final isSelected = _selectionMode &&
        entry.seriesBooks.every((book) => _selectedIds.contains(book.id));
    final hasCloudOnly = entry.seriesBooks.any((book) => book.isCloudOnly);

    return GestureDetector(
      onTap: () {
        if (_selectionMode) {
          _toggleEntrySelection(entry);
          return;
        }
        if (entry.isSeriesStack) {
          _showSeriesBottomSheet(entry);
        } else {
          widget.onOpenBook(b);
        }
      },
      onLongPress: () => _toggleEntrySelection(entry),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                entry.isSeriesStack
                    ? _SeriesStackCover(entry: entry, grayscale: finished)
                    : BookCoverWidget(
                        book: b,
                        grayscale: finished,
                        showFinishedTick: finished,
                      ),
                if (isSelected)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.blueAccent.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.blueAccent, width: 2.5),
                    ),
                    alignment: Alignment.topLeft,
                    padding: const EdgeInsets.all(6),
                    child: const Icon(
                      Icons.check_circle,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (finished) ...[
                const Icon(
                  Icons.check,
                  size: 13,
                  color: Colors.white70,
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  entry.isSeriesStack
                      ? '${entry.seriesName ?? b.title} (${entry.seriesBooks.length})'
                      : b.statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: finished ? Colors.white60 : Colors.white54,
                  ),
                ),
              ),
              if (!entry.isSeriesStack && hasCloudOnly && !_selectionMode)
                InkWell(
                  onTap: () => _downloadSingleBook(b),
                  borderRadius: BorderRadius.circular(12),
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(
                      Icons.download_for_offline_outlined,
                      size: 16,
                      color: Colors.lightBlueAccent,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildListItem(_LibraryEntry entry) {
    final b = entry.primary;
    final finished = entry.isAllFinished;
    final isSelected = _selectionMode &&
        entry.seriesBooks.every((book) => _selectedIds.contains(book.id));

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        selected: isSelected,
        selectedTileColor: Colors.blueAccent.withValues(alpha: 0.14),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        leading: SizedBox(
          width: 48,
          height: 68,
          child: BookCoverWidget(
            book: b,
            borderRadius: 4,
            grayscale: finished,
            showFinishedTick: finished,
          ),
        ),
        title: Text(
          entry.isSeriesStack
              ? '${entry.seriesName ?? b.title} (${entry.seriesBooks.length} vols)'
              : b.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: finished ? Colors.white60 : Colors.white),
        ),
        subtitle: Text('${b.author} • ${b.statusLabel}'),
        trailing: _selectionMode
            ? Icon(
                isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                color: isSelected ? Colors.blueAccent : Colors.white38,
              )
            : (b.isCloudOnly && !entry.isSeriesStack
                ? IconButton(
                    tooltip: 'Baixar do Drive',
                    icon: const Icon(Icons.download_for_offline_outlined,
                        color: Colors.lightBlueAccent),
                    onPressed: () => _downloadSingleBook(b),
                  )
                : (finished
                    ? const Icon(Icons.check_circle,
                        color: Colors.white70, size: 20)
                    : (entry.isSeriesStack
                        ? const Icon(Icons.layers_outlined, size: 18)
                        : Text(
                            '${b.progressPercent}%',
                            style: const TextStyle(color: Colors.white54),
                          )))),
        onTap: () {
          if (_selectionMode) {
            _toggleEntrySelection(entry);
            return;
          }
          if (entry.isSeriesStack) {
            _showSeriesBottomSheet(entry);
          } else {
            widget.onOpenBook(b);
          }
        },
        onLongPress: () => _toggleEntrySelection(entry),
      ),
    );
  }
}

class _SeriesStackCover extends StatelessWidget {
  final _LibraryEntry entry;
  final bool grayscale;
  const _SeriesStackCover({required this.entry, this.grayscale = false});

  @override
  Widget build(BuildContext context) {
    final top = entry.primary;
    final second = entry.seriesBooks[1];
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          top: 6,
          left: 6,
          right: -4,
          bottom: -4,
          child: Opacity(
            opacity: 0.55,
            child: BookCoverWidget(
              book: second,
              showGloss: false,
              grayscale: grayscale,
            ),
          ),
        ),
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: BookCoverWidget(
              book: top,
              grayscale: grayscale,
              showFinishedTick: grayscale,
            ),
          ),
        ),
        Positioned(
          top: 6,
          right: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white24),
            ),
            child: Text(
              '${entry.seriesBooks.length}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryTabs extends StatelessWidget {
  final BookCategory selected;
  final ValueChanged<BookCategory> onChanged;
  final VoidCallback onComicLongPress;

  const _CategoryTabs({
    required this.selected,
    required this.onChanged,
    required this.onComicLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1E),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          _buildItem(BookCategory.book, 'Livros'),
          _buildItem(BookCategory.audiobook, 'Audiolivros'),
          _buildItem(BookCategory.comic, 'HQs', onLongPress: onComicLongPress),
        ],
      ),
    );
  }

  Widget _buildItem(
    BookCategory value,
    String label, {
    VoidCallback? onLongPress,
  }) {
    final active = selected == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => onChanged(value),
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF333338) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? Colors.white : Colors.white60,
            ),
          ),
        ),
      ),
    );
  }
}
