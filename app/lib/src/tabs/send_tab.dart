import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../approval_dialog.dart';
import '../format.dart';
import '../providers.dart';
import '../rust/api/easy_send.dart';
import '../widgets/glass.dart';
import '../widgets/tickets.dart';

class SendTab extends ConsumerWidget {
  const SendTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    final discovered = ref.watch(discoveredDevicesProvider).value ??
        controller.currentDevices;
    final shared = ref.watch(sharedFilesProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final devices = _merge(discovered, controller.manualDevices);
        return TicketPage(
          ticket: _SendTicket(hasDevices: devices.isNotEmpty),
          header: [
            _SharedFilesCard(shared: shared),
            ListHeader(
              '기기',
              action: IconButton(
                tooltip: '새로고침',
                icon: const Icon(Icons.refresh),
                onPressed: controller.refreshDiscovery,
              ),
            ),
            if (devices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Text(
                  '같은 네트워크에서 easy-send를 실행 중인 기기가 없습니다.\n'
                  '안 보이면 설정 탭에서 IP를 직접 입력하세요.',
                  textAlign: TextAlign.center,
                ),
              ),
          ],
          tickets: [
            for (final device in devices)
              _DropTicket(
                onDrop: (paths) => _sendDropped(context, ref, device, paths),
                builder: (highlighted) => _deviceTicket(
                  device,
                  highlighted,
                  shared.isLoading
                      ? null
                      : () => _pickAndSend(context, ref, device),
                ),
              ),
          ],
        );
      },
    );
  }

  ListTicket _deviceTicket(
          DeviceSnapshot device, bool highlighted, VoidCallback? onSend) =>
      ListTicket(
        highlighted: highlighted,
        icon: deviceIcon(device.deviceType),
        title: device.alias,
        subtitle: '${device.ip}:${device.port}',
        onTap: onSend,
        actions: [
          IconButton(
            tooltip: '보내기',
            icon: const Icon(Icons.send_outlined),
            onPressed: onSend,
          ),
        ],
      );

  /// 탐색 목록 우선(주소가 최신), 수동 추가분은 지문이 겹치지 않을 때만.
  List<DeviceSnapshot> _merge(
      List<DeviceSnapshot> discovered, List<DeviceSnapshot> manual) {
    final seen = discovered.map((d) => d.fingerprint).toSet();
    return [
      ...discovered,
      ...manual.where((d) => seen.contains(d.fingerprint) == false),
    ];
  }

  Future<void> _sendDropped(BuildContext context, WidgetRef ref,
      DeviceSnapshot device, List<String> paths) async {
    final files = paths.where(FileSystemEntity.isFileSync).map(File.new);
    if (files.length < paths.length) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('폴더는 보낼 수 없습니다')));
    }
    if (files.isEmpty) return;
    await _pickAndSend(context, ref, device, files.toList());
  }

  /// [dropped]가 없으면 공유받은 파일을, 그것도 없으면 선택 창에서 고른다.
  Future<void> _pickAndSend(
      BuildContext context, WidgetRef ref, DeviceSnapshot device,
      [List<File>? dropped]) async {
    final controller = ref.read(appControllerProvider);
    final progress = ref.read(sendControllerProvider);
    if (progress?.inFlight == true) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('전송이 이미 진행 중입니다')));
      return;
    }
    final shared = ref.read(sharedFilesProvider).value ?? const [];
    final files =
        dropped ?? (shared.isNotEmpty ? shared : await _pickFiles());
    if (files.isEmpty) return;

    if (await controller.isTrusted(device.fingerprint) == false) {
      if (context.mounted == false) return;
      final trusted = await showTrustConfirmDialog(context,
          alias: device.alias, fingerprint: device.fingerprint);
      if (trusted != true) {
        ref.read(sendControllerProvider.notifier).clearPickedCopies();
        return;
      }
      await controller.addTrusted(device.fingerprint, device.alias);
    }
    ref.read(sendControllerProvider.notifier).send(device, files);
    if (shared.isNotEmpty) ref.read(sharedFilesProvider.notifier).clear();
  }

  Future<List<File>> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    return (result?.paths ?? const [])
        .whereType<String>()
        .map(File.new)
        .toList();
  }
}

/// 데스크톱에서 파일을 끌어다 놓을 수 있는 영역.
class _DropTicket extends StatefulWidget {
  const _DropTicket({required this.onDrop, required this.builder});

