import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/device_name.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/tabs/receive_tab.dart';
import 'package:easy_send_app/src/tabs/settings_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// 기본 구현의 getDownloadsPath는 macOS에서만 된다.
class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => dir;
}

/// Rust 노드 대역. 이벤트 스트림은 flutter_rust_bridge와 같은 async* 구조라
/// 구독을 취소해도 다음 이벤트가 오기 전에는 취소가 끝나지 않는다.
class _FakeRustApi implements RustLibApi {
  final started = <NodeConfig>[];
  String? failingAlias;
  // 노드를 다시 시작해도 같은 스트림을 쓴다 — 이전 구독이 남으면 중복으로 기록된다
  final _saved = StreamController<SavedFileEvent>.broadcast();

  void emitSaved(String path) =>
      _saved.add(SavedFileEvent(path: path, fromAlias: 'peer'));

  @override
  Future<NodeStatus> crateApiEasySendNodeStart({
    required NodeConfig config,
    required FutureOr<bool> Function(ApprovalRequest) onApproval,
  }) async {
    if (config.alias == failingAlias) throw Exception('노드 시작 실패');
    started.add(config);
    return const NodeStatus(port: 53318, fingerprint: 'abcdef0123456789');
  }

  @override
  Future<void> crateApiEasySendNodeStop() async {}

  @override
  Stream<List<DeviceSnapshot>> crateApiEasySendNodeDeviceEvents() =>
      _bridged(StreamController<List<DeviceSnapshot>>.broadcast().stream);

  @override
  Stream<int> crateApiEasySendNodeApprovalEndedEvents() => const Stream.empty();

  @override
  Stream<ReceiveProgress?> crateApiEasySendNodeReceiveEvents() =>
      const Stream.empty();

  @override
  Stream<SavedFileEvent> crateApiEasySendNodeSavedEvents() =>
      _bridged(_saved.stream);

  Stream<T> _bridged<T>(Stream<T> source) async* {
    await for (final event in source) {
      yield event;
    }
  }

  @override
  Future<List<TrustedDeviceView>> crateApiEasySendTrustList() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 화면이 읽는 값만 채우고, 적용 결과는 테스트가 직접 정한다.
class _FakeAppController extends ChangeNotifier implements AppController {
  @override
  final deviceType = 'mobile';
  @override
  final receiving = ValueNotifier<ReceiveProgress?>(null);
  @override
  AppSettings settings = const AppSettings(alias: 'old', saveDirPath: '/tmp');
  @override
  final trusted = const <TrustedDeviceView>[];
  @override
  final saveFolderLabel = '/tmp';
  @override
  final saveFolderUnavailable = false;
  @override
  final recentReceived = <File>[];
  @override
  final port = 53318;
  @override
  final fingerprint = 'abcdef0123456789';

  final applied = <String>[];
  Completer<void> result = Completer();

  @override
  Future<void> applySettings(AppSettings next) {
    applied.add(next.alias);
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppController.applySettings', () {
    final api = _FakeRustApi();
    late Directory baseDir;
    late AppController controller;

    setUpAll(() => RustLib.initMock(api: api));
    tearDownAll(RustLib.dispose);

    File settingsFile() => File('${baseDir.path}/settings.json');

    setUp(() async {
      baseDir = await Directory.systemTemp.createTemp('es-settings');
      settingsFile().writeAsStringSync(
          jsonEncode({'alias': 'old', 'saveDirPath': baseDir.path}));
      PathProviderPlatform.instance = _Paths(baseDir.path);
      api.started.clear();
      api.failingAlias = null;
      controller = await AppController.start();
    });

    tearDown(() {
      baseDir.deleteSync(recursive: true);
    });

    Future<void> apply(String alias) => controller
        .applySettings(controller.settings.withAlias(alias))
        .timeout(const Duration(seconds: 2));

    test('저장된 설정이 없으면 무작위 이름을 정하고, 다시 켜도 같은 이름을 쓴다', () async {
      settingsFile().deleteSync();

      final first = await AppController.start();
      final second = await AppController.start();

      final words = first.settings.alias.split(' ');
      expect(deviceNameAdjectives, contains(words.first));
      expect(deviceNameNouns, contains(words.last));
      expect(second.settings.alias, first.settings.alias);
    });

    test('이미 저장한 이름은 바꾸지 않는다', () {
      expect(controller.settings.alias, 'old');
      expect(jsonDecode(settingsFile().readAsStringSync())['alias'], 'old');
    });

    test('이벤트가 없어도 새 이름으로 노드를 다시 시작하고 끝난다', () async {
      await apply('new');

      expect(api.started.map((c) => c.alias), ['old', 'new']);
      expect(controller.settings.alias, 'new');
      expect(jsonDecode(settingsFile().readAsStringSync())['alias'], 'new');
    });

    test('여러 번 바꿔도 받은 파일은 한 번만 기록된다', () async {
      await apply('second');
      await apply('third');

      api.emitSaved('/tmp/a.txt');
      await pumpEventQueue();

      expect(controller.recentReceived.map((f) => f.path), ['/tmp/a.txt']);
    });

    test('새 설정으로 시작하지 못하면 이전 설정으로 되돌리고 오류를 알린다', () async {
      api.failingAlias = 'bad';

      await expectLater(apply('bad'), throwsA(isNot(isA<TimeoutException>())));

      expect(controller.settings.alias, 'old');
      expect(jsonDecode(settingsFile().readAsStringSync())['alias'], 'old');
      expect(api.started.map((c) => c.alias), ['old', 'old']);
      api.emitSaved('/tmp/b.txt');
      await pumpEventQueue();
      expect(controller.recentReceived.map((f) => f.path), ['/tmp/b.txt']);
    });
  });

