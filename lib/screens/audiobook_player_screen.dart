import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/audio_player_service.dart';
import '../services/google_drive_service.dart';
import '../widgets/book_cover_widget.dart';
import 'book_completion_screen.dart';

/// Full-screen audiobook player supporting MP3 and M4B with speed and sleep timer.
class AudiobookPlayerScreen extends StatefulWidget {
  final Book book;
  const AudiobookPlayerScreen({super.key, required this.book});

  @override
  State<AudiobookPlayerScreen> createState() => _AudiobookPlayerScreenState();
}

class _AudiobookPlayerScreenState extends State<AudiobookPlayerScreen> {
  final _audio = AudioPlayerService.instance;
  bool _completionShown = false;

  @override
  void initState() {
    super.initState();
    _audio.addListener(_checkCompletion);
    _audio.openBook(widget.book, autoPlay: true);
  }

  @override
  void dispose() {
    _audio.removeListener(_checkCompletion);
    GoogleDriveService.instance.syncProgressOnly();
    super.dispose();
  }

  Future<void> _checkCompletion() async {
    final book = _audio.currentBook;
    if (_completionShown || book == null || book.id != widget.book.id) return;
    if (book.isFinished && !widget.book.isFinished && mounted) {
      _completionShown = true;
      final exitToLibrary = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => BookCompletionScreen(book: book),
        ),
      );
      if (exitToLibrary == true && mounted) {
        Navigator.pop(context);
      }
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _audio,
      builder: (context, _) {
        final book = _audio.currentBook ?? widget.book;
        final durMs = _audio.duration.inMilliseconds.clamp(1, 1 << 31);
        final posMs = _audio.position.inMilliseconds.clamp(0, durMs);

        return Scaffold(
          backgroundColor: const Color(0xFF0A0A0C),
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Audiolivro'),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
              child: Column(
                children: [
                  const Spacer(),
                  SizedBox(
                    width: 240,
                    height: 320,
                    child: BookCoverWidget(book: book, borderRadius: 14),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    book.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    book.author,
                    style: const TextStyle(color: Colors.white60, fontSize: 15),
                  ),
                  const SizedBox(height: 28),
                  Slider(
                    value: posMs.toDouble(),
                    min: 0,
                    max: durMs.toDouble(),
                    onChanged: (v) =>
                        _audio.seekTo(Duration(milliseconds: v.round())),
                  ),
                  Row(
                    children: [
                      Text(
                        _fmt(_audio.position),
                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                      const Spacer(),
                      Text(
                        _fmt(_audio.duration),
                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        iconSize: 36,
                        color: Colors.white,
                        onPressed: () =>
                            _audio.skipBy(const Duration(seconds: -15)),
                        icon: const Icon(Icons.replay_10),
                      ),
                      const SizedBox(width: 24),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(20),
                        ),
                        onPressed: _audio.togglePlayPause,
                        child: Icon(
                          _audio.isPlaying ? Icons.pause : Icons.play_arrow,
                          size: 36,
                        ),
                      ),
                      const SizedBox(width: 24),
                      IconButton(
                        iconSize: 36,
                        color: Colors.white,
                        onPressed: () =>
                            _audio.skipBy(const Duration(seconds: 30)),
                        icon: const Icon(Icons.forward_30),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      PopupMenuButton<double>(
                        onSelected: _audio.setSpeed,
                        itemBuilder: (_) => [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
                            .map((s) => PopupMenuItem(
                                  value: s,
                                  child: Text('${s}x'),
                                ))
                            .toList(),
                        child: Chip(
                          avatar: const Icon(Icons.speed, size: 16),
                          label: Text('${_audio.speed}x'),
                        ),
                      ),
                      PopupMenuButton<int>(
                        onSelected: (min) => _audio.setSleepTimer(
                          min == 0 ? null : Duration(minutes: min),
                        ),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 0, child: Text('Desligado')),
                          PopupMenuItem(value: 15, child: Text('15 minutos')),
                          PopupMenuItem(value: 30, child: Text('30 minutos')),
                          PopupMenuItem(value: 45, child: Text('45 minutos')),
                          PopupMenuItem(value: 60, child: Text('60 minutos')),
                        ],
                        child: Chip(
                          avatar: const Icon(Icons.bedtime_outlined, size: 16),
                          label: Text(
                            _audio.sleepEndsAt == null
                                ? 'Timer'
                                : 'Timer ativo',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
