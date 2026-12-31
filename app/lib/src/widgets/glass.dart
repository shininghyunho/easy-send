import 'dart:ui';

import 'package:flutter/material.dart';

import '../theme.dart';

/// 둥근 사각형에 반원 홈 두 개를 낸 티켓 모양. [cut]이 없으면 홈도 없다.
class TicketBorder extends ShapeBorder {
  const TicketBorder({
    this.radius = 28,
    this.notchRadius = 13,
    this.cut,
    this.position = 0,
    this.dashed = false,
  });

  final double radius;
  final double notchRadius;

  /// 절취선 방향. 가로면 양옆에, 세로면 위아래에 홈이 생긴다.
  final Axis? cut;

  /// 절취선 위치. 음수면 아래쪽 또는 오른쪽 끝에서 잰 거리다.
  final double position;

  /// 절취선을 점선으로 그릴지.
  final bool dashed;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  double _cutAt(Rect rect) {
    final (start, end) = cut == Axis.horizontal
        ? (rect.top, rect.bottom)
        : (rect.left, rect.right);
    return position < 0 ? end + position : start + position;
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final body = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    if (cut == null) return body;
    final at = _cutAt(rect);
    final centers = cut == Axis.horizontal
        ? [Offset(rect.left, at), Offset(rect.right, at)]
        : [Offset(at, rect.top), Offset(at, rect.bottom)];
    final notches = Path();
    for (final center in centers) {
      notches.addOval(Rect.fromCircle(center: center, radius: notchRadius));
    }
    return Path.combine(PathOperation.difference, body, notches);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final path = getOuterPath(rect);
    final stroke = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawPath(
          path,
          stroke
            ..color = const Color(0x290A5F46)
            ..strokeWidth = 1)
      ..save()
      ..clipPath(path)
      ..drawPath(
          path,
          stroke
            ..color = Colors.white.withValues(alpha: .55)
            ..strokeWidth = 12)
      ..drawPath(
          path,
          stroke
            ..color = Colors.white.withValues(alpha: .8)
            ..strokeWidth = 2.5)
      ..restore();
    if (dashed) _paintDashes(canvas, rect);
  }

  void _paintDashes(Canvas canvas, Rect rect) {
    final paint = Paint()
      ..color = const Color(0x610A5F46)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final at = _cutAt(rect);
    final horizontal = cut == Axis.horizontal;
    final start = (horizontal ? rect.left : rect.top) + notchRadius + 8;
    final end = (horizontal ? rect.right : rect.bottom) - notchRadius - 8;
    for (var d = start; d < end; d += 11) {
      final to = d + 5 < end ? d + 5 : end;
      canvas.drawLine(
        horizontal ? Offset(d, at) : Offset(at, d),
        horizontal ? Offset(to, at) : Offset(at, to),
        paint,
      );
    }
  }

  @override
  ShapeBorder scale(double t) => TicketBorder(
        radius: radius * t,
        notchRadius: notchRadius * t,
        cut: cut,
        position: position * t,
        dashed: dashed,
      );
}

/// 반투명한 유리 판. [blur]는 비용이 커서 화면에 하나뿐인 것에만 켠다.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    this.shape = const TicketBorder(),
    this.blur = false,
    this.clear = false,
    this.padding = EdgeInsets.zero,
    this.color,
    required this.child,
  });

  final ShapeBorder shape;
  final bool blur;

  /// 뒤의 내용이 더 잘 비치게 할지 여부.
  final bool clear;
  final EdgeInsets padding;

  /// 없으면 반투명한 흰색이다.
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final glass = DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        color: color ?? Colors.white.withValues(alpha: clear ? .14 : .62),
        shadows: [
          BoxShadow(
            color: const Color(0x1F145A42),
            offset: const Offset(0, 8),
            blurRadius: 20,
            // 투명한 유리는 그림자가 안쪽에 비쳐 탁해지지 않게 바깥에만 그린다
            blurStyle: clear ? BlurStyle.outer : BlurStyle.normal,
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
    if (!blur) return glass;
    return Stack(
      children: [
        Positioned.fill(
          child: ClipPath(
            clipper: ShapeBorderClipper(shape: shape),
            child: BackdropFilter(
              filter: ImageFilter.blur(
                  sigmaX: clear ? 5 : 16, sigmaY: clear ? 5 : 16),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        glass,
      ],
    );
  }
}

/// 옅은 초록 바탕과 원 두 개.
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFAFDFB), Color(0xFFEBF6F0)],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: -90,
              top: 20,
              child: _Circle(diameter: 270, color: Color(0xFFDCF0E5)),
            ),
            Positioned(
              right: -80,
              bottom: 20,
              child: _Circle(diameter: 270, color: Color(0xFFE3F3EC)),
            ),
          ],
        ),
      );
}

class _Circle extends StatelessWidget {
  const _Circle({required this.diameter, required this.color});

  final double diameter;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );
}

/// 화면 아래에 떠 있는 탭 막대.
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.tabs,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<({IconData icon, String label})> tabs;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 350),
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Glass(
                shape: StadiumBorder(
                  side: BorderSide(color: Colors.white.withValues(alpha: .8)),
                ),
                blur: true,
                clear: true,
                padding: const EdgeInsets.all(4),
                child: Row(
                  children: [
                    for (final (i, tab) in tabs.indexed)
                      Expanded(child: _tab(context, i, tab)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(
      BuildContext context, int index, ({IconData icon, String label}) tab) {
    final colors = Theme.of(context).colorScheme;
    final selected = index == selectedIndex;
    final color = selected ? colors.primary : colors.onSurface;
    final radius = BorderRadius.circular(30);
    return Semantics(
      selected: selected,
      child: Ink(
        decoration: BoxDecoration(
          color: selected ? Colors.white.withValues(alpha: .7) : null,
          borderRadius: radius,
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: () => onSelected(index),
          child: SizedBox(
            height: 58,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(tab.icon, size: 22, color: color),
                Text(
                  tab.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 티켓 모양 창. 절취선 아래에 버튼을 둔다.
class TicketDialog extends StatelessWidget {
  const TicketDialog({
    super.key,
    required this.title,
    this.badge,
    required this.content,
    required this.actions,
  });

  final String title;
  final Widget? badge;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final buttonHeight = 44 * textFactor(context);
    return Dialog(
      backgroundColor: const Color(0xFFFBFDFC),
      shape: TicketBorder(
        notchRadius: 11,
        cut: Axis.horizontal,
        position: -(buttonHeight + 38),
        dashed: true,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 26, 28, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            namesRoute: true,
                            child: Text(
                              title,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        ?badge,
                      ],
                    ),
                    const SizedBox(height: 10),
                    Flexible(child: content),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 20, 28, 18),
              child: SizedBox(
                height: buttonHeight,
                child: Row(
                  spacing: 10,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final action in actions) Expanded(child: action),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
