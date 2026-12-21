import 'dart:io';
import 'package:material_ui/material_ui.dart';

import '../models/book.dart';

/// Displays a book/comic/audiobook cover with subtle spine sheen or an editorial fallback cover.
class BookCoverWidget extends StatelessWidget {
  final Book book;
  final double borderRadius;
  final bool showGloss;

  const BookCoverWidget({
    super.key,
    required this.book,
    this.borderRadius = 6,
    this.showGloss = true,
  });

  @override
  Widget build(BuildContext context) {
    final hasFile =
        book.coverPath != null && File(book.coverPath!).existsSync();

    return ClipRRect(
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
        ],
      ),
    );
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
