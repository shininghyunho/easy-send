import 'package:flutter/material.dart';

import '../format.dart';
import '../theme.dart';
import 'glass.dart';

IconData deviceIcon(String deviceType) =>
    deviceType == 'mobile' ? Icons.smartphone : Icons.laptop;

const _imageExtensions = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'};

IconData fileIcon(String name) =>
    _imageExtensions.contains(name.split('.').last.toLowerCase())
        ? Icons.image_outlined
        : Icons.insert_drive_file_outlined;

/// 절취선 위의 비행기. 위치는 [progress](0~1)로만 정한다.
class FlightPath extends StatelessWidget {
  const FlightPath({super.key, required this.progress, required this.planeSize});

  final double progress;
  final double planeSize;

  @override
  Widget build(BuildContext context) {
    // 새 전송이 0에서 시작할 때 비행기가 거꾸로 날아가지 않게 바로 옮긴다
    final jump = progress == 0 || MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: TweenAnimationBuilder(
        // 완료 상태로 처음 나타나도 출발점에서 날아간다
        tween: Tween<double>(begin: 0, end: progress),
        duration: jump ? Duration.zero : const Duration(milliseconds: 300),
        builder: (context, value, plane) => CustomPaint(
          painter: _FlightLinePainter(value),
          child: Align(
            alignment: Alignment(value * 2 - 1, 0),
            heightFactor: 1,
            child: plane,
          ),
        ),
        child: RotatedBox(
          quarterTurns: 1,
          child: Icon(
            Icons.flight,
            size: planeSize,
            color: const Color(0xFF0F6B4B),
            shadows: const [Shadow(color: Colors.white, blurRadius: 3)],
          ),
        ),
      ),
    );
  }
}

class _FlightLinePainter extends CustomPainter {
  _FlightLinePainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final paint = Paint()
      ..color = const Color(0x993AA57C)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var x = 0.0; x <= size.width; x += 11) {
      canvas.drawLine(Offset(x, y), Offset(x + 1, y), paint);
    }
    if (progress > 0) {
      canvas.drawLine(Offset(0, y), Offset(size.width * progress, y),
          paint..color = const Color(0xFF3AA57C));
    }
  }

  @override
  bool shouldRepaint(_FlightLinePainter old) => old.progress != progress;
}

/// 절취선과 비행기가 있는 큰 티켓의 틀.
class _TicketFrame extends StatelessWidget {
  const _TicketFrame({
    required this.progress,
    required this.top,
    required this.bottom,
  });

  final double progress;
  final Widget top;
  final Widget bottom;

  @override
  Widget build(BuildContext context) {
    if (!isWideLayout(context)) {
      const planeSize = 50.0;
      final cutAt = 176 * textFactor(context);
      return Glass(
        shape: TicketBorder(cut: Axis.horizontal, position: cutAt),
        blur: true,
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: cutAt - planeSize / 2 - 32, child: top),
            FlightPath(progress: progress, planeSize: planeSize),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 46),
              child: bottom,
            ),
          ],
        ),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      const planeSize = 56.0;
      final cutAt = constraints.maxHeight * .56;
      return Glass(
        shape: TicketBorder(cut: Axis.horizontal, position: cutAt),
        blur: true,
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: cutAt - planeSize / 2 - 28, child: top),
            FlightPath(progress: progress, planeSize: planeSize),
            const SizedBox(height: 8),
            Expanded(child: bottom),
          ],
        ),
      );
    });
  }
}

/// 이름과 값. 넓은 화면에서는 한 줄, 좁은 화면에서는 위아래로 놓는다.
class TicketDetail extends StatelessWidget {
  const TicketDetail(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      label,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    final valueText = Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    );
    if (!isWideLayout(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [labelText, valueText],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 16,
        children: [labelText, Flexible(child: valueText)],
      ),
    );
  }
}

/// 전송하지 않을 때 내 기기를 보여주는 티켓. 비행기는 출발점에 멈춰 있다.
class DeviceTicket extends StatelessWidget {
  const DeviceTicket({
    super.key,
    required this.label,
    required this.alias,
    required this.deviceType,
    required this.status,
    required this.details,
  });

  final String label;
  final String alias;
  final String deviceType;
  final String status;
  final List<TicketDetail> details;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = isWideLayout(context);
    final name = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant)),
        // 긴 이름은 자르지 않고 줄여서 한 줄로 보여준다
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            alias,
            style: TextStyle(
              fontSize: wide ? 36 : 32,
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          status,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: colors.primary,
          ),
        ),
      ],
    );
    return _TicketFrame(
      progress: 0,
      top: wide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(deviceIcon(deviceType), size: 72),
                const SizedBox(height: 12),
                name,
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: name),
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 16),
                  child: Icon(deviceIcon(deviceType), size: 44),
                ),
              ],
            ),
      bottom: wide
          ? Column(children: details)
          : Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 8,
              children: details,
            ),
    );
  }
}

typedef TicketDevice = ({String alias, String deviceType});

/// 전송 상태를 보여주는 티켓.
class TransferTicket extends StatelessWidget {
  const TransferTicket({
    super.key,
    required this.from,
    required this.to,
    required this.progress,
    this.headline,
    this.headlineColor,
    required this.caption,
    this.fileName,
    this.sizeText,
    this.error,
    required this.footer,
  });

