import 'dart:async';
import 'dart:io';

import 'package:easy_send_app/main.dart';
import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/send_controller.dart';
import 'package:easy_send_app/src/widgets/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('easy_send/share');
const _device = DeviceSnapshot(
  alias: 'my-mac',
  deviceType: 'desktop',
  fingerprint: 'abcdef0123456789abcdef0123456789',
  ip: '192.168.0.2',
  port: 53319,
);

/// 실제 AppController는 Rust 노드가 있어야 만들 수 있어 화면이 읽는 값만 채운다.
class _FakeAppController extends ChangeNotifier implements AppController {
  @override
  final isAndroid = false;
  @override
  final deviceType = 'mobile';
  @override
  final receiving = ValueNotifier<ReceiveProgress?>(null);
  @override
  final settings = const AppSettings(alias: 'phone', saveDirPath: '/tmp');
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
  Future<bool> isTrusted(String fingerprint) async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSendController extends SendController {
  final sent = <(String, List<String>)>[];

  @override
  Future<void> send(DeviceSnapshot target, List<File> files) async =>
      sent.add((target.alias, files.map((f) => f.path).toList()));
}

void main() {
  late _FakeSendController sender;
  late Future<List<String>> Function() nativeFiles;

  Future<void> pumpHome(WidgetTester tester) async {
    sender = _FakeSendController();
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (_) => nativeFiles());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appControllerProvider.overrideWithValue(_FakeAppController()),
        sendControllerProvider.overrideWith(() => sender),
      ],
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> shareArrives(WidgetTester tester) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('sharedFilesArrived')),
        (_) {},
      );

  int selectedTab(WidgetTester tester) => tester
      .widget<GlassNavBar>(find.byType(GlassNavBar))
      .selectedIndex;

  testWidgets('공유 없이 열면 받기 탭이고 공유 카드가 없다', (tester) async {
    nativeFiles = () async => [];
    await pumpHome(tester);

    expect(selectedTab(tester), 0);
    expect(find.textContaining('공유한 파일', skipOffstage: false), findsNothing);
  });

  testWidgets('공유로 열면 보내기 탭에서 기기를 눌러 공유한 파일을 보낸다', (tester) async {
    nativeFiles = () async => ['/c/0/a.png', '/c/1/b.png'];
    await pumpHome(tester);

    expect(selectedTab(tester), 1);
    expect(find.text('공유한 파일 2개 — 보낼 기기를 선택하세요'), findsOneWidget);
    expect(find.text('a.png, b.png'), findsOneWidget);

    await tester.tap(find.text('my-mac'));
    await tester.pumpAndSettle();

    expect(sender.sent.single.$1, 'my-mac');
    expect(sender.sent.single.$2, ['/c/0/a.png', '/c/1/b.png']);
    expect(find.textContaining('공유한 파일'), findsNothing);
  });

  testWidgets('실행 중에 공유가 오면 준비되는 동안 보내지 못하고, 이후 새 파일을 보낸다',
      (tester) async {
    nativeFiles = () async => [];
    await pumpHome(tester);

    final copying = Completer<List<String>>();
    nativeFiles = () => copying.future;
    unawaited(shareArrives(tester));
    await tester.pumpAndSettle();

    expect(selectedTab(tester), 1);
    expect(find.text('공유한 파일을 준비하는 중…'), findsOneWidget);
    await tester.tap(find.text('my-mac'));
    await tester.pumpAndSettle();
    expect(sender.sent, isEmpty);

    copying.complete(['/c/0/new.png']);
    await tester.pumpAndSettle();
    await tester.tap(find.text('my-mac'));
    await tester.pumpAndSettle();
    expect(sender.sent.single.$2, ['/c/0/new.png']);
  });

  testWidgets('읽기에 실패하면 이유를 보여주고 닫을 수 있다', (tester) async {
    nativeFiles = () async => throw PlatformException(
        code: 'copy_failed', message: '공유한 파일을 읽을 수 없습니다');
    await pumpHome(tester);

    expect(selectedTab(tester), 1);
    expect(find.text('공유한 파일을 읽을 수 없습니다'), findsOneWidget);

    await tester.tap(find.byTooltip('공유 취소'));
    await tester.pumpAndSettle();
    expect(find.textContaining('공유한 파일'), findsNothing);
  });

  for (final previous in [<String>[], ['/c/0/old.png']]) {
    testWidgets('실행 중 공유 읽기에 실패하면 이유를 보여주고 이전 파일은 버린다 (이전 ${previous.length}개)',
        (tester) async {
      nativeFiles = () async => previous;
      await pumpHome(tester);

      nativeFiles = () async => throw PlatformException(
          code: 'copy_failed', message: '공유한 파일을 읽을 수 없습니다');
      unawaited(shareArrives(tester));
      await tester.pumpAndSettle();

      expect(find.text('공유한 파일을 읽을 수 없습니다'), findsOneWidget);
      final container =
          ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
      expect(container.read(sharedFilesProvider).value ?? [], isEmpty);
    });
  }
}
