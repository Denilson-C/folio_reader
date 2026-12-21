import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../services/preferences_service.dart';
import '../services/smb_service.dart';
import 'smb_browser_screen.dart';

/// Manage saved SMB NAS servers, test connections, and trigger sync.
class SmbServersScreen extends StatefulWidget {
  final VoidCallback? onLibraryChanged;
  const SmbServersScreen({super.key, this.onLibraryChanged});

  @override
  State<SmbServersScreen> createState() => _SmbServersScreenState();
}

class _SmbServersScreenState extends State<SmbServersScreen> {
  List<SmbServerConfig> _servers = [];
  bool _loading = true;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await DatabaseService.instance.getSmbServers();
    if (mounted) {
      setState(() {
        _servers = list;
        _loading = false;
      });
    }
  }

  Future<void> _addOrEditServer({SmbServerConfig? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? 'Meu NAS');
    final hostCtrl = TextEditingController(text: existing?.host ?? '');
    final domainCtrl = TextEditingController(text: existing?.domain ?? '');
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final existingPass = existing != null
        ? await PreferencesService.instance.getSmbPassword(existing.id)
        : '';
    final passCtrl = TextEditingController(text: existingPass);

    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Adicionar Servidor SMB' : 'Editar NAS'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nome (ex: Casa NAS)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: hostCtrl,
                decoration: const InputDecoration(
                  labelText: 'Host ou IP (ex: 192.168.1.50)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: userCtrl,
                decoration: const InputDecoration(
                  labelText: 'Usuário (ou guest)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Senha',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: domainCtrl,
                decoration: const InputDecoration(
                  labelText: 'Domínio / Workgroup (opcional)',
                ),
              ),
            ],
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

    if (saved == true && hostCtrl.text.trim().isNotEmpty) {
      final id = existing?.id ?? '${DateTime.now().microsecondsSinceEpoch}';
      final cfg = SmbServerConfig(
        id: id,
        name: nameCtrl.text.trim().isEmpty ? hostCtrl.text.trim() : nameCtrl.text.trim(),
        host: hostCtrl.text.trim(),
        domain: domainCtrl.text.trim(),
        username: userCtrl.text.trim(),
        defaultShare: existing?.defaultShare,
        watchedFolder: existing?.watchedFolder,
        lastSyncAt: existing?.lastSyncAt,
      );
      await PreferencesService.instance.saveSmbPassword(id, passCtrl.text);
      await DatabaseService.instance.upsertSmbServer(cfg);
      await _load();
    }
  }

  Future<void> _testServer(SmbServerConfig server) async {
    try {
      await SmbService.instance.testConnection(server);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Conectado com sucesso a ${server.host}!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Falha na conexão: ${SmbService.formatError(e)}')),
        );
      }
    }
  }

  Future<void> _syncServer(SmbServerConfig server) async {
    setState(() => _syncing = true);
    try {
      final result = await SmbService.instance.syncWithServer(server);
      widget.onLibraryChanged?.call();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.message)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erro ao sincronizar: ${SmbService.formatError(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Servidores (NAS / SMB)'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addOrEditServer(),
        icon: const Icon(Icons.add),
        label: const Text('Novo servidor'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _servers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.dns_outlined,
                            size: 56, color: Colors.white38),
                        const SizedBox(height: 12),
                        const Text(
                          'Nenhum servidor NAS configurado',
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Adicione o IP do seu NAS na rede local para baixar livros e sincronizar seu progresso via SMB.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white60),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: () => _addOrEditServer(),
                          icon: const Icon(Icons.add),
                          label: const Text('Adicionar NAS SMB'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _servers.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final s = _servers[i];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.storage_rounded,
                                    color: Color(0xFF4FB3BF)),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s.name,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        'smb://${s.host} • ${s.username.isEmpty ? "convidado" : s.username}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.white60,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: () => _addOrEditServer(existing: s),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await DatabaseService.instance
                                        .deleteSmbServer(s.id);
                                    await PreferencesService.instance
                                        .deleteSmbPassword(s.id);
                                    await _load();
                                  },
                                ),
                              ],
                            ),
                            if (s.watchedFolder != null &&
                                s.watchedFolder!.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                'Pastas vigiadas (${s.watchedFolder!.split("|").where((e) => e.trim().isNotEmpty).length}): ${s.watchedFolder!.replaceAll("|", ", ")}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.lightGreenAccent,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => _testServer(s),
                                  icon: const Icon(Icons.wifi_tethering,
                                      size: 16),
                                  label: const Text('Testar'),
                                ),
                                FilledButton.icon(
                                  onPressed: () async {
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => SmbBrowserScreen(
                                          server: s,
                                          onImported: widget.onLibraryChanged,
                                        ),
                                      ),
                                    );
                                    _load();
                                  },
                                  icon: const Icon(Icons.folder_open, size: 16),
                                  label: const Text('Explorar arquivos'),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed:
                                      _syncing ? null : () => _syncServer(s),
                                  icon: const Icon(Icons.sync, size: 16),
                                  label: const Text('Sincronizar'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
