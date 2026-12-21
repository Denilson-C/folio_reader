import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

import '../services/preferences_service.dart';

/// Interactive reader viewport with tactile 2.5D/3D page-curl and slide turn animations.
class PageCurlView extends StatefulWidget {
  final int pageCount;
  final int currentPage;
  final PageTurnStyle style;
  final ValueChanged<int> onPageChanged;
  final VoidCallback? onCenterTap;
  final Widget Function(BuildContext context, int pageIndex) pageBuilder;
  final Color paperBackColor;

  const PageCurlView({
    super.key,
    required this.pageCount,
    required this.currentPage,
    required this.style,
    required this.onPageChanged,
    required this.pageBuilder,
    this.onCenterTap,
    this.paperBackColor = const Color(0xFF1E1E22),
  });

  @override
  State<PageCurlView> createState() => _PageCurlViewState();
}

class _PageCurlViewState extends State<PageCurlView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// -1 = turning to previous page, 1 = turning to next page, 0 = idle
  int _turnDirection = 0;
  double _turnProgress = 0.0; // 0.0 (start) .. 1.0 (completed)
  double _dragYRatio = 0.65;
  bool _isDragging = false;
  double _dragAccumulatedX = 0.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addListener(() {
        setState(() {
          _turnProgress = _controller.value;
        });
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canGoNext => widget.currentPage < widget.pageCount - 1;
  bool get _canGoPrev => widget.currentPage > 0;

  Future<void> _animateTurn(int direction, {double fromProgress = 0.0}) async {
    if (direction == 1 && !_canGoNext) return;
    if (direction == -1 && !_canGoPrev) return;
    if (_controller.isAnimating) return;

    setState(() {
      _turnDirection = direction;
      _turnProgress = fromProgress;
    });

    await _controller.animateTo(
      1.0,
      duration: Duration(
        milliseconds: ((1.0 - fromProgress) * 340).round().clamp(110, 360),
      ),
      curve: Curves.easeOutCubic,
    );

    if (!mounted) return;
    final target = (widget.currentPage + direction).clamp(0, widget.pageCount - 1);
    setState(() {
      _turnDirection = 0;
      _turnProgress = 0.0;
    });
    _controller.reset();
    widget.onPageChanged(target);
  }

  Future<void> _cancelTurn() async {
    if (_controller.isAnimating) return;
    await _controller.animateBack(
      0.0,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    setState(() {
      _turnDirection = 0;
      _turnProgress = 0.0;
    });
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_controller.isAnimating) return;
    final size = context.size ?? const Size(400, 700);
    _isDragging = true;
    _dragAccumulatedX = 0.0;
    _dragYRatio = (details.localPosition.dy / size.height).clamp(0.15, 0.85);
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_isDragging) return;
    final size = context.size ?? const Size(400, 700);
    final width = size.width.clamp(200.0, 2000.0);
    _dragAccumulatedX += details.delta.dx;
    _dragYRatio = (details.localPosition.dy / size.height).clamp(0.15, 0.85);

    if (_dragAccumulatedX < -4 && _canGoNext) {
      _turnDirection = 1;
      final p = (-_dragAccumulatedX / (width * 0.72)).clamp(0.0, 1.0);
      setState(() {
        _turnProgress = p;
        _controller.value = p;
      });
    } else if (_dragAccumulatedX > 4 && _canGoPrev) {
      _turnDirection = -1;
      final p = (_dragAccumulatedX / (width * 0.72)).clamp(0.0, 1.0);
      setState(() {
        _turnProgress = p;
        _controller.value = p;
      });
    } else {
      setState(() {
        _turnDirection = 0;
        _turnProgress = 0.0;
        _controller.value = 0.0;
      });
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (!_isDragging) return;
    _isDragging = false;
    if (_turnDirection == 0) return;

    final vx = details.velocity.pixelsPerSecond.dx;
    final shouldCommit = (_turnDirection == 1 && (vx < -320 || _turnProgress > 0.28)) ||
        (_turnDirection == -1 && (vx > 320 || _turnProgress > 0.28));

    if (shouldCommit) {
      _animateTurn(_turnDirection, fromProgress: _turnProgress);
    } else {
      _cancelTurn();
    }
  }

  void _onTapUp(TapUpDetails details) {
    if (_turnDirection != 0 || _controller.isAnimating) return;
    final size = context.size ?? const Size(400, 700);
    final xRatio = details.localPosition.dx / size.width;
    final yRatio = details.localPosition.dy / size.height;
    _dragYRatio = yRatio.clamp(0.15, 0.85);

    // Top-left corner -> previous page
    if (xRatio < 0.28 && yRatio < 0.50) {
      _animateTurn(-1);
      return;
    }
    // Right edge, bottom-left (for left-hand forward), or bottom bar -> next page
    if (xRatio > 0.72 ||
        (xRatio <= 0.28 && yRatio >= 0.50) ||
        yRatio > 0.82) {
      _animateTurn(1);
      return;
    }
    // Center -> toggle menu/HUD
    widget.onCenterTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onTapUp: _onTapUp,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final currentWidget = KeyedSubtree(
            key: ValueKey('page_${widget.currentPage}'),
            child: widget.pageBuilder(context, widget.currentPage),
          );

          if (_turnDirection == 0 || _turnProgress <= 0.001) {
            return currentWidget;
          }

          final targetIndex = widget.currentPage + _turnDirection;
          final targetWidget = KeyedSubtree(
            key: ValueKey('page_$targetIndex'),
            child: widget.pageBuilder(context, targetIndex),
          );

          if (widget.style == PageTurnStyle.slide) {
            return _buildSlideTransition(size, currentWidget, targetWidget);
          }
          return _buildCurlTransition(size, currentWidget, targetWidget);
        },
      ),
    );
  }

  Widget _buildSlideTransition(
    Size size,
    Widget currentWidget,
    Widget targetWidget,
  ) {
    final p = _turnProgress;
    if (_turnDirection == 1) {
      return Stack(
        children: [
          Transform.translate(
            offset: Offset(size.width * (1.0 - p) * 0.28, 0),
            child: targetWidget,
          ),
          Transform.translate(
            offset: Offset(-size.width * p, 0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45 * (1 - p)),
                    blurRadius: 24,
                    offset: const Offset(8, 0),
                  ),
                ],
              ),
              child: currentWidget,
            ),
          ),
        ],
      );
    } else {
      return Stack(
        children: [
          Transform.translate(
            offset: Offset(size.width * p * 0.28, 0),
            child: currentWidget,
          ),
          Transform.translate(
            offset: Offset(-size.width * (1.0 - p), 0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45 * (1 - p)),
                    blurRadius: 24,
                    offset: const Offset(8, 0),
                  ),
                ],
              ),
              child: targetWidget,
            ),
          ),
        ],
      );
    }
  }

  Widget _buildCurlTransition(
    Size size,
    Widget currentWidget,
    Widget targetWidget,
  ) {
    // Normalize curl progress: forward curls top page away (0->1),
    // backward uncurls previous page onto screen (1->0).
    final isForward = _turnDirection == 1;
    final curlAmount = isForward ? _turnProgress : (1.0 - _turnProgress);
    final underPage = isForward ? targetWidget : currentWidget;
    final turningPage = isForward ? currentWidget : targetWidget;

    final foldX = size.width * (1.0 - curlAmount);
    final tilt = (0.5 - _dragYRatio) * 0.22 * math.sin(curlAmount * math.pi);

    return Stack(
      fit: StackFit.expand,
      children: [
        // Underlying destination page
        underPage,

        // Ambient shadow cast by the curled turning page onto the underlying page
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _UnderShadowPainter(
                foldX: foldX,
                tilt: tilt,
                curlAmount: curlAmount,
              ),
            ),
          ),
        ),

        // Remaining visible part of the turning page, clipped along the curved fold line
        ClipPath(
          clipper: _PageCurlClipper(
            foldX: foldX,
            tilt: tilt,
            curlAmount: curlAmount,
          ),
          child: turningPage,
        ),

        // Curled-back paper flap, specular spine sheen, and inner fold shadow
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _PageCurlOverlayPainter(
                foldX: foldX,
                tilt: tilt,
                curlAmount: curlAmount,
                paperBackColor: widget.paperBackColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PageCurlClipper extends CustomClipper<Path> {
  final double foldX;
  final double tilt;
  final double curlAmount;

  _PageCurlClipper({
    required this.foldX,
    required this.tilt,
    required this.curlAmount,
  });

  @override
  Path getClip(Size size) {
    final topX = (foldX - size.height * tilt * 0.45).clamp(0.0, size.width);
    final bottomX = (foldX + size.height * tilt * 0.45).clamp(0.0, size.width);
    final curveBulge = math.sin(curlAmount * math.pi) * 28.0;

    return Path()
      ..moveTo(0, 0)
      ..lineTo(topX, 0)
      ..quadraticBezierTo(
        ((topX + bottomX) / 2 + curveBulge).clamp(0.0, size.width),
        size.height * 0.5,
        bottomX,
        size.height,
      )
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant _PageCurlClipper oldClipper) {
    return oldClipper.foldX != foldX ||
        oldClipper.tilt != tilt ||
        oldClipper.curlAmount != curlAmount;
  }
}

class _UnderShadowPainter extends CustomPainter {
  final double foldX;
  final double tilt;
  final double curlAmount;

  _UnderShadowPainter({
    required this.foldX,
    required this.tilt,
    required this.curlAmount,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shadowWidth = 42.0 * math.sin(curlAmount * math.pi).clamp(0.15, 1.0);
    final topX = (foldX - size.height * tilt * 0.45).clamp(0.0, size.width);
    final bottomX = (foldX + size.height * tilt * 0.45).clamp(0.0, size.width);
    final midX = (topX + bottomX) / 2;

    final rect = Rect.fromLTWH(
      (midX - 6).clamp(0.0, size.width),
      0,
      shadowWidth + 14,
      size.height,
    );

    final paint = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.black.withValues(alpha: 0.46 * (1.0 - curlAmount * 0.5)),
          Colors.black.withValues(alpha: 0.14),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(rect);

    canvas.drawRect(rect, paint);
  }

  @override
  bool shouldRepaint(covariant _UnderShadowPainter oldDelegate) {
    return oldDelegate.foldX != foldX ||
        oldDelegate.tilt != tilt ||
        oldDelegate.curlAmount != curlAmount;
  }
}

class _PageCurlOverlayPainter extends CustomPainter {
  final double foldX;
  final double tilt;
  final double curlAmount;
  final Color paperBackColor;

  _PageCurlOverlayPainter({
    required this.foldX,
    required this.tilt,
    required this.curlAmount,
    required this.paperBackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final sinP = math.sin(curlAmount * math.pi);
    final flapWidth = (size.width * 0.18 * sinP).clamp(8.0, 120.0);
    final topX = (foldX - size.height * tilt * 0.45).clamp(0.0, size.width);
    final bottomX = (foldX + size.height * tilt * 0.45).clamp(0.0, size.width);
    final midX = ((topX + bottomX) / 2 + sinP * 28.0).clamp(0.0, size.width);

    final flapPath = Path()
      ..moveTo(topX, 0)
      ..quadraticBezierTo(midX, size.height * 0.5, bottomX, size.height)
      ..lineTo((bottomX - flapWidth).clamp(0.0, size.width), size.height)
      ..quadraticBezierTo(
        (midX - flapWidth * 1.15).clamp(0.0, size.width),
        size.height * 0.5,
        (topX - flapWidth).clamp(0.0, size.width),
        0,
      )
      ..close();

    final boundRect = flapPath.getBounds();
    if (boundRect.width <= 1) return;

    final flapPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Colors.white.withValues(alpha: 0.28),
          Colors.white.withValues(alpha: 0.62),
          Colors.white.withValues(alpha: 0.18),
        ],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(boundRect);

    canvas.drawShadow(flapPath, Colors.black.withValues(alpha: 0.35), 12, true);
    canvas.drawPath(flapPath, flapPaint);

    // Subtle specular highlight along the curled ridge
    final ridgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = Colors.white.withValues(alpha: 0.24 * sinP);
    final ridgePath = Path()
      ..moveTo(topX, 0)
      ..quadraticBezierTo(midX, size.height * 0.5, bottomX, size.height);
    canvas.drawPath(ridgePath, ridgePaint);
  }

  @override
  bool shouldRepaint(covariant _PageCurlOverlayPainter oldDelegate) {
    return oldDelegate.foldX != foldX ||
        oldDelegate.tilt != tilt ||
        oldDelegate.curlAmount != curlAmount ||
        oldDelegate.paperBackColor != paperBackColor;
  }
}
