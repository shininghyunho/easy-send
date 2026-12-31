import 'dart:async';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _request = ApprovalRequest(
  id: 1,
  senderAlias: 'phone',
  senderFingerprint: 'fedcba9876543210fedcba9876543210',
  isNewDevice: false,
  files: [FileItem(id: 'f1', name: 'a.txt', size: 1)],
);

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

/// Rust 대역. 승인 요청은 테스트가 직접 보낸다.
class _FakeRustApi implements RustLibApi {
  late FutureOr<bool> Function(ApprovalRequest) requestApproval;

  @override
  Future<NodeStatus> crateApiEasySendNodeStart({
    required NodeConfig config,
    required FutureOr<bool> Function(ApprovalRequest) onApproval,
  }) async {
    requestApproval = onApproval;
    return const NodeStatus(port: 53318, fingerprint: 'abcdef0123456789');
  }

  @override
  Stream<List<DeviceSnapshot>> crateApiEasySendNodeDeviceEvents() =>
      const Stream.empty();

  @override
  Stream<int> crateApiEasySendNodeApprovalEndedEvents() => const Stream.empty();

  @override
  Stream<ReceiveProgress?> crateApiEasySendNodeReceiveEvents() =>
      const Stream.empty();

  @override
  Stream<SavedFileEvent> crateApiEasySendNodeSavedEvents() =>
      const Stream.empty();

  @override
  Future<List<TrustedDeviceView>> crateApiEasySendTrustList() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const native = MethodChannel('easy_send/native');
  final api = _FakeRustApi();
  late Directory base;
  late bool windowShown;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    base = Directory.systemTemp.createTempSync('es-window');
    PathProviderPlatform.instance = _Paths(base.path);
    windowShown = false;
    messenger.setMockMethodCallHandler(native, (call) async {
      if (call.method == 'showWindow') windowShown = true;
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(native, null);
    base.deleteSync(recursive: true);
  });

  test('macOS는 답을 기다리는 동안 창을 앞으로 꺼낸다', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final controller = await AppController.start(android: false);
    final answer = Completer<bool>();
    controller.approvalHandler = (_) => answer.future;

    final approved = api.requestApproval(_request);
    await pumpEventQueue();
    expect(windowShown, isTrue);

    answer.complete(true);
    expect(await approved, isTrue);
  });

  test('네이티브 기능이 없는 Windows에서는 창을 꺼내지 않고 승인을 받는다', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final controller = await AppController.start(android: false);
    controller.approvalHandler = (_) async => true;

    expect(await api.requestApproval(_request), isTrue);
    expect(windowShown, isFalse);
  });
}
