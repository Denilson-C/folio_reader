import 'dart:io';
import 'package:material_ui/material_ui.dart';

import '../models/book.dart';

/// Displays a book/comic/audiobook cover with subtle spine sheen, optional grayscale, and finished tick.
class BookCoverWidget extends StatelessWidget {
  final Book book;
  final double borderRadius;
  final bool showGloss;
  final bool grayscale;
  final bool showFinishedTick;

  const BookCoverWidget({
    super.key,
    required this.book,
    this.borderRadius = 6,
    this.showGloss = true,
    this.grayscale = false,
    this.showFinishedTick = false,
  });

  static const _grayscaleFilter = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0,      0,      0,      1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final hasFile =
        book.coverPath != null && File(book.coverPath!).existsSync();

    Widget cover = ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasFile)
            Image.file(
              File(book.coverPath!),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _FallbackCover(book: book),
            )
          else
            _FallbackCover(book: book),
          if (showGloss)
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.22),
                      Colors.white.withValues(alpha: 0.14),
                      Colors.transparent,
                      Colors.white.withValues(alpha: 0.05),
                    ],
                    stops: const [0.0, 0.04, 0.12, 1.0],
                  ),
                ),
              ),
            ),
          if (book.isCloudOnly && !showFinishedTick)
            Positioned(
              right: 6,
              top: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white30, width: 1),
                ),
                child: const Icon(
                  Icons.cloud_download_outlined,
                  color: Colors.white,
                  size: 14,
                ),
              ),
            ),
          if (showFinishedTick)
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white70, width: 1.4),
                ),
                child: const Icon(
                  Icons.check,
                  color: Colors.white,
                  size: 15,
                ),
              ),
            ),
        ],
      ),
    );

    if (grayscale) {
      cover = ColorFiltered(
        colorFilter: _grayscaleFilter,
        child: Opacity(opacity: 0.78, child: cover),
      );
    }
    return cover;
  }
}

class _FallbackCover extends StatelessWidget {
  final Book book;
  const _FallbackCover({required this.book});

  @override
  Widget build(BuildContext context) {
    final palette = _paletteFor(book.id);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black38,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              book.format.name.toUpperCase(),
              style: const TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: Colors.white70,
              ),
            ),
          ),
          const Spacer(),
          Text(
            book.title,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            book.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }

  static List<Color> _paletteFor(String seed) {
    final hash = seed.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    const sets = [
      [Color(0xFF1F3B4D), Color(0xFF0E1D27)],
      [Color(0xFF4A2535), Color(0xFF1D0D14)],
      [Color(0xFF284232), Color(0xFF101D15)],
      [Color(0xFF3E3156), Color(0xFF191326)],
      [Color(0xFF563B20), Color(0xFF22160A)],
    ];
    return sets[hash.abs() % sets.length];
  }
}
