import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/format.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/tabs/receive_tab.dart';
import 'package:easy_send_app/src/tabs/settings_tab.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  Future<String?> getDownloadsPath() async => '$dir/Downloads';
}

/// Rust 노드 대역. 파일을 받았다는 이벤트만 테스트가 직접 보낸다.
class _FakeRustApi implements RustLibApi {
  final saved = StreamController<SavedFileEvent>.broadcast();
  String? saveDir;

  @override
  Future<NodeStatus> crateApiEasySendNodeStart({
    required NodeConfig config,
    required FutureOr<bool> Function(ApprovalRequest) onApproval,
  }) async {
    saveDir = config.saveDir;
    return const NodeStatus(port: 53318, fingerprint: 'abcdef0123456789');
  }

  @override
  Future<void> crateApiEasySendNodeStop() async {}

  @override
  Stream<List<DeviceSnapshot>> crateApiEasySendNodeDeviceEvents() =>
      const Stream.empty();

  @override
  Stream<int> crateApiEasySendNodeApprovalEndedEvents() => const Stream.empty();

  @override
  Stream<ReceiveProgress?> crateApiEasySendNodeReceiveEvents() =>
      const Stream.empty();

  @override
  Stream<SavedFileEvent> crateApiEasySendNodeSavedEvents() => saved.stream;

