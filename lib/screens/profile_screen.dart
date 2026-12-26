import 'dart:convert';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../services/google_drive_service.dart';
import '../services/preferences_service.dart';
import 'smb_servers_screen.dart';

/// Profile & Settings tab ("Você"): heatmap, achievements, reading goals, NAS SMB sync, and backup.
class ProfileScreen extends StatefulWidget {
  final List<Book> books;
  final List<HighlightNote> highlights;
  final Map<String, int> readingLogs;
  final VoidCallback onDataChanged;

  const ProfileScreen({
    super.key,
    required this.books,
    required this.highlights,
    required this.readingLogs,
    required this.onDataChanged,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _syncing = false;

  int get _activeDays =>
      widget.readingLogs.values.where((sec) => sec > 0).length;

  int get _unlockedAchievements {
    var count = 0;
    if (widget.books.isNotEmpty) count++;
    if (widget.books.length >= 5) count++;
    if (widget.books.any((b) => b.isFinished)) count++;
    if (widget.books.where((b) => b.isFinished).length >= 3) count++;
    if (widget.highlights.isNotEmpty) count++;
    if (_activeDays >= 1) count++;
    if (_activeDays >= 7) count++;
    if (widget.books.any((b) => b.category == BookCategory.comic)) count++;
    if (widget.books.any((b) => b.smbServerId != null)) count++;
    return count;
  }

  Future<void> _editDailyGoal() async {
    final prefs = PreferencesService.instance;
    var temp = prefs.dailyGoalMinutes.toDouble();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: const Text('Meta diária de leitura'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${temp.round()} minutos por dia',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              Slider(
                value: temp,
                min: 5,
                max: 180,
                divisions: 35,
                onChanged: (v) => setModal(() => temp = v),
              ),
            ],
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
      ),
    );
    if (saved == true) {
      await prefs.setDailyGoalMinutes(temp.round());
    }
  }

  Future<void> _syncNow() async {
    final drive = GoogleDriveService.instance;
    if (!drive.isSignedIn) {
      final account = await drive.signIn();
      if (account == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              drive.lastError != null
                  ? 'Falha ao conectar Google Drive: ${drive.lastError}'
                  : 'Login no Google Drive cancelado.',
            ),
          ),
        );
        return;
      }
    }

    setState(() => _syncing = true);
    final res = await drive.syncAll();
    if (!mounted) return;
    setState(() => _syncing = false);
    widget.onDataChanged();

    if (res.hasError) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro na sincronização: ${res.error}')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Drive sincronizado: ${res.indexedBooks} novo(s) na estante, '
            '${res.updatedProgressCount} progresso(s) atualizado(s).',
          ),
        ),
      );
    }
  }

  Future<void> _toggleGoogleDrive() async {
    final drive = GoogleDriveService.instance;
    if (drive.isSignedIn) {
      await drive.signOut();
      if (mounted) setState(() {});
    } else {
      final user = await drive.signIn();
      if (mounted) {
        setState(() {});
        if (user != null) {
          await _syncNow();
        } else if (drive.lastError != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao conectar: ${drive.lastError}')),
          );
        }
      }
    }
  }

  Future<void> _exportLocalBackup() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final backupPath = p.join(
      docsDir.path,
      'folio_backup_${DateTime.now().millisecondsSinceEpoch}.json',
    );
    final payload = jsonEncode({
      'exportedAt': DateTime.now().toIso8601String(),
      'books': widget.books.map((b) => b.toMap()).toList(),
      'highlights': widget.highlights.map((h) => h.toMap()).toList(),
      'readingLogs': widget.readingLogs,
    });
    await File(backupPath).writeAsString(payload);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup salvo em:\n$backupPath')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = PreferencesService.instance;
    return AnimatedBuilder(
      animation: prefs,
      builder: (context, _) {
        return SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Text(
                  'Você',
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _SectionCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        _MiniHeatmap(readingLogs: widget.readingLogs),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Seu ano',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$_activeDays ${_activeDays == 1 ? "dia" : "dias"}',
                                style: const TextStyle(color: Colors.white60),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _SectionCard(
                children: [
                  _RowTile(
                    color: const Color(0xFFD9534F),
                    icon: Icons.workspace_premium_outlined,
                    title: 'Conquistas',
                    trailingText: '$_unlockedAchievements de 9',
                    onTap: () => showDialog(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Conquistas'),
                        content: Text(
                          'Você desbloqueou $_unlockedAchievements de 9 conquistas de leitura, grifos e sincronização NAS.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Fechar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF3E7BFA),
                    icon: Icons.book_outlined,
                    title: 'Cadernos',
                    trailingText: '${widget.highlights.length}',
                    onTap: () => showDialog(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Cadernos & Grifos'),
                        content: Text(
                          'Total de ${widget.highlights.length} grifos e anotações salvos. Use a aba Buscar para filtrar rapidamente.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Fechar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 8),
                child: Text('Leitura',
                    style: TextStyle(color: Colors.white54, fontSize: 13)),
              ),
              _SectionCard(
                children: [
                  _RowTile(
                    color: const Color(0xFFE67E22),
                    icon: Icons.timer_outlined,
                    title: 'Meta diária',
                    trailingText: '${prefs.dailyGoalMinutes} min',
                    onTap: _editDailyGoal,
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFFE84393),
                    icon: Icons.notifications_none,
                    title: 'Lembrete',
                    trailingText:
                        prefs.reminderEnabled ? 'Ativo' : 'Desligado',
                    onTap: () =>
                        prefs.setReminderEnabled(!prefs.reminderEnabled),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 8),
                child: Text('App',
                    style: TextStyle(color: Colors.white54, fontSize: 13)),
              ),
              _SectionCard(
                children: [
                  _RowTile(
                    color: const Color(0xFF8E44AD),
                    icon: Icons.palette_outlined,
                    title: 'Tema',
                    trailingText: prefs.isDarkTheme ? 'Escuro' : 'Claro',
                    onTap: () => prefs.setDarkTheme(!prefs.isDarkTheme),
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF2E86DE),
                    icon: Icons.auto_stories_outlined,
                    title: 'Virada de página',
                    trailingText: prefs.pageTurnStyle == PageTurnStyle.curl
                        ? 'Folha 3D'
                        : 'Deslizar',
                    onTap: () => prefs.setPageTurnStyle(
                      prefs.pageTurnStyle == PageTurnStyle.curl
                          ? PageTurnStyle.slide
                          : PageTurnStyle.curl,
                    ),
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF4285F4),
                    icon: Icons.add_to_drive,
                    title: 'Google Drive',
                    trailingText: GoogleDriveService.instance.isSignedIn
                        ? (GoogleDriveService.instance.currentUser?.email ??
                            'Conectado')
                        : 'Conectar',
                    onTap: _syncing ? null : _toggleGoogleDrive,
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF1E90FF),
                    icon: Icons.cloud_sync_outlined,
                    title: 'Sincronizar',
                    trailingText: _syncing
                        ? 'Sincronizando...'
                        : (GoogleDriveService.instance.isSignedIn
                            ? (prefs.lastSyncAt != null ? 'Ativo' : 'Pronto')
                            : 'Desconectado'),
                    onTap: _syncing ? null : _syncNow,
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF27AE60),
                    icon: Icons.backup_outlined,
                    title: 'Backup',
                    trailingText: 'Exportar JSON',
                    onTap: _exportLocalBackup,
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF16A085),
                    icon: Icons.language,
                    title: 'Servidores',
                    trailingText: 'SMB / NAS',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SmbServersScreen(
                          onLibraryChanged: widget.onDataChanged,
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 56, color: Colors.white10),
                  _RowTile(
                    color: const Color(0xFF6AB04C),
                    icon: Icons.folder_copy_outlined,
                    title: 'Pasta vigiada',
                    trailingText: prefs.watchedSyncEnabled
                        ? 'Ligada (${prefs.watchedLocalFolders.length} locais)'
                        : 'Desligada',
                    onTap: () =>
                        prefs.setWatchedSyncEnabled(!prefs.watchedSyncEnabled),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionCard extends StatelessWidget {
  final List<Widget> children;
  const _SectionCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _RowTile extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String title;
  final String trailingText;
  final VoidCallback? onTap;

  const _RowTile({
    required this.color,
    required this.icon,
    required this.title,
    required this.trailingText,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: Colors.white, size: 18),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w500)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailingText.isNotEmpty)
            Text(trailingText, style: const TextStyle(color: Colors.white54)),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right, color: Colors.white38, size: 20),
        ],
      ),
    );
  }
}

class _MiniHeatmap extends StatelessWidget {
  final Map<String, int> readingLogs;
  const _MiniHeatmap({required this.readingLogs});

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    const cols = 12;
    const rows = 5;
    final totalDays = cols * rows;
    final start = today.subtract(Duration(days: totalDays - 1));

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(rows, (r) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(cols, (c) {
            final idx = c * rows + r;
            final day = start.add(Duration(days: idx));
            final key = DatabaseService.dateKeyFor(day);
            final secs = readingLogs[key] ?? 0;
            final color = secs == 0
                ? Colors.white12
                : (secs >= 1800
                    ? const Color(0xFF4CD964)
                    : const Color(0xFF2D7D46));
            return Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.all(1.5),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1.5),
              ),
            );
          }),
        );
      }),
    );
  }
}
