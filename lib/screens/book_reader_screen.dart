import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/book.dart';
import '../services/comic_service.dart';
import '../services/database_service.dart';
import '../services/google_drive_service.dart';
import '../services/epub_service.dart';
import 'book_completion_screen.dart';
import '../services/pdf_native_service.dart';
import '../services/preferences_service.dart';
import '../widgets/page_curl_view.dart';

/// Unified immersive reader for EPUB, PDF, and CBZ/CBR with page-curl physics and reading telemetry.
class BookReaderScreen extends StatefulWidget {
  final Book book;
  const BookReaderScreen({super.key, required this.book});

  @override
  State<BookReaderScreen> createState() => _BookReaderScreenState();
}

class _BookReaderScreenState extends State<BookReaderScreen> {
  late Book _book;
  bool _loading = true;
  String? _error;
  bool _showHud = false;

  // EPUB state
  List<EpubChapter> _chapters = [];
  List<EpubPage> _epubPages = [];
  Size? _lastViewport;
  double? _lastFontSize;

  // PDF state
  int _pdfPageCount = 1;
  final Map<int, Uint8List> _pdfMemoryPages = {};

  // CBZ state
  List<String> _comicEntries = [];
  final Map<int, Uint8List> _comicMemoryPages = {};

  int _currentPage = 0;
  Timer? _readingTimer;

  @override
  void initState() {
    super.initState();
    _book = widget.book;
    _currentPage = _book.currentPage;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _initReader();
    _startReadingTracker();
  }

  final Set<int> _loadingComicPages = <int>{};

  @override
  void dispose() {
    _readingTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    ComicService.instance.closeCache();
    GoogleDriveService.instance.syncProgressOnly();
    super.dispose();
  }

  bool _completionShown = false;

