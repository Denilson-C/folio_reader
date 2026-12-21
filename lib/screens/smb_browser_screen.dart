import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:smb_connect/smb_connect.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../services/smb_service.dart';

/// Browse SMB shares and folders, download files to local library, or pin a watched folder.
class SmbBrowserScreen extends StatefulWidget {
  final SmbServerConfig server;
  final VoidCallback? onImported;

  const SmbBrowserScreen({
    super.key,
    required this.server,
    this.onImported,
  });

  @override
  State<SmbBrowserScreen> createState() => _SmbBrowserScreenState();
}

class _SmbBrowserScreenState extends State<SmbBrowserScreen> {
  final List<SmbFile?> _breadcrumbs = [null];
  List<SmbFile> _entries = [];
  bool _loading = true;
  String? _error;
  String? _downloadingPath;
  double _downloadProgress = 0.0;
  late SmbServerConfig _server;

  @override
  void initState() {
    super.initState();
    _server = widget.server;
    _loadFolder();
  }

  List<String> get _watchedFolders => (_server.watchedFolder ?? '')
      .split('|')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  SmbFile? get _currentFolder => _breadcrumbs.last;

  Future<void> _loadFolder() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await SmbService.instance.listEntries(
        _server,
        folder: _currentFolder,
      );
      if (mounted) {
        setState(() {
          _entries = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Erro ao listar pasta: ${SmbService.formatError(e)}';
          _loading = false;
        });
      }
    }
  }

  Future<void> _openFolder(SmbFile folder) async {
    _breadcrumbs.add(folder);
    await _loadFolder();
  }

  Future<void> _goUp() async {
    if (_breadcrumbs.length <= 1) return;
    _breadcrumbs.removeLast();
    await _loadFolder();
  }

  Future<void> _downloadFile(SmbFile file) async {
    setState(() {
      _downloadingPath = file.path;
      _downloadProgress = 0.0;
    });
    try {
      final book = await SmbService.instance.downloadAndImportSmbFile(
        server: _server,
        remoteFile: file,
        onProgress: (rec, tot) {
          if (mounted && tot > 0) {
            setState(() => _downloadProgress = rec / tot);
          }
        },
      );
      widget.onImported?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Importado: ${book.title}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Falha ao baixar: ${SmbService.formatError(e)}')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingPath = null);
      }
    }
  }

  Future<void> _toggleWatchedFolder([SmbFile? folder]) async {
    final target = folder ?? _currentFolder;
    if (target == null) return;
    final list = _watchedFolders;
    final exists = list.contains(target.path);
    if (exists) {
      list.remove(target.path);
    } else {
      list.add(target.path);
    }
    final updated = _server.copyWith(
      watchedFolder: list.join('|'),
      defaultShare: _server.defaultShare ?? target.share,
    );
    await DatabaseService.instance.upsertSmbServer(updated);
    if (mounted) {
      setState(() => _server = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            exists
                ? 'Pasta removida das vigiadas: ${target.path}'
                : 'Pasta adicionada às vigiadas (${list.length}): ${target.path}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentFolder;
    final isCurrentWatched =
        current != null && _watchedFolders.contains(current.path);
    return PopScope(
      canPop: _breadcrumbs.length <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goUp();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(current == null ? _server.name : current.name),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () {
              if (_breadcrumbs.length > 1) {
                _goUp();
              } else {
                Navigator.pop(context);
              }
            },
          ),
          actions: [
            if (current != null)
              TextButton.icon(
                onPressed: () => _toggleWatchedFolder(current),
                icon: Icon(
                  isCurrentWatched
                      ? Icons.visibility
                      : Icons.visibility_outlined,
                  size: 18,
                  color: isCurrentWatched ? Colors.lightGreenAccent : null,
                ),
                label: Text(
                  isCurrentWatched ? 'Vigiada' : 'Vigiar pasta',
                  style: TextStyle(
                    color: isCurrentWatched ? Colors.lightGreenAccent : null,
                  ),
                ),
              ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _loadFolder,
                            child: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _loadFolder,
                    child: ListView.builder(
                      itemCount: _entries.length,
                      itemBuilder: (_, i) {
                        final item = _entries[i];
                        final isDir = item.isDirectory();
                        final format =
                            BookFormatX.fromExtension(p.extension(item.name));
                        final isDownloading = _downloadingPath == item.path;

                        return ListTile(
                          leading: Icon(
                            isDir
                                ? Icons.folder_rounded
                                : (format != null
                                    ? Icons.menu_book_rounded
                                    : Icons.insert_drive_file_outlined),
                            color: isDir
                                ? Colors.amberAccent
                                : (format != null
                                    ? Colors.lightBlueAccent
                                    : Colors.white38),
                          ),
                          title: Text(item.name),
                          subtitle: isDir
                              ? null
                              : Text(
                                  '${(item.size / (1024 * 1024)).toStringAsFixed(2)} MB'
                                  '${format != null ? " • ${format.name.toUpperCase()}" : ""}',
                                ),
                          trailing: isDownloading
                              ? SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    value: _downloadProgress > 0
                                        ? _downloadProgress
                                        : null,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : (isDir
                                  ? const Icon(Icons.chevron_right)
                                  : (format != null
                                      ? IconButton(
                                          icon: const Icon(
                                              Icons.download_for_offline_outlined),
                                          onPressed: () => _downloadFile(item),
                                        )
                                      : null)),
                          onTap: isDir
                              ? () => _openFolder(item)
                              : (format != null && !isDownloading
                                  ? () => _downloadFile(item)
                                  : null),
                        );
                      },
                    ),
                  ),
      ),
    );
  }
}
