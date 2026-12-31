import 'dart:async';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _device = DeviceSnapshot(
  alias: 'my-mac',
  deviceType: 'desktop',
  fingerprint: 'abcdef0123456789abcdef0123456789',
  ip: '192.168.0.2',
  port: 53319,
);

const _receiving = ReceiveProgress(
  fromAlias: 'my-mac',
  fromDeviceType: 'desktop',
  fileIndex: 0,
  fileCount: 1,
  fileName: 'a.txt',
  receivedBytes: 5,
  totalBytes: 10,
  done: false,
);

const _received = ReceiveProgress(
  fromAlias: 'my-mac',
  fromDeviceType: 'desktop',
  fileIndex: 0,
  fileCount: 1,
  fileName: 'a.txt',
  receivedBytes: 10,
  totalBytes: 10,
  done: true,
);

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

class _FakePicker extends FilePicker {
  @override
  Future<bool?> clearTemporaryFiles() async => true;
}

/// Rust 대역. 받기·저장·보내기 이벤트는 테스트가 직접 보낸다.
class _FakeRustApi implements RustLibApi {
  late StreamController<ReceiveProgress?> receiving;
  late StreamController<SavedFileEvent> saved;
  late StreamController<SendEvent> sending;

  @override
  Future<NodeStatus> crateApiEasySendNodeStart({
    required NodeConfig config,
    required FutureOr<bool> Function(ApprovalRequest) onApproval,
  }) async =>
      const NodeStatus(port: 53318, fingerprint: 'fedcba9876543210');

  @override
  Future<void> crateApiEasySendNodeStop() async {}

  @override
  Stream<List<DeviceSnapshot>> crateApiEasySendNodeDeviceEvents() =>
      const Stream.empty();

  @override
  Stream<int> crateApiEasySendNodeApprovalEndedEvents() => const Stream.empty();

  @override
  Stream<ReceiveProgress?> crateApiEasySendNodeReceiveEvents() =>
      receiving.stream;

  @override
  Stream<SavedFileEvent> crateApiEasySendNodeSavedEvents() => saved.stream;

  @override
  Future<List<TrustedDeviceView>> crateApiEasySendTrustList() async => const [];

  @override
  Stream<SendEvent> crateApiEasySendSendFiles({
    required SendTarget target,
    required List<String> paths,
  }) =>
      (sending = StreamController<SendEvent>()).stream;

  void send(SendPhase phase) => sending.add(SendEvent(
        phase: phase,
        fileIndex: 0,
        fileCount: 1,
        fileName: 'a.txt',
        sentBytes: 5,
        totalBytes: 10,
      ));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const native = MethodChannel('easy_send/native');
  final api = _FakeRustApi();
  late Directory base;
  late bool serviceRunning;
  late bool startRefused;
  late Completer<String> export;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    // 앞 테스트의 AppController가 이벤트를 받지 않게 스트림을 새로 만든다
    api.receiving = StreamController.broadcast();
    api.saved = StreamController.broadcast();
    base = Directory.systemTemp.createTempSync('es-background');
    PathProviderPlatform.instance = _Paths(base.path);
    FilePicker.platform = _FakePicker();
    serviceRunning = false;
    startRefused = false;
    export = Completer<String>();
    messenger.setMockMethodCallHandler(native, (call) async {
      switch (call.method) {
        case 'startTransferService':
          if (startRefused) throw PlatformException(code: 'start_failed');
          serviceRunning = true;
        case 'stopTransferService':
          serviceRunning = false;
        case 'saveToDownloads':
          return export.future;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    base.deleteSync(recursive: true);
  });

  /// 서비스를 끄기 전에 두는 여유 시간이 지날 때까지 기다린다.
  Future<void> settle() => Future<void>.delayed(
      transferServiceStopDelay + const Duration(milliseconds: 200));

  Future<void> receive(ReceiveProgress? progress) async {
    api.receiving.add(progress);
    await pumpEventQueue();
  }

  Future<ProviderContainer> startSending() async {
    final controller = await AppController.start(android: true);
    final container = ProviderContainer(
        overrides: [appControllerProvider.overrideWithValue(controller)]);
    addTearDown(container.dispose);
    await container
        .read(sendControllerProvider.notifier)
        .send(_device, [File('/tmp/a.txt')]);
    await pumpEventQueue();
    return container;
  }

  for (final (name, ended) in [('완료', _received), ('취소·끊김', null)]) {
    test('받는 동안만 서비스를 실행하고 $name이면 끈다', () async {
      await AppController.start(android: true);
      expect(serviceRunning, isFalse);

      await receive(_receiving);
      expect(serviceRunning, isTrue);

      await receive(ended);
      await settle();
      expect(serviceRunning, isFalse);
    });
  }

  test('받기가 끝난 뒤에도 저장 폴더로 옮기는 동안은 서비스를 유지한다', () async {
    final controller = await AppController.start(android: true);
    await receive(_receiving);
    // Rust는 받기가 끝난 것을 파일이 저장된 것보다 먼저 알린다
    await receive(_received);
    api.saved.add(
        SavedFileEvent(path: '${base.path}/inbox/a.txt', fromAlias: 'my-mac'));
    await settle();
    expect(serviceRunning, isTrue);

    export.complete('a.txt');
    await settle();
    expect(controller.recentReceived, hasLength(1));
    expect(serviceRunning, isFalse);
  });

  test('곧바로 다음 받기가 시작되면 서비스를 끄지 않는다', () async {
    await AppController.start(android: true);
    await receive(_receiving);
    await receive(null);
    await receive(_receiving);
    await settle();
    expect(serviceRunning, isTrue);
  });

  for (final phase in [SendPhase.done, SendPhase.failed, SendPhase.canceled]) {
    test('승인을 기다릴 때부터 서비스를 실행하고 ${phase.name}로 끝나면 끈다', () async {
      await startSending();
      expect(serviceRunning, isTrue);

      api.send(SendPhase.uploading);
      await settle();
      expect(serviceRunning, isTrue);

      api.send(phase);
      await settle();
      expect(serviceRunning, isFalse);
    });
  }

  test('보내는 중 오류가 나도 서비스를 끈다', () async {
    await startSending();
    expect(serviceRunning, isTrue);
    api.sending.addError(Exception('끊김'));
    await settle();
    expect(serviceRunning, isFalse);
  });

  test('보내기가 끝나도 받는 중이면 서비스를 유지한다', () async {
    await startSending();
    await receive(_receiving);
    api.send(SendPhase.done);
    await settle();
    expect(serviceRunning, isTrue);

    await receive(null);
    await settle();
    expect(serviceRunning, isFalse);
  });

  test('Android가 서비스 시작을 거부해도 받기는 계속된다', () async {
    startRefused = true;
    final controller = await AppController.start(android: true);
    await receive(_receiving);
    expect(controller.receiving.value, _receiving);
  });

  test('Android가 아니면 서비스를 실행하지 않는다', () async {
    await AppController.start(android: false);
    await receive(_receiving);
    expect(serviceRunning, isFalse);
  });
}
