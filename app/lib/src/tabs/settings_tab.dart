import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_controller.dart';
import '../device_name.dart';
import '../format.dart';
import '../providers.dart';
import '../rust/api/easy_send.dart';
import '../theme.dart';
import '../update/update_view.dart';
import '../widgets/glass.dart';
import '../widgets/tickets.dart';

/// PRD 4.1 기본 서비스 포트.
const _defaultServicePort = 53318;

class SettingsTab extends ConsumerStatefulWidget {
  const SettingsTab({super.key});

  @override
  ConsumerState<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends ConsumerState<SettingsTab> {
  late final TextEditingController _alias;
  final _manualAddress = TextEditingController();
  bool _addingManual = false;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _alias = TextEditingController(
        text: ref.read(appControllerProvider).settings.alias);
  }

  @override
  void dispose() {
    _alias.dispose();
    _manualAddress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(appControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final device = _deviceCard(controller);
        final address = _addressCard();
        final trusted = _trustedCard(controller);
        const about = _SettingsCard(title: '앱 정보', children: [UpdateTile()]);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              20, 12, 20, MediaQuery.paddingOf(context).bottom + 8),
          child: isWideLayout(context)
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 20,
                  children: [
                    Expanded(child: Column(children: [device, about])),
                    Expanded(child: Column(children: [address, trusted])),
                  ],
                )
              : Column(children: [device, address, trusted, about]),
        );
      },
    );
  }

  Widget _deviceCard(AppController controller) => _SettingsCard(
        title: '내 기기',
        children: [
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _alias,
                  decoration: InputDecoration(
                    labelText: '기기 이름 (alias)',
                    suffixIcon: IconButton(
                      tooltip: '무작위 이름',
                      icon: const Icon(Icons.casino_outlined),
                      onPressed: () => _alias.text = randomDeviceName(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _applying ? null : _applyAlias,
                child: const Text('적용'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('저장 폴더'),
            subtitle: Text(controller.saveFolderLabel),
            trailing: FilledButton.tonal(
              onPressed: _applying ? null : _pickSaveDir,
              child: const Text('변경'),
            ),
          ),
          if (controller.saveFolderUnavailable) const SaveFolderNotice(),
          // Android 11부터 폴더 선택 화면에서 Downloads를 고를 수 없어 따로 둔다
          if (controller.settings.androidFolder != null)
            TextButton(
              onPressed: _applying ? null : _resetSaveDir,
              child: const Text('Downloads로 되돌리기'),
            ),
        ],
      );

  Widget _addressCard() => _SettingsCard(
        title: 'IP 직접 입력',
        children: [
          Text(
            '멀티캐스트가 막힌 네트워크에서 상대 기기를 목록에 추가합니다.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _manualAddress,
                  decoration: const InputDecoration(
                    labelText: '기기 주소',
                    helperText: '192.168.0.10 또는 192.168.0.10:53318',
                    helperMaxLines: 2,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton(
                  onPressed: _addingManual ? null : _addManualDevice,
                  child: _addingManual
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('추가'),
                ),
              ),
            ],
          ),
        ],
      );

  Widget _trustedCard(AppController controller) => _SettingsCard(
        title: '신뢰 기기',
        children: [
          if (controller.trusted.isEmpty)
            Text('아직 없습니다. 첫 전송을 승인하면 여기에 저장됩니다.',
                style: Theme.of(context).textTheme.bodySmall),
          for (final device in controller.trusted)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(device.alias),
              subtitle: Text(
                  '${shortFingerprint(device.fingerprint)}\n최초 승인 '
                  '${DateTime.parse(device.trustedAt).toLocal().toString().substring(0, 16)}'),
              trailing: IconButton(
                tooltip: '신뢰 해제',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => controller.removeTrusted(device.fingerprint),
              ),
            ),
        ],
      );

  Future<void> _applyAlias() async {
    final alias = _alias.text.trim();
    final settings = ref.read(appControllerProvider).settings;
    if (alias.isEmpty) {
      _toast('기기 이름을 입력하세요');
      return;
    }
    if (alias == settings.alias) {
      _toast('지금 이름과 같습니다');
      return;
    }
    await _apply(settings.withAlias(alias), '기기 이름을 적용했습니다');
  }

  Future<void> _pickSaveDir() async {
    final AppSettings? next;
    try {
      next = await ref.read(appControllerProvider).pickSaveFolder();
    } catch (_) {
      _toast('폴더를 선택하지 못했습니다');
      return;
    }
    if (next == null || !mounted) return;
    await _apply(next, '저장 폴더를 변경했습니다');
  }

  Future<void> _resetSaveDir() => _apply(
      ref.read(appControllerProvider).settings.withAndroidFolder(null),
      '저장 폴더를 변경했습니다');

  Future<void> _apply(AppSettings next, String successMessage) async {
    setState(() => _applying = true);
    try {
      await ref.read(appControllerProvider).applySettings(next);
      _toast(successMessage);
    } catch (_) {
      _toast('설정을 적용하지 못했습니다');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _addManualDevice() async {
    final input = _manualAddress.text.trim();
    if (input.isEmpty) return;
    final parts = input.split(':');
    final address = parts[0];
    final port =
        parts.length > 1 ? int.tryParse(parts[1]) : _defaultServicePort;
    if (address.isEmpty || port == null) {
      _toast('주소 형식이 잘못되었습니다');
      return;
    }
    setState(() => _addingManual = true);
    final controller = ref.read(appControllerProvider);
    try {
      final device = await manualExchangeInfo(address: address, port: port)
          .timeout(const Duration(seconds: 10));
      controller.addManualDevice(device);
      _manualAddress.clear();
      _toast('${device.alias} 추가됨 — 보내기 탭에서 확인하세요');
    } catch (e) {
      if ('$e'.contains('지문')) {
        _toast('기기 지문이 응답과 다릅니다 — 추가하지 않았습니다');
      } else {
        _toast('연결 실패 — 주소와 상대 앱 실행 여부를 확인하세요');
      }
    } finally {
      if (mounted) setState(() => _addingManual = false);
    }
  }

  void _toast(String message) {
    if (mounted == false) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Glass(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );
}