  final void Function(List<String> paths) onDrop;
  final Widget Function(bool highlighted) builder;

  @override
  State<_DropTicket> createState() => _DropTicketState();
}

class _DropTicketState extends State<_DropTicket> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final desktop = defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows;
    return DropTarget(
      // desktop_drop은 위치만 비교하므로 숨은 탭이나 확인 창 뒤에서는 끈다
      enable: desktop &&
          Visibility.of(context) &&
          (ModalRoute.of(context)?.isCurrent ?? true),
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) =>
          widget.onDrop(details.files.map((f) => f.path).toList()),
      child: widget.builder(_over),
    );
  }
}

class _SharedFilesCard extends ConsumerWidget {
  const _SharedFilesCard({required this.shared});

  final AsyncValue<List<File>> shared;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (String title, String? subtitle) = switch (shared) {
      AsyncValue(isLoading: true) => ('공유한 파일을 준비하는 중…', null),
      AsyncValue(:final error?) => (
          error is PlatformException ? error.message ?? '$error' : '$error',
          null
        ),
      AsyncValue(:final value) => (
          '공유한 파일 ${value?.length ?? 0}개 — 보낼 기기를 선택하세요',
          value?.map((f) => f.uri.pathSegments.last).join(', ')
        ),
    };
    if (shared case AsyncData(value: [], isLoading: false)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Glass(
        shape: const TicketBorder(radius: 22),
        child: ListTile(
          title: Text(title),
          subtitle: subtitle == null
              ? null
              : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: shared.isLoading
              ? null
              : IconButton(
                  tooltip: '공유 취소',
                  icon: const Icon(Icons.close),
                  onPressed: ref.read(sharedFilesProvider.notifier).clear,
                ),
        ),
      ),
    );
  }
}

/// 전송 중이면 진행률을, 아니면 내 기기를 보여준다.
class _SendTicket extends ConsumerWidget {
  const _SendTicket({required this.hasDevices});

  final bool hasDevices;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(appControllerProvider);
    final progress = ref.watch(sendControllerProvider);
    final alias = controller.settings.alias;
    if (progress == null) {
      return DeviceTicket(
        label: '보내는 기기',
        alias: alias,
        deviceType: controller.deviceType,
        status: hasDevices ? '보낼 기기를 선택하세요' : '기기를 찾는 중',
        details: [
          TicketDetail('포트', '${controller.port}'),
          TicketDetail('지문', shortFingerprint(controller.fingerprint)),
        ],
      );
    }
    final colors = Theme.of(context).colorScheme;
    final total = '파일 ${progress.fileCount}개 · '
        '${formatBytes(progress.totalBytes)}';
    // 전송을 시작하지 못했으면 전체 용량을 아직 모른다
    final stoppedAt = progress.totalBytes == 0
        ? '파일 ${progress.fileCount}개'
        : '${progress.fileCount}개 중 ${progress.fileIndex + 1}번째 파일에서 멈춤';
    final (String? headline, Color? color, String caption) =
        switch (progress.phase) {
      SendPhase.waitingApproval => (
          '승인 대기 중',
          null,
          '${progress.targetAlias}에서 승인하면 시작합니다'
        ),
      SendPhase.uploading => (
          null,
          null,
          '전송 중 (${progress.fileIndex + 1}/${progress.fileCount})'
        ),
      SendPhase.done => ('전송 완료', colors.primary, total),
      SendPhase.canceled => ('전송 취소됨', null, stoppedAt),
      SendPhase.failed => ('전송 실패', colors.error, stoppedAt),
    };
    final uploading = progress.phase == SendPhase.uploading;
    final sender = ref.read(sendControllerProvider.notifier);
    return TransferTicket(
      from: (alias: alias, deviceType: controller.deviceType),
      to: (alias: progress.targetAlias, deviceType: progress.targetDeviceType),
      progress: progress.ratio,
      headline: headline,
      headlineColor: color,
      caption: caption,
      fileName: uploading ? progress.currentFileName : null,
      sizeText: uploading
          ? '${formatBytes(progress.sentBytes)} / '
              '${formatBytes(progress.totalBytes)}'
          : null,
      error: progress.message,
      footer: Align(
        alignment: Alignment.centerRight,
        child: FilledButton.tonal(
          onPressed: progress.inFlight ? sender.cancel : sender.dismiss,
          child: Text(progress.inFlight ? '취소' : '닫기'),
        ),
      ),
    );
  }
}
