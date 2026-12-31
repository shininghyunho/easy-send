import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_controller.dart';
import '../format.dart';
import '../providers.dart';
import '../theme.dart';
import '../widgets/tickets.dart';

final _canOpenFiles = Platform.isMacOS || Platform.isWindows;

void _openFile(File file) =>
    Process.run(Platform.isWindows ? 'explorer' : 'open', [file.path]);

// 탐색기는 따옴표가 없는 경로를 쉼표에서 자른다. Process.run은 공백이 있을 때만 따옴표를
// 붙이므로 PowerShell로 붙인다. 파일 이름이 명령으로 실행되지 않게 환경 변수로 넘긴다
void _showInFolder(File file) => Platform.isWindows
    ? Process.run(
        'powershell',
        [
          '-NoProfile',
          '-Command',
          r'''Start-Process explorer ('/select,"' + $env:EASY_SEND_FILE + '"')''',
        ],
        environment: {'EASY_SEND_FILE': file.path},
      )
    : Process.run('open', ['-R', file.path]);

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
              subtitle: file.parent.path.split(Platform.pathSeparator).last,
              // Android는 open_filex 도입 여부 판단 전까지 미지원
              onTap: _canOpenFiles ? () => _openFile(file) : null,
              actions: [
                if (_canOpenFiles)
                  IconButton(
                    tooltip:
                        Platform.isWindows ? '탐색기에서 표시' : 'Finder에서 표시',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: () => _showInFolder(file),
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
        TicketDetail('저장 폴더',
            controller.saveFolderLabel.split(Platform.pathSeparator).last);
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
              // 빈 파일만 받아도 끝나면 1이다
              progress: progress.done
                  ? 1
                  : transferRatio(progress.receivedBytes, progress.totalBytes),
              headline: progress.done ? '받기 완료' : null,
              headlineColor: Theme.of(context).colorScheme.primary,
              caption: progress.done
                  ? '파일 ${progress.fileCount}개 · '
                      '${formatBytes(progress.totalBytes)}'
                  : '받는 중 (${progress.fileIndex + 1}/${progress.fileCount})',
              fileName: progress.done ? null : progress.fileName,
              sizeText: progress.done
                  ? null
                  : '${formatBytes(progress.receivedBytes)} / '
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