  @override
  Future<List<TrustedDeviceView>> crateApiEasySendTrustList() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.path);
  final String? path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async =>
      path;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized()
      .defaultBinaryMessenger;
  const native = MethodChannel('easy_send/native');
  const folder = {'uri': 'content://tree/photos', 'name': '사진'};
  final api = _FakeRustApi();
  late Directory base;
  late Directory downloads;
  late Map<String, Object? Function(Map<Object?, Object?>? args)> handlers;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    base = Directory.systemTemp.createTempSync('es-folder');
    downloads = Directory('${base.path}/Downloads')..createSync();
    PathProviderPlatform.instance = _Paths(base.path);
    handlers = {
      'acquireMulticastLock': (_) => null,
      'pickFolder': (_) => folder,
      'saveToDownloads': (_) => 'a (1).txt',
      'saveToFolder': (_) => 'a (2).txt',
      'startTransferService': (_) => null,
      'stopTransferService': (_) => null,
    };
    messenger.setMockMethodCallHandler(
        native,
        (call) async => handlers[call.method]!(
            call.arguments as Map<Object?, Object?>?));
  });

  // 서비스를 끄는 호출은 테스트가 끝난 뒤에 올 수 있어 native 대역을 남겨 둔다
  tearDown(() => base.deleteSync(recursive: true));

  Never fail(String code) => throw PlatformException(code: code);

  File settingsFile() => File('${base.path}/settings.json');

  Map<String, dynamic> savedSettings() =>
      jsonDecode(settingsFile().readAsStringSync()) as Map<String, dynamic>;

  void writeSettings(Map<String, Object> extra) =>
      settingsFile().writeAsStringSync(jsonEncode(
          {'alias': 'me', 'saveDirPath': downloads.path, ...extra}));

  Future<List<String>> receive(AppController controller) async {
    api.saved.add(SavedFileEvent(
        path: '${base.path}/inbox/a.txt', fromAlias: 'peer'));
    await pumpEventQueue();
    return controller.recentReceived.map((f) => f.path).toList();
  }

  group('Android', () {
    Future<AppController> start() => AppController.start(android: true);

    test('폴더를 고르지 않으면 Downloads에 저장한다', () async {
      final controller = await start();

      expect(controller.saveFolderLabel, 'Downloads');
      expect(await receive(controller),
          ['/storage/emulated/0/Download/a (1).txt']);
      expect(controller.saveFolderUnavailable, isFalse);
    });

    test('고른 폴더는 앱을 다시 켜도 남고, 받은 파일을 그 폴더로 옮긴다', () async {
      final first = await start();
      await first.applySettings((await first.pickSaveFolder())!);
      Map<Object?, Object?>? sent;
      handlers['saveToFolder'] = (args) {
        sent = args;
        return 'a (2).txt';
      };
      handlers['saveToDownloads'] = (_) => fail('부르면 안 됨');

      final second = await start();

      expect(second.saveFolderLabel, '사진');
      expect(await receive(second), ['사진/a (2).txt']);
      expect(sent, {
        'path': '${base.path}/inbox/a.txt',
        'uri': 'content://tree/photos',
      });
    });

    test('이름을 바꿔도 고른 폴더는 그대로다', () async {
      writeSettings({'androidFolder': folder});
      final controller = await start();

      await controller.applySettings(controller.settings.withAlias('new'));

      expect(savedSettings()['alias'], 'new');
      expect(savedSettings()['androidFolder'], folder);
    });

    test('폴더 선택을 취소하면 null이다', () async {
      handlers['pickFolder'] = (_) => null;

      expect(await (await start()).pickSaveFolder(), isNull);
    });

    test('고른 폴더에 쓸 수 없으면 Downloads에 저장하고, 다시 쓸 수 있으면 안내를 거둔다',
        () async {
      writeSettings({'androidFolder': folder});
      final controller = await start();
      handlers['saveToFolder'] = (_) => fail('save_failed');

      expect(await receive(controller),
          ['/storage/emulated/0/Download/a (1).txt']);
      expect(controller.saveFolderUnavailable, isTrue);

      handlers['saveToFolder'] = (_) => 'b.txt';
      expect((await receive(controller)).first, '사진/b.txt');
      expect(controller.saveFolderUnavailable, isFalse);
    });

    test('Downloads에도 저장하지 못하면 앱 내부에 남은 원본을 보여준다', () async {
      writeSettings({'androidFolder': folder});
      final controller = await start();
      handlers['saveToFolder'] = (_) => fail('save_failed');
      handlers['saveToDownloads'] = (_) => fail('save_failed');

      expect(await receive(controller), ['${base.path}/inbox/a.txt']);
    });

    Future<void> pump(
        WidgetTester tester, AppController controller, Widget tab) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [appControllerProvider.overrideWithValue(controller)],
        child: MaterialApp(home: Scaffold(body: tab)),
      ));
    }

    // 설정 파일을 읽고 쓰는 실제 비동기 작업이 끝날 때까지 기다린다
    Future<void> tapAndWait(WidgetTester tester, String label) async {
      await tester.runAsync(() async {
        await tester.tap(find.text(label));
        await pumpEventQueue();
      });
      await tester.pump();
    }

    testWidgets('설정 탭에서 폴더를 바꾸고 Downloads로 되돌린다', (tester) async {
      final controller = (await tester.runAsync(start))!;
      await pump(tester, controller, const SettingsTab());
      expect(find.text('Downloads'), findsOneWidget);
      expect(find.text('Downloads로 되돌리기'), findsNothing);

      await tapAndWait(tester, '변경');
      expect(find.text('사진'), findsOneWidget);
      expect(find.text('저장 폴더를 변경했습니다'), findsOneWidget);
      expect(savedSettings()['androidFolder'], folder);

      await tapAndWait(tester, 'Downloads로 되돌리기');
      expect(find.text('Downloads'), findsOneWidget);
      expect(find.text('Downloads로 되돌리기'), findsNothing);
      expect(savedSettings().containsKey('androidFolder'), isFalse);
    });

    testWidgets('폴더 선택 화면을 열지 못하면 안내한다', (tester) async {
      handlers['pickFolder'] = (_) => fail('pick_failed');
      final controller = (await tester.runAsync(start))!;
      await pump(tester, controller, const SettingsTab());

      await tapAndWait(tester, '변경');

      expect(find.text('폴더를 선택하지 못했습니다'), findsOneWidget);
      expect(controller.saveFolderLabel, 'Downloads');
    });

    for (final (name, tab) in [
      ('받기', const ReceiveTab()),
      ('설정', const SettingsTab()),
    ]) {
      testWidgets('고른 폴더에 저장하지 못하면 $name 탭에서 안내한다', (tester) async {
        writeSettings({'androidFolder': folder});
        handlers['saveToFolder'] = (_) => fail('save_failed');
        final controller = (await tester.runAsync(start))!;
        await pump(tester, controller, tab);
        expect(find.textContaining('사진'), findsOneWidget);
        expect(find.text(saveFolderUnavailableMessage), findsNothing);

        await tester.runAsync(() => receive(controller));
        await tester.pump();

        expect(find.text(saveFolderUnavailableMessage), findsOneWidget);
      });
    }
  });

  group('Windows', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('북마크 없이 고른 폴더에 저장하고, 다시 켜도 그 폴더를 쓴다', () async {
      final picked = Directory('${base.path}/picked')..createSync();
      FilePicker.platform = _FakeFilePicker(picked.path);
      final first = await AppController.start(android: false);

      await first.applySettings((await first.pickSaveFolder())!);
      final second = await AppController.start(android: false);

      expect(api.saveDir, picked.path);
      expect(second.saveFolderLabel, picked.path);
      expect(second.saveFolderUnavailable, isFalse);
    });
  });

  group('macOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    Future<AppController> start() => AppController.start(android: false);

    test('고른 폴더의 북마크를 보관하고, 다시 켜면 북마크로 연 경로에 저장한다', () async {
      final picked = Directory('${base.path}/picked')..createSync();
      final moved = Directory('${base.path}/moved')..createSync();
      FilePicker.platform = _FakeFilePicker(picked.path);
      handlers['createFolderBookmark'] =
          (args) => 'bookmark of ${args!['path']}';
      handlers['openFolderBookmark'] = (args) =>
          args!['bookmark'] == 'bookmark of ${picked.path}'
              ? picked.path
              : fail('bookmark_failed');
      final first = await start();
      await first.applySettings((await first.pickSaveFolder())!);
      expect(api.saveDir, picked.path);

      handlers['openFolderBookmark'] = (_) => moved.path;
      final second = await start();

      expect(api.saveDir, moved.path);
      expect(second.saveFolderLabel, moved.path);
      expect(second.saveFolderUnavailable, isFalse);
      expect(moved.listSync(), isEmpty);
    });

    test('북마크를 열 수 없으면 Downloads에 저장하고, 고른 폴더 설정은 남긴다', () async {
      writeSettings({'saveDirPath': '/gone', 'saveDirBookmark': 'x'});
      handlers['openFolderBookmark'] = (_) => fail('bookmark_failed');

      final controller = await start();

      expect(api.saveDir, downloads.path);
      expect(controller.saveFolderLabel, downloads.path);
      expect(controller.saveFolderUnavailable, isTrue);
      expect(savedSettings()['saveDirPath'], '/gone');
    });

    test('북마크 없이 저장된 폴더에 쓸 수 없으면 Downloads에 저장한다', () async {
      // 파일 아래에는 폴더를 만들 수 없다
      final file = File('${base.path}/file')..createSync();
      writeSettings({'saveDirPath': '${file.path}/dir'});

      final controller = await start();

      expect(api.saveDir, downloads.path);
      expect(controller.saveFolderUnavailable, isTrue);
    });
  });
}
