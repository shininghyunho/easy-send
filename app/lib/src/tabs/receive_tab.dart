import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_controller.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/tickets.dart';

class ReceiveTab extends ConsumerWidget {
  const ReceiveTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => TicketPage(
        ticket: _ReceiveTicket(controller),
        header: [
          if (controller.saveFolderUnavailable) const SaveFolderNotice(),
          if (controller.recentReceived.isNotEmpty) const ListHeader('받은 파일'),
        ],
        tickets: [
          for (final file in controller.recentReceived)
            ListTicket(
              icon: fileIcon(file.path),
              title: file.uri.pathSegments.last,
              subtitle: file.parent.path.split('/').last,
              // `open`은 macOS 전용 — Android는 open_filex 도입 여부 판단 전까지 미지원
              onTap: Platform.isMacOS
                  ? () => Process.run('open', [file.path])
                  : null,
              actions: [
                if (Platform.isMacOS)
                  IconButton(
                    tooltip: 'Finder에서 표시',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: () => Process.run('open', ['-R', file.path]),
                  ),
                IconButton(
                  tooltip: '목록에서 지우기',
                  icon: const Icon(Icons.close),
                  onPressed: () => controller.removeReceived(file),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ReceiveTicket extends StatelessWidget {
  const _ReceiveTicket(this.controller);

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final alias = controller.settings.alias;
    // 티켓은 좁아서 폴더 이름만 보여준다. 전체 경로는 설정 탭에 있다
    final saveFolder =
        TicketDetail('저장 폴더', controller.saveFolderLabel.split('/').last);
    return ValueListenableBuilder(
      valueListenable: controller.receiving,
      builder: (context, progress, _) => progress == null
          ? DeviceTicket(
              label: '받는 기기',
              alias: alias,
              deviceType: controller.deviceType,
              status: '수신 대기 중',
              details: [
                TicketDetail('포트', '${controller.port}'),
                saveFolder,
                TicketDetail('지문', shortFingerprint(controller.fingerprint)),
              ],
            )
          : TransferTicket(
              from: (
                alias: progress.fromAlias,
                deviceType: progress.fromDeviceType,
              ),
              to: (alias: alias, deviceType: controller.deviceType),
              progress:
                  transferRatio(progress.receivedBytes, progress.totalBytes),
              caption: '받는 중 (${progress.fileIndex + 1}/${progress.fileCount})',
              fileName: progress.fileName,
              sizeText: '${formatBytes(progress.receivedBytes)} / '
                  '${formatBytes(progress.totalBytes)}',
              footer: ConstrainedBox(
                constraints: BoxConstraints(
                    maxWidth: isWideLayout(context) ? double.infinity : 110),
                child: saveFolder,
              ),
            ),
    );
  }
}
