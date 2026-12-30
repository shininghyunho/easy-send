import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/glass.dart';
import 'update_controller.dart';

Future<void> showUpdateDialog(BuildContext context, String version) =>
    showDialog<void>(
      context: context,
      builder: (_) => _UpdateDialog(version: version),
    );

class _UpdateDialog extends ConsumerWidget {
  const _UpdateDialog({required this.version});

  final String version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    final started = state.busy || state.step == UpdateStep.copied;
    return TicketDialog(
      title: '새 버전이 있습니다',
      content: Text(_statusText(state) ??
          'v$version(으)로 업데이트할 수 있습니다. 설정과 신뢰 기기는 그대로 유지됩니다.'),
      actions: [
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(started ? '닫기' : '나중에'),
        ),
        const _UpdateButton(),
      ],
    );
  }
}

/// 설정 탭의 버전 표시와 업데이트 버튼.
class UpdateTile extends ConsumerWidget {
  const UpdateTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _statusText(ref.watch(updateControllerProvider));
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('버전 ${ref.watch(appVersionProvider).value ?? ''}'),
      subtitle: status == null ? null : Text(status),
      trailing: canUpdate ? const _UpdateButton() : null,
    );
  }
}

class _UpdateButton extends ConsumerWidget {
  const _UpdateButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    return FilledButton(
      onPressed:
          state.busy ? null : ref.read(updateControllerProvider.notifier).run,
      child: Text(switch (state.step) {
        UpdateStep.checking => '확인 중…',
        UpdateStep.downloading => '${state.percent}%',
        UpdateStep.ready => '설치',
        UpdateStep.copied => '다시 복사',
        _ => '업데이트',
      }),
    );
  }
}

String? _statusText(UpdateState state) => switch (state.step) {
      UpdateStep.latest => '최신 버전입니다',
      UpdateStep.downloading => '새 버전을 내려받는 중입니다',
      UpdateStep.ready => '내려받았습니다. 설치 화면에서 설치를 누르세요',
      UpdateStep.copied =>
        '설치 명령을 복사했습니다. 터미널 앱을 열어 붙여넣고 Enter를 누르면 새 버전으로 바뀝니다',
      UpdateStep.failed => state.error,
      UpdateStep.idle || UpdateStep.checking => null,
    };
