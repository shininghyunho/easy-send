import 'dart:async';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/tabs/send_tab.dart';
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

/// 전송 결과를 테스트가 직접 정하는 Rust 대역.
class _FakeRustApi implements RustLibApi {
  late StreamController<SendEvent> _events;

  @override
  Stream<SendEvent> crateApiEasySendSendFiles({
    required SendTarget target,
    required List<String> paths,
  }) =>
      (_events = StreamController<SendEvent>()).stream;

  void upload(int sentBytes) => _events.add(SendEvent(
        phase: SendPhase.uploading,
        fileIndex: 1,
        fileCount: 2,
        fileName: 'b.png',
        sentBytes: sentBytes,
        totalBytes: 1000,
      ));

  void finish(SendPhase phase) {
    _events.add(SendEvent(
      phase: phase,
      fileIndex: 0,
      fileCount: 1,
      fileName: 'a.png',
      sentBytes: 10,
      totalBytes: 10,
    ));
    unawaited(_events.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 실제 AppController는 Rust 노드가 있어야 만들 수 있어 화면이 읽는 값만 채운다.
class _FakeAppController extends ChangeNotifier implements AppController {
  @override
  final isAndroid = false;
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final rust = _FakeRustApi();
  setUpAll(() => RustLib.initMock(api: rust));

  // 응답이 없으면 공유 오류 카드가 떠서 X 버튼이 두 개가 되기도 한다
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('easy_send/share'), (_) async => <String>[]));

  Future<void> pumpSendTab(WidgetTester tester) => tester.pumpWidget(
        ProviderScope(
          overrides: [
            appControllerProvider.overrideWithValue(_FakeAppController()),
          ],
          child: const MaterialApp(home: Scaffold(body: SendTab())),
        ),
      );

  Future<void> sendAndFinish(WidgetTester tester, SendPhase phase) async {
    ProviderScope.containerOf(tester.element(find.byType(SendTab)))
        .read(sendControllerProvider.notifier)
        .send(_device, [File('/c/a.png')]);
    // 이전 전송의 구독 취소는 테스트의 가짜 시간 밖에서 끝난다
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('my-mac에서 승인하면 시작합니다'), findsOneWidget);
    rust.finish(phase);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('전송 완료 카드는 5초가 되면 사라진다', (tester) async {
    await pumpSendTab(tester);
    await sendAndFinish(tester, SendPhase.done);

    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text('전송 완료'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('전송 완료'), findsNothing);
  });

  for (final (phase, title) in [
    (SendPhase.failed, '전송 실패'),
    (SendPhase.canceled, '전송 취소됨'),
  ]) {
    testWidgets('$title 카드는 시간이 지나도 남아 있다', (tester) async {
      await pumpSendTab(tester);
      await sendAndFinish(tester, phase);

      await tester.pump(const Duration(minutes: 1));
      expect(find.text(title), findsOneWidget);
    });
  }

  testWidgets('보내는 중에는 진행률을, 실패하면 멈춘 자리를 보여준다', (tester) async {
    await pumpSendTab(tester);
    ProviderScope.containerOf(tester.element(find.byType(SendTab)))
        .read(sendControllerProvider.notifier)
        .send(_device, [File('/c/a.png'), File('/c/b.png')]);
    await tester.pump();

    rust.upload(639);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('63%'), findsOneWidget);
    expect(find.text('전송 중 (2/2)'), findsOneWidget);
    expect(find.text('b.png'), findsOneWidget);
    expect(find.text('639 B / 1000 B'), findsOneWidget);
    expect(find.text('취소'), findsOneWidget);

    rust.finish(SendPhase.failed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('2개 중 2번째 파일에서 멈춤'), findsOneWidget);
    expect(tester.widget<FlightPath>(find.byType(FlightPath)).progress, .639);
    expect(find.text('닫기'), findsOneWidget);
  });

  testWidgets('새 전송을 시작하면 이전 타이머가 새 완료 카드를 닫지 않는다', (tester) async {
    await pumpSendTab(tester);
    await sendAndFinish(tester, SendPhase.done);
    await tester.pump(const Duration(seconds: 3));
    await sendAndFinish(tester, SendPhase.done);

    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text('전송 완료'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('전송 완료'), findsNothing);
  });

  testWidgets('직접 닫은 뒤 새로 보내도 이전 타이머가 새 완료 카드를 닫지 않는다', (tester) async {
    await pumpSendTab(tester);
    await sendAndFinish(tester, SendPhase.done);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.text('닫기'));
    await tester.pump();
    expect(find.text('전송 완료'), findsNothing);
    await sendAndFinish(tester, SendPhase.done);

    await tester.pump(const Duration(milliseconds: 4999));
    expect(find.text('전송 완료'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('전송 완료'), findsNothing);
  });
}
