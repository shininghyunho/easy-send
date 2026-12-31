import 'dart:io';

import 'package:easy_send_app/main.dart';
import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/send_controller.dart';
import 'package:easy_send_app/src/widgets/tickets.dart';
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

/// 실제 AppController는 Rust 노드가 있어야 만들 수 있어 화면이 읽는 값만 채운다.
class _FakeAppController extends ChangeNotifier implements AppController {
  bool trustedAlready = true;
  @override
  final isAndroid = false;
  @override
  final deviceType = 'desktop';
  @override
  final receiving = ValueNotifier<ReceiveProgress?>(null);
  @override
  final settings = const AppSettings(alias: 'me', saveDirPath: '/tmp');
  @override
  final port = 53319;
  @override
  final fingerprint = 'fedcba9876543210fedcba9876543210';
  @override
  final devices = const Stream<List<DeviceSnapshot>>.empty();
  @override
  final currentDevices = const [_device];
  @override
  final manualDevices = <DeviceSnapshot>[];
  @override
  final recentReceived = <File>[];
  @override
  final trusted = const <TrustedDeviceView>[];
  @override
  final saveFolderLabel = '/tmp';
  @override
  final saveFolderUnavailable = false;
  @override
  Future<bool> isTrusted(String fingerprint) async => trustedAlready;
  @override
  Future<void> addTrusted(String fingerprint, String alias) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSendController extends SendController {
  final sent = <(String, List<String>)>[];

  @override
  Future<void> send(DeviceSnapshot target, List<File> files) async =>
      sent.add((target.alias, files.map((f) => f.path).toList()));

  void startTransfer() => state = const SendProgress(
        targetAlias: 'my-mac',
        targetDeviceType: 'desktop',
        fileCount: 1,
        fileIndex: 0,
        currentFileName: 'a.txt',
        sentBytes: 0,
        totalBytes: 10,
        phase: SendPhase.uploading,
      );
}

void main() {
  late _FakeAppController app;
  late _FakeSendController sender;
  late Directory dir;
  late String file;

  final desktop = TargetPlatformVariant(
      {TargetPlatform.macOS, TargetPlatform.windows});

  setUp(() {
    dir = Directory.systemTemp.createTempSync('drop');
    file = (File('${dir.path}/a.txt')..writeAsStringSync('a')).path;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpSendTab(WidgetTester tester) async {
    // Windows의 desktop_drop은 좌표를 픽셀 비율로 나누므로 1로 고정한다
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app = _FakeAppController();
    sender = _FakeSendController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appControllerProvider.overrideWithValue(app),
        sendControllerProvider.overrideWith(() => sender),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.tap(find.text('보내기').last);
    await tester.pumpAndSettle();
  }

  /// OS에서 끌어오는 것처럼 플러그인 채널에 이벤트를 보낸다.
  Future<void> native(
      WidgetTester tester, String method, Object? arguments) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'desktop_drop',
      const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, arguments)),
      (_) {},
    );
    await tester.pump();
  }

  Offset ticketCenter(WidgetTester tester) =>
      tester.getCenter(find.byType(ListTicket, skipOffstage: false));

  Future<void> drop(
      WidgetTester tester, List<String> paths, Offset position) async {
    await native(tester, 'entered', [position.dx, position.dy]);
    await native(tester, 'performOperation_macos', [
      for (final path in paths)
        {
          'path': path,
          'isDirectory': FileSystemEntity.isDirectorySync(path),
        },
    ]);
    await tester.pumpAndSettle();
  }

  testWidgets('기기에 놓으면 그 기기로 바로 보낸다', (tester) async {
    await pumpSendTab(tester);

    await drop(tester, [file], ticketCenter(tester));

    expect(sender.sent, hasLength(1));
    expect(sender.sent.single.$1, 'my-mac');
    expect(sender.sent.single.$2, [file]);
  }, variant: desktop);

  testWidgets('끌고 있는 파일이 올라가 있는 동안에만 기기를 표시한다', (tester) async {
    await pumpSendTab(tester);
    bool highlighted() =>
        tester.widget<ListTicket>(find.byType(ListTicket)).highlighted;
    final center = ticketCenter(tester);

    await native(tester, 'entered', [center.dx, center.dy]);
    expect(highlighted(), isTrue);

    await native(tester, 'updated', [center.dx, 5.0]);
    expect(highlighted(), isFalse);
    await native(tester, 'exited', null);
  }, variant: desktop);

  testWidgets('기기 밖에 놓으면 보내지 않는다', (tester) async {
    await pumpSendTab(tester);

    await drop(tester, [file], const Offset(400, 5));

    expect(sender.sent, isEmpty);
  }, variant: desktop);

  testWidgets('다른 탭에서 놓으면 보내지 않는다', (tester) async {
    await pumpSendTab(tester);
    final center = ticketCenter(tester);
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();

    await drop(tester, [file], center);

    expect(sender.sent, isEmpty);
  }, variant: desktop);

  testWidgets('폴더는 빼고 파일만 보낸다', (tester) async {
    await pumpSendTab(tester);

    await drop(tester, [dir.path, file], ticketCenter(tester));

    expect(sender.sent.single.$2, [file]);
    expect(find.text('폴더는 보낼 수 없습니다'), findsOneWidget);
  }, variant: desktop);

  testWidgets('폴더만 놓으면 보내지 않고 파일 선택 창도 열지 않는다', (tester) async {
    await pumpSendTab(tester);

    await drop(tester, [dir.path], ticketCenter(tester));

    expect(sender.sent, isEmpty);
    expect(find.text('폴더는 보낼 수 없습니다'), findsOneWidget);
  }, variant: desktop);

  testWidgets('전송 중에 놓으면 안내만 한다', (tester) async {
    await pumpSendTab(tester);
    sender.startTransfer();
    await tester.pump();

    await drop(tester, [file], ticketCenter(tester));

    expect(sender.sent, isEmpty);
    expect(find.text('전송이 이미 진행 중입니다'), findsOneWidget);
  }, variant: desktop);

  testWidgets('처음 보내는 기기는 신뢰를 확인하고, 확인 창 뒤에 놓은 파일은 무시한다',
      (tester) async {
    await pumpSendTab(tester);
    app.trustedAlready = false;
    final center = ticketCenter(tester);

    await drop(tester, [file], center);
    expect(find.text('새 기기'), findsOneWidget);
    expect(sender.sent, isEmpty);

    await drop(tester, [file], center);
    expect(find.text('새 기기'), findsOneWidget);

    await tester.tap(find.text('신뢰'));
    await tester.pumpAndSettle();
    expect(sender.sent, hasLength(1));
  }, variant: desktop);

  testWidgets('Android에서는 끌어다 놓기를 받지 않는다', (tester) async {
    await pumpSendTab(tester);

    await drop(tester, [file], ticketCenter(tester));

    expect(sender.sent, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
