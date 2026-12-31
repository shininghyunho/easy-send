import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_send_app/main.dart';
import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/theme.dart';
import 'package:easy_send_app/src/widgets/glass.dart';
import 'package:easy_send_app/src/widgets/tickets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

/// Rust 노드 대역. 받는 중 이벤트와 승인 요청·끝남은 테스트가 직접 보낸다.
class _FakeRustApi implements RustLibApi {
  final receiving = StreamController<ReceiveProgress?>.broadcast();
  final approvalEnded = StreamController<int>.broadcast();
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
  Future<void> crateApiEasySendNodeStop() async {}

  @override
  Stream<List<DeviceSnapshot>> crateApiEasySendNodeDeviceEvents() =>
      const Stream.empty();

  @override
  Stream<SavedFileEvent> crateApiEasySendNodeSavedEvents() =>
      const Stream.empty();

  @override
  Stream<int> crateApiEasySendNodeApprovalEndedEvents() => approvalEnded.stream;

  @override
  Stream<ReceiveProgress?> crateApiEasySendNodeReceiveEvents() =>
      receiving.stream;

  @override
  Future<List<TrustedDeviceView>> crateApiEasySendTrustList() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ReceiveProgress _progress(int received,
        {String alias = 'galaxy', int total = 1000, bool done = false}) =>
    ReceiveProgress(
      fromAlias: alias,
      fromDeviceType: 'mobile',
      fileIndex: 3,
      fileCount: 5,
      fileName: 'trip.mp4',
      receivedBytes: received,
      totalBytes: total,
      done: done,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _FakeRustApi();
  late Directory dir;
  late AppController controller;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('es-receiving');
    File('${dir.path}/settings.json').writeAsStringSync(
        jsonEncode({'alias': 'my-mac', 'saveDirPath': dir.path}));
    PathProviderPlatform.instance = _Paths(dir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('easy_send/share'), (_) async => <String>[]);
    controller = await AppController.start();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pumpApp(WidgetTester tester,
      {Size size = const Size(800, 600), double textScale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [appControllerProvider.overrideWithValue(controller)],
      child: MaterialApp(theme: buildTheme(), home: const HomeScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> receive(WidgetTester tester, ReceiveProgress? progress) async {
    api.receiving.add(progress);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('승인 대기 중에 상대가 사라지면 승인 창이 닫힌다', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [appControllerProvider.overrideWithValue(controller)],
      child: const EasySendApp(),
    ));
    await tester.pumpAndSettle();
    final answer = api.requestApproval(const ApprovalRequest(
      id: 7,
      senderAlias: 'galaxy',
      senderFingerprint: 'fedcba9876543210',
      isNewDevice: false,
      files: [FileItem(id: 'f1', name: 'a.txt', size: 1)],
    ));
    await tester.pumpAndSettle();
    expect(find.text('galaxy의 전송 요청'), findsOneWidget);

    api.approvalEnded.add(7);
    // controller는 setUp에서 만들어 pump만으로는 이벤트를 받지 못한다
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('galaxy의 전송 요청'), findsNothing);
    expect(await answer, isFalse);
  });

  testWidgets('받는 동안 진행률을 보여주고, 취소되거나 끊기면 대기로 돌아간다', (tester) async {
    await pumpApp(tester);
    expect(find.text('수신 대기 중'), findsOneWidget);

    for (final (received, percent) in [(0, '0%'), (635, '63%'), (1000, '100%')]) {
      await receive(tester, _progress(received));
      expect(find.text(percent), findsOneWidget);
      expect(find.text('$received B / 1000 B'), findsOneWidget);
      expect(tester.widget<FlightPath>(find.byType(FlightPath)).progress,
          received / 1000);
    }
    expect(find.text('galaxy'), findsOneWidget);
    expect(find.text('trip.mp4'), findsOneWidget);
    expect(find.text('받는 중 (4/5)'), findsOneWidget);
    expect(find.text('수신 대기 중'), findsNothing);

    // Rust는 취소와 연결 끊김을 null로 알린다
    await receive(tester, null);
    expect(find.text('수신 대기 중'), findsOneWidget);
    expect(find.text('100%'), findsNothing);
  });

  // 작은 파일은 받는 중 이벤트 없이 완료만 올 수 있다. 빈 파일은 전체 크기가 0이다
  for (final (name, before, total) in [
    ('받는 중 이벤트가 온 뒤', _progress(500), 1000),
    ('완료 이벤트만 와도', null, 1000),
    ('빈 파일이어도', null, 0),
  ]) {
    testWidgets('$name 다 받으면 비행기가 도착점으로 가고 5초 뒤 대기로 돌아간다', (tester) async {
      // 타이머가 테스트의 가짜 시간을 따르도록 여기서 만든다
      controller = await AppController.start();
      await pumpApp(tester);
      double planeRight() => tester.getRect(find.byIcon(Icons.flight)).right;
      double pathRight() => tester.getRect(find.byType(FlightPath)).right;
      if (before != null) await receive(tester, before);

      api.receiving.add(_progress(total, total: total, done: true));
      await tester.pump();
      await tester.pump();
      expect(find.text('받기 완료'), findsOneWidget);
      expect(find.text('파일 5개 · $total B'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      expect(planeRight(), lessThan(pathRight() - 1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(planeRight(), moreOrLessEquals(pathRight()));

      await tester.pump(const Duration(milliseconds: 4699));
      expect(find.text('받기 완료'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('수신 대기 중'), findsOneWidget);
    });
  }

  testWidgets('완료 표시 중에 새로 받기 시작하면 이전 타이머가 진행률을 지우지 않는다',
      (tester) async {
    // 타이머가 테스트의 가짜 시간을 따르도록 여기서 만든다
    controller = await AppController.start();
    await pumpApp(tester);
    await receive(tester, _progress(1000, done: true));
    await receive(tester, _progress(500));
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('50%'), findsOneWidget);
  });

  testWidgets('완료만 와도 받기 탭으로 이동하고, 받는 중에 옮긴 탭은 완료돼도 그대로 둔다',
      (tester) async {
    int selectedTab() =>
        tester.widget<GlassNavBar>(find.byType(GlassNavBar)).selectedIndex;
    Future<void> openSendTab() async {
      await tester.tap(find.text('보내기').last);
      await tester.pumpAndSettle();
      expect(selectedTab(), 1);
    }

    await pumpApp(tester);
    await openSendTab();
    await receive(tester, _progress(1000, done: true));
    expect(selectedTab(), 0);

    await openSendTab();
    await receive(tester, _progress(0));
    expect(selectedTab(), 0);

    await openSendTab();
    await receive(tester, _progress(1000, done: true));
    expect(selectedTab(), 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('받기 시작하면 받기 탭으로 이동하고, 받는 중에 옮긴 탭은 그대로 둔다', (tester) async {
    int selectedTab() =>
        tester.widget<GlassNavBar>(find.byType(GlassNavBar)).selectedIndex;
    await pumpApp(tester);

    for (final (tab, index) in [('보내기', 1), ('설정', 2)]) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      expect(selectedTab(), index);

      await receive(tester, _progress(0));
      expect(selectedTab(), 0);

      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      await receive(tester, _progress(500));
      expect(selectedTab(), index);

      await receive(tester, null);
      expect(selectedTab(), index);
    }
  });

  test('받는 중에 설정을 바꿔 노드가 다시 시작되면 대기로 돌아간다', () async {
    api.receiving.add(_progress(500));
    await pumpEventQueue();
    expect(controller.receiving.value?.receivedBytes, 500);

    await controller.applySettings(controller.settings.withAlias('new'));
    expect(controller.receiving.value, isNull);
  });

  testWidgets('좁으면 목록이 티켓 아래에, 넓으면 오른쪽에 있다', (tester) async {
    await pumpApp(tester, size: const Size(390, 844));
    await tester.tap(find.text('보내기'));
    await tester.pumpAndSettle();
    Rect ticket() => tester.getRect(find.byType(DeviceTicket));
    Offset list() => tester.getCenter(find.text('기기'));
    expect(list().dy, greaterThan(ticket().bottom));

    for (final size in const [Size(800, 600), Size(1280, 772)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(list().dx, greaterThan(ticket().right));
      // 탭 막대는 창 크기와 상관없이 맨 아래 가운데에 있고 티켓을 가리지 않는다
      final bar = tester.getRect(find.descendant(
          of: find.byType(GlassNavBar), matching: find.byType(Glass)));
      expect(bar.center.dx, moreOrLessEquals(size.width / 2));
      expect(bar.bottom, size.height - 16);
      expect(ticket().bottom, lessThan(bar.top));
    }
  });

  testWidgets('탭 막대는 폰의 시스템 버튼 영역에 붙지 않는다', (tester) async {
    tester.view.padding = const FakeViewPadding(bottom: 48);
    await pumpApp(tester, size: const Size(390, 844));
    final bar = tester.getRect(find.descendant(
        of: find.byType(GlassNavBar), matching: find.byType(Glass)));
    expect(bar.bottom, 844 - 48 - 16);
  });

  // 넘치는 글자가 있으면 Flutter가 예외를 던져 테스트가 실패한다
  for (final (size, scale) in const [
    (Size(320, 640), 1.0),
    (Size(390, 844), 2.0),
    (Size(844, 390), 1.0),
    (Size(720, 560), 1.0),
  ]) {
    testWidgets('$size, 글자 $scale배에서도 화면이 넘치지 않는다', (tester) async {
      await pumpApp(tester, size: size, textScale: scale);
      for (final tab in ['보내기', '설정', '받기']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
      }
      await receive(tester, _progress(1000, alias: '몽글몽글한 사막여우'));
      expect(find.text('100%'), findsOneWidget);
    });
  }

  testWidgets('글자와 배경의 명암비가 4.5:1 이상이다', (tester) async {
    await pumpApp(tester, size: const Size(390, 844));
    for (final tab in ['받기', '보내기', '설정']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
    }
    await tester.tap(find.text('받기').last);
    await receive(tester, _progress(500));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });
}