  final TicketDevice from;
  final TicketDevice to;
  final double progress;

  /// null이면 진행률(%)을 보여준다.
  final String? headline;
  final Color? headlineColor;
  final String caption;
  final String? fileName;
  final String? sizeText;
  final String? error;
  final Widget footer;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = isWideLayout(context);
    // 좁은 화면의 가운데 칸에는 짧은 글만 들어간다
    final captionBelow = !wide && headline != null;
    final captionText = Text(
      caption,
      textAlign: captionBelow ? TextAlign.start : TextAlign.center,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
    );
    final middle = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            headline ?? '${(progress * 100).floor()}%',
            style: TextStyle(
              fontSize: headline == null ? (wide ? 76 : 52) : 30,
              fontWeight: FontWeight.w700,
              height: 1.1,
              color: headlineColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (!captionBelow) ...[const SizedBox(height: 6), captionText],
      ],
    );
    final info = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (captionBelow) captionText,
        if (fileName case final name?)
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        if (sizeText case final text?)
          Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: colors.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        if (error case final text?)
          Text(text, style: TextStyle(fontSize: 14, color: colors.error)),
      ],
    );
    return _TicketFrame(
      progress: progress,
      top: wide
          ? Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    Expanded(child: _Endpoint(from)),
                    Expanded(child: _Endpoint(to, alignEnd: true)),
                  ],
                ),
                Expanded(child: Center(child: middle)),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: _Endpoint(from)),
                Expanded(flex: 6, child: middle),
                Expanded(flex: 5, child: _Endpoint(to, alignEnd: true)),
              ],
            ),
      bottom: wide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: SingleChildScrollView(child: info)),
                footer,
              ],
            )
          : Row(
              spacing: 12,
              children: [Expanded(child: info), footer],
            ),
    );
  }
}

class _Endpoint extends StatelessWidget {
  const _Endpoint(this.device, {this.alignEnd = false});

  final TicketDevice device;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment:
            alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Icon(deviceIcon(device.deviceType), size: 28),
          const SizedBox(height: 4),
          Text(
            device.alias,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: alignEnd ? TextAlign.end : TextAlign.start,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ],
      );
}

/// 목록 한 줄. 세로 절취선 오른쪽 칸에 버튼을 둔다.
class ListTicket extends StatelessWidget {
  const ListTicket({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    required this.actions,
    this.highlighted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final List<Widget> actions;

  /// 끌고 있는 파일이 위에 있을 때 색을 입힌다.
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final stubWidth = 34.0 + 44 * actions.length;
    return Glass(
      shape: TicketBorder(
        radius: 22,
        notchRadius: 9,
        cut: Axis.vertical,
        position: -stubWidth,
        dashed: true,
      ),
      color:
          highlighted ? Theme.of(context).colorScheme.primaryContainer : null,
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(22)),
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 76),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 14, 10),
                  child: Row(
                    spacing: 14,
                    children: [
                      Icon(icon, size: 26),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: stubWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: actions,
            ),
          ),
        ],
      ),
    );
  }
}

/// 티켓과 목록의 배치. 좁으면 위아래로, 넓으면 티켓을 왼쪽에 고정한다.
class TicketPage extends StatelessWidget {
  const TicketPage({
    super.key,
    required this.ticket,
    required this.header,
    required this.tickets,
  });

  final Widget ticket;

  /// 목록 위에 놓는 안내와 제목.
  final List<Widget> header;
  final List<Widget> tickets;

  @override
  Widget build(BuildContext context) {
    // Scaffold가 탭 막대의 높이를 아래쪽 padding으로 알려준다
    final bottom = MediaQuery.paddingOf(context).bottom + 24;
    if (!isWideLayout(context)) {
      return ListView(
        padding: EdgeInsets.fromLTRB(20, 12, 20, bottom),
        children: [
          ticket,
          const SizedBox(height: 14),
          ...header,
          for (final item in tickets)
            Padding(padding: const EdgeInsets.only(bottom: 14), child: item),
        ],
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      const side = 24.0, gap = 20.0;
      final ticketWidth = (constraints.maxWidth * .375).clamp(372.0, 480.0);
      final listWidth = constraints.maxWidth - ticketWidth - side * 2 - gap;
      final columns = listWidth >= 640 ? 2 : 1;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(side, 20, 0, bottom),
            child: SizedBox(width: ticketWidth, child: ticket),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(gap, 20, side, bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...header,
                  Wrap(
                    spacing: 14,
                    runSpacing: 12,
                    children: [
                      for (final item in tickets)
                        SizedBox(
                          width: (listWidth - 14 * (columns - 1)) / columns,
                          child: item,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// 목록 제목 줄.
class ListHeader extends StatelessWidget {
  const ListHeader(this.title, {super.key, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              ?action,
            ],
          ),
        ),
      );
}

/// 고른 폴더를 쓸 수 없을 때의 안내.
class SaveFolderNotice extends StatelessWidget {
  const SaveFolderNotice({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text(
          saveFolderUnavailableMessage,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
}
