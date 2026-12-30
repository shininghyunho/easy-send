import 'dart:async';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/tabs/send_tab.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _device = DeviceSnapshot(
  alias: 'my-mac',
  deviceType: 'desktop',
  fingerprint: 'abcdef0123456789abcdef0123456789',
  ip: '192.168.0.2',
  port: 53319,
);

/// 전송 결과를 테스트가 직접 정하는 Rust 대역.
class _FakeRustApi implements RustLibApi {
  late StreamController<SendEvent> events;

  @override
  Stream<SendEvent> crateApiEasySendSendFiles({
    required SendTarget target,
    required List<String> paths,
  }) =>
      (events = StreamController<SendEvent>()).stream;

  void emit(SendPhase phase) => events.add(SendEvent(
        phase: phase,
        fileIndex: 0,
        fileCount: 1,
        fileName: 'a.png',
        sentBytes: 5,
        totalBytes: 10,
      ));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 실제 AppController는 Rust 노드가 있어야 만들 수 있어 화면이 읽는 값만 채운다.
class _FakeAppController extends ChangeNotifier implements AppController {
  _FakeAppController({required this.isAndroid, required this.trustsDevice});

  final bool trustsDevice;
  @override
  final bool isAndroid;
  @override
  final settings = const AppSettings(alias: 'phone', saveDirPath: '/tmp');
  @override
  final deviceType = 'mobile';
  @override
  final port = 53319;
  @override
  final fingerprint = 'fedcba9876543210';
  @override
  final devices = const Stream<List<DeviceSnapshot>>.empty();
  @override
  final currentDevices = const [_device];
  @override
  final manualDevices = <DeviceSnapshot>[];
  @override
  Future<bool> isTrusted(String fingerprint) async => trustsDevice;
  @override
  void setTransferring(Object owner, bool active) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 파일을 고르면 [copy]를 만들고, 정리를 요청받으면 지운다.
class _FakePicker extends FilePicker {
  _FakePicker(this.copy);

  final File copy;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    copy.writeAsStringSync('copy');
    return FilePickerResult(
        [PlatformFile(name: 'a.png', size: 4, path: copy.path)]);
  }

  @override
  Future<bool?> clearTemporaryFiles() async {
    copy.deleteSync();
    return true;
  }
}

void main() {
  final rust = _FakeRustApi();
  late File copy;

  setUpAll(() => RustLib.initMock(api: rust));

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('picked_copies_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    copy = File('${dir.path}/a.png');
    FilePicker.platform = _FakePicker(copy);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('easy_send/share'), (_) async => <String>[]);
  });

  Future<void> pickFile(WidgetTester tester,
      {bool isAndroid = true, bool trustsDevice = true}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appControllerProvider.overrideWithValue(_FakeAppController(
            isAndroid: isAndroid, trustsDevice: trustsDevice)),
      ],
      child: const MaterialApp(home: Scaffold(body: SendTab())),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('my-mac'));
    await tester.pumpAndSettle();
    expect(copy.existsSync(), isTrue);
  }

  for (final phase in [SendPhase.done, SendPhase.failed, SendPhase.canceled]) {
    testWidgets('Android에서 전송이 ${phase.name}로 끝나면 고른 파일의 복사본을 지운다',
        (tester) async {
      await pickFile(tester);
      rust.emit(SendPhase.uploading);
      await tester.pumpAndSettle();
      expect(copy.existsSync(), isTrue, reason: '보내는 중에는 남아 있어야 한다');

      rust.emit(phase);
      await tester.pumpAndSettle();
      expect(copy.existsSync(), isFalse);

      // 완료 카드를 닫는 타이머를 끝낸다
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('Android에서 전송 중 오류가 나도 복사본을 지운다', (tester) async {
    await pickFile(tester);
    rust.events.addError(Exception('끊김'));
    await tester.pumpAndSettle();
    expect(copy.existsSync(), isFalse);
  });

  testWidgets('Android에서 새 기기를 신뢰하지 않아 보내지 않으면 복사본을 지운다',
      (tester) async {
    await pickFile(tester, trustsDevice: false);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(copy.existsSync(), isFalse);
  });

  // 데스크톱은 원본 경로를 그대로 쓰므로 지우면 안 된다
  testWidgets('데스크톱에서는 고른 파일을 지우지 않는다', (tester) async {
    await pickFile(tester, isAndroid: false);
    rust.emit(SendPhase.done);
    await tester.pumpAndSettle();
    expect(copy.existsSync(), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });
}
