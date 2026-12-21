import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:material_ui/material_ui.dart';

import '../models/book.dart';
import '../services/database_service.dart';
import '../services/preferences_service.dart';
import '../widgets/book_cover_widget.dart';

/// Home tab ("Início"): ambient coverflow carousel + daily reading goal ring.
class HomeScreen extends StatefulWidget {
  final List<Book> books;
  final Map<String, int> readingLogs;
  final ValueChanged<Book> onOpenBook;
  final VoidCallback onOpenImport;
  final VoidCallback onOpenSmb;

  const HomeScreen({
    super.key,
    required this.books,
    required this.readingLogs,
    required this.onOpenBook,
    required this.onOpenImport,
    required this.onOpenSmb,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final PageController _portraitCtrl;
  late final PageController _landscapeCtrl;
  double _portraitPage = 0.0;
  double _landscapePage = 0.0;

  @override
  void initState() {
    super.initState();
    _portraitCtrl = PageController(viewportFraction: 0.58)
      ..addListener(() {
        if (mounted) {
          setState(() {
            _portraitPage = _portraitCtrl.page ?? 0.0;
          });
        }
      });
    _landscapeCtrl = PageController(viewportFraction: 0.21)
      ..addListener(() {
        if (mounted) {
          setState(() {
            _landscapePage = _landscapeCtrl.page ?? 0.0;
          });
        }
      });
  }

  @override
  void dispose() {
    _portraitCtrl.dispose();
    _landscapeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = PreferencesService.instance;
    final featured = widget.books.where((b) => !b.isAdult).take(8).toList();
    final isLandscapeNow =
        MediaQuery.of(context).size.width > MediaQuery.of(context).size.height;
    final currentPageVal = isLandscapeNow ? _landscapePage : _portraitPage;
    final activeIdx = featured.isEmpty
        ? 0
        : currentPageVal.round().clamp(0, featured.length - 1);
    final activeBook = featured.isEmpty ? null : featured[activeIdx];

    final todayKey = DatabaseService.dateKeyFor(DateTime.now());
    final todayMin = ((widget.readingLogs[todayKey] ?? 0) / 60).floor();
    final goalMin = prefs.dailyGoalMinutes;

    return Stack(
      children: [
        if (activeBook?.coverPath != null &&
            File(activeBook!.coverPath!).existsSync())
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 360,
            child: Opacity(
              opacity: 0.28,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                child: Image.file(
                  File(activeBook.coverPath!),
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.25),
                  Theme.of(context).scaffoldBackgroundColor,
                  Theme.of(context).scaffoldBackgroundColor,
                ],
                stops: const [0.0, 0.42, 1.0],
              ),
            ),
          ),
        ),
        SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isLandscape = constraints.maxWidth > constraints.maxHeight;
              final ctrl = isLandscape ? _landscapeCtrl : _portraitCtrl;
              final pageVal = isLandscape ? _landscapePage : _portraitPage;
              final carouselHeight = isLandscape
                  ? (constraints.maxHeight * 0.56).clamp(260.0, 340.0)
                  : (constraints.maxHeight * 0.54).clamp(330.0, 480.0);
              final coverHeight = (carouselHeight * 0.94).clamp(245.0, 450.0);
              final coverWidth = (coverHeight * 0.70).clamp(180.0, 315.0);

              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(20, 10, 20, 8),
                            child: Text(
                              'Início',
                              style: TextStyle(
                                fontFamily: 'serif',
                                fontSize: 30,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!isLandscape) const Spacer(),
                          if (featured.isEmpty)
                            _EmptyHomeCard(
                              onOpenImport: widget.onOpenImport,
                              onOpenSmb: widget.onOpenSmb,
                            )
                          else ...[
                            SizedBox(
                              height: carouselHeight,
                              child: PageView.builder(
                                key: ValueKey('carousel_$isLandscape'),
                                controller: ctrl,
                                itemCount: featured.length,
                                itemBuilder: (context, index) {
                                  final book = featured[index];
                                  final delta = index - pageVal;
                                  final scale = (1 - delta.abs() * 0.16)
                                      .clamp(0.78, 1.0);
                                  final tilt =
                                      (delta * 0.35).clamp(-0.5, 0.5);

                                  return Center(
                                    child: Transform(
                                      alignment: Alignment.center,
                                      transform: Matrix4.identity()
                                        ..setEntry(3, 2, 0.0012)
                                        ..rotateY(tilt)
                                        ..scaleByDouble(scale, scale, 1.0, 1.0),
                                      child: GestureDetector(
                                        onTap: () => widget.onOpenBook(book),
                                        child: Container(
                                          width: coverWidth,
                                          height: coverHeight,
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.6),
                                                blurRadius: 22,
                                                offset: const Offset(0, 12),
                                              ),
                                            ],
                                          ),
                                          child: BookCoverWidget(book: book),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: List.generate(
                                featured.length,
                                (i) => Container(
                                  width: i == activeIdx ? 7 : 5,
                                  height: i == activeIdx ? 7 : 5,
                                  margin:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: i == activeIdx
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.25),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Center(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 24),
                                child: Column(
                                  children: [
                                    Text(
                                      activeBook!.title,
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: 'serif',
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${activeBook.progressPercent}%',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface
                                            .withValues(alpha: 0.55),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          const SizedBox(height: 20),
                          Center(
                            child: RichText(
                              text: TextSpan(
                                style: Theme.of(context).textTheme.bodyMedium,
                                children: [
                                  TextSpan(
                                    text: '$todayMin ',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(
                                    text: 'de $goalMin min hoje',
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurface
                                          .withValues(alpha: 0.6),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          _WeekTrackerRow(
                            readingLogs: widget.readingLogs,
                            goalMinutes: goalMin,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EmptyHomeCard extends StatelessWidget {
  final VoidCallback onOpenImport;
  final VoidCallback onOpenSmb;

  const _EmptyHomeCard({
    required this.onOpenImport,
    required this.onOpenSmb,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        children: [
          const Icon(Icons.auto_stories_rounded,
              size: 52, color: Colors.white54),
          const SizedBox(height: 12),
          const Text(
            'Sua estante está vazia',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'Importe EPUB, PDF, CBZ ou Audiolivros do aparelho ou conecte seu servidor NAS via SMB.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60, fontSize: 13),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: onOpenImport,
                icon: const Icon(Icons.add),
                label: const Text('Importar arquivo'),
              ),
              OutlinedButton.icon(
                onPressed: onOpenSmb,
                icon: const Icon(Icons.dns_outlined),
                label: const Text('Conectar NAS (SMB)'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WeekTrackerRow extends StatelessWidget {
  final Map<String, int> readingLogs;
  final int goalMinutes;

  const _WeekTrackerRow({
    required this.readingLogs,
    required this.goalMinutes,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    // Monday..Sunday around current week
    final monday = now.subtract(Duration(days: now.weekday - 1));
    const letters = ['S', 'T', 'Q', 'Q', 'S', 'S', 'D'];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: List.generate(7, (idx) {
          final day = monday.add(Duration(days: idx));
          final key = DatabaseService.dateKeyFor(day);
          final mins = (readingLogs[key] ?? 0) / 60.0;
          final ratio = (mins / goalMinutes.clamp(1, 999)).clamp(0.0, 1.0);
          final isToday =
              day.year == now.year && day.month == now.month && day.day == now.day;

          return Column(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: CustomPaint(
                  painter: _RingPainter(
                    progress: ratio,
                    isToday: isToday,
                    trackColor: Colors.white12,
                    activeColor: isToday ? Colors.white : Colors.white70,
                  ),
                  child: Center(
                    child: Text(
                      '${day.day}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                        color: isToday ? Colors.white : Colors.white60,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                letters[idx],
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isToday ? Colors.white : Colors.white38,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final bool isToday;
  final Color trackColor;
  final Color activeColor;

  _RingPainter({
    required this.progress,
    required this.isToday,
    required this.trackColor,
    required this.activeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 2;
    if (isToday || progress > 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..color = trackColor,
      );
    }
    if (progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round
          ..color = activeColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.isToday != isToday;
}