  void _startReadingTracker() {
    _readingTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      await DatabaseService.instance.addReadingSeconds(15);
      _book = _book.copyWith(readingSeconds: _book.readingSeconds + 15);
      await DatabaseService.instance.upsertBook(_book);
    });
  }

  Future<void> _showCompletionScreen() async {
    if (_completionShown || !mounted) return;
    _completionShown = true;
    await GoogleDriveService.instance.syncProgressOnly();
    if (!mounted) return;
    final exitToLibrary = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BookCompletionScreen(book: _book),
      ),
    );
    if (exitToLibrary == true && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _initReader() async {
    try {
      if (_book.format == BookFormat.epub) {
        final meta = await EpubService.instance.parseEpub(_book.localPath);
        _chapters = meta.chapters;
      } else if (_book.format == BookFormat.pdf) {
        _pdfPageCount =
            await PdfNativeService.instance.getPageCount(_book.localPath);
        _book = _book.copyWith(totalPages: _pdfPageCount);
        await DatabaseService.instance.upsertBook(_book);
        await _preloadPdf(_currentPage);
      } else if (_book.format == BookFormat.cbz ||
          _book.format == BookFormat.cbr) {
        _comicEntries =
            await ComicService.instance.listComicPages(_book.localPath);
        if (_comicEntries.isEmpty) {
          _error = _book.format == BookFormat.cbr
              ? 'Arquivo .cbr em formato RAR proprietário não pôde ser extraído localmente. Converta para .cbz ou use um arquivo ZIP/CBZ.'
              : 'Nenhuma imagem encontrada neste arquivo.';
        } else {
          _book = _book.copyWith(totalPages: _comicEntries.length);
          await DatabaseService.instance.upsertBook(_book);
          await _preloadComic(_currentPage);
        }
      }
    } catch (e) {
      _error = 'Erro ao abrir arquivo: $e';
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  int get _totalPages {
    if (_book.format == BookFormat.epub) return _epubPages.length;
    if (_book.format == BookFormat.pdf) return _pdfPageCount;
    if (_book.format == BookFormat.cbz || _book.format == BookFormat.cbr) {
      return _comicEntries.length;
    }
    return 1;
  }

  Future<void> _onPageChanged(int newPage) async {
    final total = _totalPages.clamp(1, 999999);
    final clamped = newPage.clamp(0, total - 1);
    setState(() => _currentPage = clamped);

    if (_book.format == BookFormat.pdf) {
      _preloadPdf(clamped);
    } else if (_book.format == BookFormat.cbz) {
      _preloadComic(clamped);
    }

    final updated = _book.copyWith(
      currentPage: clamped,
      totalPages: total,
      lastReadAt: DateTime.now(),
      isFinished: _book.isFinished || clamped >= total - 1,
    );
    _book = updated;
    await DatabaseService.instance.upsertBook(updated);

    if (clamped >= total - 1 && !_completionShown) {
      await _showCompletionScreen();
    }
  }

  Future<void> _preloadPdf(int page) async {
    for (final idx in [page, page + 1, page - 1]) {
      if (idx < 0 || idx >= _pdfPageCount) continue;
      if (_pdfMemoryPages.containsKey(idx)) continue;
      final bytes = await PdfNativeService.instance
          .renderPage(_book.localPath, idx, width: 1300);
      if (bytes != null && mounted) {
        setState(() => _pdfMemoryPages[idx] = bytes);
      }
    }
  }

  Future<void> _preloadComic(int page) async {
    for (final idx in [page, page + 1, page + 2, page - 1]) {
      if (idx < 0 || idx >= _comicEntries.length) continue;
      if (_comicMemoryPages.containsKey(idx) ||
          _loadingComicPages.contains(idx)) {
        continue;
      }
      _loadingComicPages.add(idx);
      final bytes = await ComicService.instance
          .readComicPage(_book.localPath, _comicEntries[idx]);
      _loadingComicPages.remove(idx);
      if (bytes != null && mounted) {
        setState(() => _comicMemoryPages[idx] = bytes);
      }
    }
  }

  void _ensureEpubPaginated(Size viewport) {
    final prefs = PreferencesService.instance;
    if (_book.format != BookFormat.epub) return;
    if (_lastViewport == viewport &&
        _lastFontSize == prefs.readerFontSize &&
        _epubPages.isNotEmpty) {
      return;
    }
    _lastViewport = viewport;
    _lastFontSize = prefs.readerFontSize;
    _epubPages = EpubService.instance.paginateChapters(
      chapters: _chapters,
      viewportSize: viewport,
      textStyle: TextStyle(
        fontSize: prefs.readerFontSize,
        height: 1.58,
        fontFamily: 'serif',
      ),
    );
    _currentPage = _currentPage.clamp(0, (_epubPages.length - 1).clamp(0, 99999));
  }

  Color _paperBg(ReaderPaperTheme theme) {
    switch (theme) {
      case ReaderPaperTheme.dark:
        return const Color(0xFF0E0E10);
      case ReaderPaperTheme.sepia:
        return const Color(0xFFF3E9D2);
      case ReaderPaperTheme.light:
        return const Color(0xFFFAFAFA);
    }
  }

  Color _paperFg(ReaderPaperTheme theme) {
    switch (theme) {
      case ReaderPaperTheme.dark:
        return const Color(0xFFE7E4DC);
      case ReaderPaperTheme.sepia:
        return const Color(0xFF3A2E1E);
      case ReaderPaperTheme.light:
        return const Color(0xFF171717);
    }
  }

  Future<void> _showHighlightDialog() async {
    final defaultExcerpt = _book.format == BookFormat.epub &&
            _currentPage < _epubPages.length
        ? _epubPages[_currentPage].text.split('\n').first
        : '${_book.title} — Página ${_currentPage + 1}';

    final excerptCtrl = TextEditingController(text: defaultExcerpt);
    final noteCtrl = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Novo grifo / anotação'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: excerptCtrl,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Trecho destacado',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Nota pessoal (opcional)',
                  border: OutlineInputBorder(),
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
            child: const Text('Salvar grifo'),
          ),
        ],
      ),
    );

    if (saved == true && excerptCtrl.text.trim().isNotEmpty) {
      await DatabaseService.instance.addHighlight(
        HighlightNote(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          bookId: _book.id,
          bookTitle: _book.title,
          pageIndex: _currentPage,
          excerpt: excerptCtrl.text.trim(),
          note: noteCtrl.text.trim(),
          createdAt: DateTime.now(),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Grifo salvo em Cadernos e Buscar.')),
        );
      }
    }
  }

  void _showReaderSettingsSheet() {
    final prefs = PreferencesService.instance;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => AnimatedBuilder(
        animation: prefs,
        builder: (_, _) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Aparência & Animação',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              const Text('Animação de virada de página'),
              const SizedBox(height: 8),
              SegmentedButton<PageTurnStyle>(
                segments: const [
                  ButtonSegment(
                    value: PageTurnStyle.curl,
                    icon: Icon(Icons.auto_stories_outlined),
                    label: Text('Folha 3D (Curl)'),
                  ),
                  ButtonSegment(
                    value: PageTurnStyle.slide,
                    icon: Icon(Icons.swipe_outlined),
                    label: Text('Deslizar'),
                  ),
                ],
                selected: {prefs.pageTurnStyle},
                onSelectionChanged: (s) => prefs.setPageTurnStyle(s.first),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Folha dupla na horizontal'),
                value: prefs.doublePageLandscape,
                onChanged: prefs.setDoublePageLandscape,
              ),
              if (_book.format == BookFormat.epub) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text('Tamanho da fonte'),
                    const Spacer(),
                    IconButton(
                      onPressed: () =>
                          prefs.setReaderFontSize(prefs.readerFontSize - 1.5),
                      icon: const Icon(Icons.text_decrease),
                    ),
                    Text('${prefs.readerFontSize.round()} pt'),
                    IconButton(
                      onPressed: () =>
                          prefs.setReaderFontSize(prefs.readerFontSize + 1.5),
                      icon: const Icon(Icons.text_increase),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Papel'),
                const SizedBox(height: 8),
                SegmentedButton<ReaderPaperTheme>(
                  segments: const [
                    ButtonSegment(
                      value: ReaderPaperTheme.dark,
                      label: Text('Escuro'),
                    ),
                    ButtonSegment(
                      value: ReaderPaperTheme.sepia,
                      label: Text('Sépia'),
                    ),
                    ButtonSegment(
                      value: ReaderPaperTheme.light,
                      label: Text('Claro'),
                    ),
                  ],
                  selected: {prefs.readerPaperTheme},
                  onSelectionChanged: (s) => prefs.setReaderPaperTheme(s.first),
                ),
              ],
            ],
          ),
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
        final isImageMedia = _book.format != BookFormat.epub;
        final bg = isImageMedia
            ? Colors.black
            : _paperBg(prefs.readerPaperTheme);
        final fg = isImageMedia
            ? Colors.white
            : _paperFg(prefs.readerPaperTheme);

        return Scaffold(
          backgroundColor: bg,
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline,
                                size: 48, color: Colors.amber),
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Voltar'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final isLandscape =
                            constraints.maxWidth > constraints.maxHeight &&
                                constraints.maxWidth >= 600;
                        final useDoublePage =
                            isLandscape && prefs.doublePageLandscape;
                        final pageViewport = useDoublePage
                            ? Size(
                                constraints.maxWidth / 2,
                                constraints.maxHeight,
                              )
                            : constraints.biggest;
                        _ensureEpubPaginated(pageViewport);
                        final total = _totalPages.clamp(1, 999999);
                        final spreadCount =
                            useDoublePage ? ((total + 1) ~/ 2) : total;
                        final currentSpread = useDoublePage
                            ? (_currentPage ~/ 2).clamp(0, spreadCount - 1)
                            : _currentPage.clamp(0, total - 1);

                        return Stack(
                          children: [
                            PageCurlView(
                              pageCount: spreadCount,
                              currentPage: currentSpread,
                              style: prefs.pageTurnStyle,
                              paperBackColor: Colors.white.withValues(alpha: 0.45),
                              onPageChanged: (spreadIdx) {
                                final targetPage = useDoublePage
                                    ? (spreadIdx * 2).clamp(0, total - 1)
                                    : spreadIdx;
                                _onPageChanged(targetPage);
                              },
                              onCenterTap: () =>
                                  setState(() => _showHud = !_showHud),
                              pageBuilder: (ctx, idx) {
                                if (!useDoublePage) {
                                  return _buildPageContent(idx, bg, fg, prefs);
                                }
                                final leftIdx = idx * 2;
                                final rightIdx = leftIdx + 1;
                                return Row(
                                  children: [
                                    Expanded(
                                      child: _buildPageContent(
                                          leftIdx, bg, fg, prefs),
                                    ),
                                    Container(width: 1, color: Colors.white12),
                                    Expanded(
                                      child: rightIdx < total
                                          ? _buildPageContent(
                                              rightIdx, bg, fg, prefs)
                                          : Container(color: bg),
                                    ),
                                  ],
                                );
                              },
                            ),
                            if (_showHud) _buildTopHud(),
                            if (_showHud) _buildBottomHud(total),
                          ],
                        );
                      },
                    ),
        );
      },
    );
  }

  Widget _buildPageContent(
    int pageIndex,
    Color bg,
    Color fg,
    PreferencesService prefs,
  ) {
    if (_book.format == BookFormat.epub) {
      final page = _epubPages[pageIndex.clamp(0, _epubPages.length - 1)];
      return Container(
        color: bg,
        padding: const EdgeInsets.fromLTRB(22, 42, 22, 34),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    page.chapterTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: fg.withValues(alpha: 0.45),
                    ),
                  ),
                ),
                Text(
                  '${pageIndex + 1} / ${_epubPages.length}',
                  style: TextStyle(
                    fontSize: 12,
                    color: fg.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Expanded(
              child: Text(
                page.text,
                style: TextStyle(
                  color: fg,
                  fontSize: prefs.readerFontSize,
                  height: 1.58,
                  fontFamily: 'serif',
                ),
              ),
            ),
          ],
        ),
      );
    }

    final bytes = _book.format == BookFormat.pdf
        ? _pdfMemoryPages[pageIndex]
        : _comicMemoryPages[pageIndex];

    if (bytes == null) {
      if (_book.format == BookFormat.pdf) {
        _preloadPdf(pageIndex);
      } else {
        _preloadComic(pageIndex);
      }
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(),
      );
    }

    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: InteractiveViewer(
        minScale: 1.0,
        maxScale: 3.5,
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      ),
    );
  }

  Widget _buildTopHud() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 6,
          left: 8,
          right: 8,
          bottom: 10,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.85),
              Colors.black.withValues(alpha: 0.0),
            ],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
            Expanded(
              child: Text(
                _book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Grifar / Anotar',
              icon: const Icon(Icons.border_color_outlined, color: Colors.white),
              onPressed: _showHighlightDialog,
            ),
            IconButton(
              tooltip: 'Aparência e animação',
              icon: const Icon(Icons.tune, color: Colors.white),
              onPressed: _showReaderSettingsSheet,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomHud(int total) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MediaQuery.of(context).padding.bottom + 14,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF141418).withValues(alpha: 0.94),
          border: const Border(top: BorderSide(color: Colors.white12)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  'Pág. ${_currentPage + 1} de $total',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const Spacer(),
                Text(
                  '${(((_currentPage + 1) / total) * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            Slider(
              value: _currentPage.toDouble().clamp(0, (total - 1).toDouble()),
              min: 0,
              max: (total - 1).clamp(1, 999999).toDouble(),
              onChanged: total > 1
                  ? (v) => _onPageChanged(v.round())
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
