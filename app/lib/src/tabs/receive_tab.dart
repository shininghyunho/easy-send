import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../format.dart';
import '../providers.dart';

final _canOpenFiles = Platform.isMacOS || Platform.isWindows;

void _openFile(File file) =>
    Process.run(Platform.isWindows ? 'explorer' : 'open', [file.path]);

void _showInFolder(File file) => Platform.isWindows
    ? Process.run('explorer', ['/select,', file.path])
    : Process.run('open', ['-R', file.path]);

class ReceiveTab extends ConsumerWidget {
  const ReceiveTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 24),
          Icon(Icons.computer,
              size: 72, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(
            controller.settings.alias,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            '수신 대기 중 · 포트 ${controller.port}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          Text(
            '지문 ${shortFingerprint(controller.fingerprint)}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            '저장 폴더: ${controller.saveFolderLabel}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (controller.saveFolderUnavailable)
            Text(
              saveFolderUnavailableMessage,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (controller.recentReceived.isNotEmpty) ...[
            const SizedBox(height: 32),
            Text('받은 파일', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final file in controller.recentReceived)
              ListTile(
                dense: true,
                leading: const Icon(Icons.download_done),
                title: Text(file.uri.pathSegments.last),
                subtitle: Text(file.parent.path,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                // Android는 open_filex 도입 여부 판단 전까지 미지원
                onTap: _canOpenFiles ? () => _openFile(file) : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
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
              ),
          ],
        ],
      ),
    );
  }
}
