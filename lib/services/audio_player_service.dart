import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/book.dart';
import 'database_service.dart';
import 'google_drive_service.dart';

/// Shared audiobook playback service with automatic progress & reading-time persistence.
class AudioPlayerService extends ChangeNotifier {
  static final AudioPlayerService instance = AudioPlayerService._();
  AudioPlayerService._() {
    _player.positionStream.listen((pos) {
      position = pos;
      notifyListeners();
    });
    _player.durationStream.listen((dur) {
      if (dur != null) {
        duration = dur;
        notifyListeners();
      }
    });
    _player.playerStateStream.listen((state) {
      isPlaying = state.playing;
      notifyListeners();
      if (state.processingState == ProcessingState.completed) {
        _markFinished();
      }
    });
  }

  final AudioPlayer _player = AudioPlayer();
  Book? currentBook;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool isPlaying = false;
  double speed = 1.0;
  Timer? _persistTimer;
  Timer? _sleepTimer;
  DateTime? sleepEndsAt;

  Future<void> openBook(Book book, {bool autoPlay = true}) async {
    if (currentBook?.id != book.id) {
      await _persistProgress();
      currentBook = book;
      await _player.setFilePath(book.localPath);
      if (book.audioPositionMs > 0) {
        await _player.seek(Duration(milliseconds: book.audioPositionMs));
      }
      await _player.setSpeed(speed);
      final total = _player.duration;
      if (total != null && total.inMilliseconds > 0) {
        duration = total;
        final updated = book.copyWith(audioDurationMs: total.inMilliseconds);
        currentBook = updated;
        await DatabaseService.instance.upsertBook(updated);
      }
    }
    if (autoPlay) {
      await play();
    }
    notifyListeners();
  }

  Future<void> play() async {
    _startPersistTimer();
    await _player.play();
  }

  Future<void> pause() async {
    await _player.pause();
    await _persistProgress();
    _persistTimer?.cancel();
  }

  Future<void> togglePlayPause() async {
    if (isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seekTo(Duration target) async {
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(0, duration.inMilliseconds),
    );
    await _player.seek(clamped);
    await _persistProgress();
  }

  Future<void> skipBy(Duration delta) async {
    await seekTo(position + delta);
  }

  Future<void> setSpeed(double newSpeed) async {
    speed = newSpeed.clamp(0.75, 2.5);
    await _player.setSpeed(speed);
    notifyListeners();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration == null) {
      sleepEndsAt = null;
      notifyListeners();
      return;
    }
    sleepEndsAt = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () async {
      sleepEndsAt = null;
      await pause();
      notifyListeners();
    });
    notifyListeners();
  }

  void _startPersistTimer() {
    _persistTimer?.cancel();
    _persistTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (isPlaying) {
        await DatabaseService.instance.addReadingSeconds(15);
        await _persistProgress();
      }
    });
  }

  Future<void> _persistProgress() async {
    final book = currentBook;
    if (book == null) return;
    final durMs =
        duration.inMilliseconds > 0 ? duration.inMilliseconds : book.audioDurationMs;
    final extraSec = isPlaying ? 10 : 0;
    final updated = book.copyWith(
      audioDurationMs: durMs,
      audioPositionMs: position.inMilliseconds,
      readingSeconds: book.readingSeconds + extraSec,
      lastReadAt: DateTime.now(),
    );
    currentBook = updated;
    await DatabaseService.instance.upsertBook(updated);
  }

  Future<void> _markFinished() async {
    final book = currentBook;
    if (book == null) return;
    final updated = book.copyWith(
      isFinished: true,
      audioPositionMs: duration.inMilliseconds,
      lastReadAt: DateTime.now(),
    );
    currentBook = updated;
    await DatabaseService.instance.upsertBook(updated);
    GoogleDriveService.instance.syncProgressOnly();
    notifyListeners();
  }
}
