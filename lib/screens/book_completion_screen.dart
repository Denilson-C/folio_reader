import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../widgets/book_cover_widget.dart';

/// Displayed when the user finishes reading a book/comic or listening to an audiobook.
/// Returns `true` when the user chooses to exit back to the Library.
class BookCompletionScreen extends StatelessWidget {
  final Book book;

  const BookCompletionScreen({super.key, required this.book});

  String _formatReadingTime(int totalSeconds) {
    if (totalSeconds <= 0) return '< 1 min';
    final d = Duration(seconds: totalSeconds);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) return '${h}h ${m}min';
    if (m > 0) return '${m}min ${s}s';
    return '${s}s';
  }

  String _formatAudioDuration(int ms) {
    if (ms <= 0) return '-';
    final d = Duration(milliseconds: ms);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '${h}h ${m}min' : '${m}min';
  }

  @override
  Widget build(BuildContext context) {
    final isAudio = book.category == BookCategory.audiobook;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0B0E),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4FB3BF).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.emoji_events_rounded,
                      color: Color(0xFF4FB3BF),
                      size: 40,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Leitura concluída!',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: 140,
                    height: 205,
                    child: BookCoverWidget(
                      book: book,
                      borderRadius: 10,
                      showFinishedTick: true,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    book.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    book.author,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60, fontSize: 14),
                  ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 16),
                    decoration: BoxDecoration(
                      color: const Color(0xFF15151A),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _StatTile(
                            icon: Icons.timer_outlined,
                            label: 'Tempo',
                            value: _formatReadingTime(book.readingSeconds),
                          ),
                        ),
                        Container(width: 1, height: 38, color: Colors.white12),
                        Expanded(
                          child: _StatTile(
                            icon: isAudio
                                ? Icons.headphones_outlined
                                : Icons.menu_book_outlined,
                            label: isAudio ? 'Duração' : 'Páginas',
                            value: isAudio
                                ? _formatAudioDuration(book.audioDurationMs)
                                : '${book.totalPages}',
                          ),
                        ),
                        Container(width: 1, height: 38, color: Colors.white12),
                        const Expanded(
                          child: _StatTile(
                            icon: Icons.check_circle_outline,
                            label: 'Progresso',
                            value: '100%',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(context, true),
                      icon: const Icon(Icons.library_books_outlined),
                      label: const Text(
                        'Voltar para a Biblioteca',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text(
                      'Continuar no livro',
                      style: TextStyle(color: Colors.white60),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: const Color(0xFF4FB3BF)),
        const SizedBox(height: 6),
        Text(
          value,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: Colors.white54),
        ),
      ],
    );
  }
}
