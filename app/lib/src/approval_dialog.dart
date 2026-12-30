import 'dart:async';

import 'package:flutter/material.dart';

import 'format.dart';
import 'rust/api/easy_send.dart';
import 'widgets/glass.dart';
import 'widgets/tickets.dart';

Future<bool?> showApprovalDialog(BuildContext context, ApprovalRequest request) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ApprovalDialog(request: request),
  );
}

/// 수신 승인 다이얼로그 — 알던 기기여도 항상 뜬다 (PRD D4).
class ApprovalDialog extends StatefulWidget {
  const ApprovalDialog({super.key, required this.request});

  final ApprovalRequest request;

  @override
  State<ApprovalDialog> createState() => _ApprovalDialogState();
}

class _ApprovalDialogState extends State<ApprovalDialog> {
  Timer? _timeout;

  @override
  void initState() {
    super.initState();
    // 코어가 60초에 408로 응답하므로 다이얼로그도 함께 닫는다
    _timeout = Timer(const Duration(seconds: 60), () {
      if (mounted) Navigator.of(context).pop(false);
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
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
