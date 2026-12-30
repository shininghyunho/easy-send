import 'package:flutter/material.dart';

import 'format.dart';
import 'rust/api/easy_send.dart';
import 'widgets/glass.dart';
import 'widgets/tickets.dart';

/// 답하기 전에 [ended]로 이 요청의 id가 오면 창을 닫고 null을 돌려준다.
Future<bool?> showApprovalDialog(
    BuildContext context, ApprovalRequest request, Stream<int> ended) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ApprovalDialog(request: request),
  );
  final subscription = ended.where((id) => id == request.id).listen((_) {
    // 위에 다른 창이 떠 있어도 이 창만 닫는다
    if (route.isActive) navigator.removeRoute(route);
  });
  return navigator.push(route).whenComplete(subscription.cancel);
}

/// 수신 승인 다이얼로그 — 알던 기기여도 항상 뜬다 (PRD D4).
class ApprovalDialog extends StatelessWidget {
  const ApprovalDialog({super.key, required this.request});

  final ApprovalRequest request;

  @override
  Widget build(BuildContext context) {
    final totalBytes = request.files.fold(0, (sum, m) => sum + m.size);
    final colors = Theme.of(context).colorScheme;
    return TicketDialog(
      title: '${request.senderAlias}의 전송 요청',
      badge: request.isNewDevice
          ? Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '새 기기',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: colors.onErrorContainer,
                ),
              ),
            )
          : null,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('파일 ${request.files.length}개 · ${formatBytes(totalBytes)}'),
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final meta in request.files)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(fileIcon(meta.name)),
                    title: Text(meta.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text(formatBytes(meta.size)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '지문 ${shortFingerprint(request.senderFingerprint)}',
            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('거절'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('승인'),
        ),
      ],
    );
  }
}

/// 송신 측 최초 신뢰 확인 (PRD 4.4 TOFU 송신 규칙).
Future<bool?> showTrustConfirmDialog(
    BuildContext context, {required String alias, required String fingerprint}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => TicketDialog(
      title: '새 기기',
      content: Text(
          '$alias에 처음 보냅니다.\n지문 ${shortFingerprint(fingerprint)}\n이 기기를 신뢰할까요?'),
      actions: [
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('신뢰'),
        ),
      ],
    ),
  );
}