  group('설정 탭의 기기 이름 적용', () {
    late _FakeAppController controller;

    Future<void> applyAlias(WidgetTester tester, String alias) async {
      controller = _FakeAppController();
      await tester.pumpWidget(ProviderScope(
        overrides: [appControllerProvider.overrideWithValue(controller)],
        child: const MaterialApp(home: Scaffold(body: SettingsTab())),
      ));
      await tester.enterText(find.byType(TextField).first, alias);
      await tester.tap(find.text('적용'));
      await tester.pump();
    }

    testWidgets('성공하면 안내한다', (tester) async {
      await applyAlias(tester, 'new');
      controller.result.complete();
      await tester.pump();

      expect(controller.applied, ['new']);
      expect(find.text('기기 이름을 적용했습니다'), findsOneWidget);
    });

    testWidgets('실패하면 안내하고 다시 시도할 수 있다', (tester) async {
      await applyAlias(tester, 'new');
      controller.result.completeError(Exception('실패'));
      await tester.pump();

      expect(find.text('설정을 적용하지 못했습니다'), findsOneWidget);
      controller.result = Completer();
      await tester.tap(find.text('적용'));
      expect(controller.applied, ['new', 'new']);
    });

    testWidgets('적용 중에는 다시 눌러도 겹쳐 실행되지 않는다', (tester) async {
      await applyAlias(tester, 'new');
      await tester.tap(find.text('적용'));

      expect(controller.applied, ['new']);
    });

    testWidgets('이름이 비어 있으면 안내하고 적용하지 않는다', (tester) async {
      await applyAlias(tester, '  ');

      expect(controller.applied, isEmpty);
      expect(find.text('기기 이름을 입력하세요'), findsOneWidget);
    });

    testWidgets('지금 이름과 같으면 안내하고 적용하지 않는다', (tester) async {
      await applyAlias(tester, 'old');

      expect(controller.applied, isEmpty);
      expect(find.text('지금 이름과 같습니다'), findsOneWidget);
    });

    testWidgets('무작위 이름 버튼은 입력칸만 채우고, 적용을 눌러야 바뀐다', (tester) async {
      await applyAlias(tester, 'old');
      await tester.tap(find.byTooltip('무작위 이름'));

      final name =
          tester.widget<TextField>(find.byType(TextField).first).controller!.text;
      expect(deviceNameAdjectives, contains(name.split(' ').first));
      expect(deviceNameNouns, contains(name.split(' ').last));
      expect(controller.applied, isEmpty);

      await tester.tap(find.text('적용'));
      expect(controller.applied, [name]);
    });
  });

  testWidgets('가장 긴 무작위 이름도 폭 320 화면의 받기 탭에서 한 줄로 보인다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    String longest(List<String> words) =>
        words.reduce((a, b) => b.length > a.length ? b : a);
    final name =
        '${longest(deviceNameAdjectives)} ${longest(deviceNameNouns)}';
    final controller = _FakeAppController()
      ..settings = AppSettings(alias: name, saveDirPath: '/tmp');

    await tester.pumpWidget(ProviderScope(
      overrides: [appControllerProvider.overrideWithValue(controller)],
      child: const MaterialApp(home: Scaffold(body: ReceiveTab())),
    ));

    final paragraph = tester.renderObject<RenderParagraph>(find.text(name));
    expect(paragraph.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(paragraph.constraints.maxWidth));
  });
}
