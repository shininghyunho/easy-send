import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/rust/frb_generated.dart';
import 'package:easy_send_app/src/tabs/receive_tab.dart';
import 'package:easy_send_app/src/widgets/tickets.dart';
import 'package:flutter/material.dart';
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

/// Rust 노드 대역. 파일을 받았다는 이벤트만 테스트가 직접 보낸다.
class _FakeRustApi implements RustLibApi {
  final saved = StreamController<SavedFileEvent>.broadcast();

  @override
  Future<NodeStatus> crateApiEasySendNodeStart({
    required NodeConfig config,
    required FutureOr<bool> Function(ApprovalRequest) onApproval,
  }) async =>
      const NodeStatus(port: 53318, fingerprint: 'abcdef0123456789');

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _FakeRustApi();
  late Directory dir;

  setUpAll(() => RustLib.initMock(api: api));
  tearDownAll(RustLib.dispose);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('es-received');
    File('${dir.path}/settings.json').writeAsStringSync(
        jsonEncode({'alias': 'me', 'saveDirPath': dir.path}));
    PathProviderPlatform.instance = _Paths(dir.path);
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  /// [names]를 순서대로 받은 뒤의 받기 탭을 띄운다. 목록은 최신순이다.
  Future<void> pumpReceived(WidgetTester tester, List<String> names) async {
    final controller = (await tester.runAsync(() async {
      final controller = await AppController.start();
      for (final name in names) {
        final file = File('${dir.path}${Platform.pathSeparator}$name')
          ..writeAsStringSync(name);
        api.saved.add(SavedFileEvent(path: file.path, fromAlias: 'peer'));
      }
      await pumpEventQueue();
      return controller;
    }))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [appControllerProvider.overrideWithValue(controller)],
      child: const MaterialApp(home: Scaffold(body: ReceiveTab())),
    ));
  }

  List<String> shownNames(WidgetTester tester) => tester
      .widgetList<ListTicket>(find.byType(ListTicket))
      .map((ticket) => ticket.title)
      .toList();

  Future<void> removeAt(WidgetTester tester, int index) async {
    final button = find.descendant(
      of: find.byType(ListTicket).at(index),
      matching: find.byTooltip('목록에서 지우기'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
  }

  String folderName() => dir.path.split(Platform.pathSeparator).last;

  testWidgets('티켓과 받은 파일에는 전체 경로 대신 폴더 이름만 보인다', (tester) async {
    await pumpReceived(tester, ['a.txt']);

    expect(find.text(folderName()), findsNWidgets(2));
  });

  testWidgets('X를 누른 항목만 목록에서 사라지고 파일은 남는다', (tester) async {
    await pumpReceived(tester, ['a.txt', 'b.txt', 'c.txt']);
    expect(shownNames(tester), ['c.txt', 'b.txt', 'a.txt']);

    await removeAt(tester, 1);

    expect(shownNames(tester), ['c.txt', 'a.txt']);
    expect(File('${dir.path}/b.txt').readAsStringSync(), 'b.txt');
  });

  testWidgets('같은 경로로 두 번 받았어도 누른 항목 하나만 사라진다', (tester) async {
    await pumpReceived(tester, ['a.txt', 'b.txt', 'a.txt']);

    await removeAt(tester, 2);

    expect(shownNames(tester), ['a.txt', 'b.txt']);
  });

  testWidgets('마지막 항목을 지우면 받은 파일 제목도 사라진다', (tester) async {
    await pumpReceived(tester, ['a.txt']);
    expect(find.text('받은 파일'), findsOneWidget);

    await removeAt(tester, 0);

    expect(find.text('받은 파일'), findsNothing);
    expect(File('${dir.path}/a.txt').existsSync(), isTrue);
  });

  testWidgets('macOS의 폴더 버튼은 X 버튼 왼쪽에 그대로 있다', (tester) async {
    await pumpReceived(tester, ['a.txt']);

    expect(
      tester.getCenter(find.byTooltip('Finder에서 표시')).dx,
      lessThan(tester.getCenter(find.byTooltip('목록에서 지우기')).dx),
    );
  }, skip: !Platform.isMacOS);

  testWidgets('Windows의 폴더 버튼은 X 버튼 왼쪽에 있다', (tester) async {
    await pumpReceived(tester, ['a.txt']);

    expect(
      tester.getCenter(find.byTooltip('탐색기에서 표시')).dx,
      lessThan(tester.getCenter(find.byTooltip('목록에서 지우기')).dx),
    );
  }, skip: !Platform.isWindows);

  /// 열린 탐색기 창에서 선택된 파일의 경로. 읽은 창은 닫는다.
  Future<String> selectedInExplorer() async {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      r'(New-Object -ComObject Shell.Application).Windows() | ForEach-Object '
          r'{ $selected = $_.Document.SelectedItems() | ForEach-Object { $_.Path }; '
          r'if ($selected) { $selected; $_.Quit() } }',
    ]);
    return (result.stdout as String).trim();
  }

  for (final name in ['a.txt', 'a b.txt', '1,000.txt', '1,000 b.txt']) {
    testWidgets('Windows의 폴더 버튼은 탐색기에서 $name을 선택한다', (tester) async {
      await pumpReceived(tester, [name]);

      final selected = await tester.runAsync(() async {
        var selected = '';
        // CI에서는 새 폴더를 처음 열 때 폴더만 열리고 선택이 빠져서, 다시 눌러 확인한다
        for (var i = 0; i < 5 && selected.isEmpty; i++) {
          await tester.tap(find.byTooltip('탐색기에서 표시'));
          await Future<void>.delayed(const Duration(seconds: 4));
          selected = await selectedInExplorer();
        }
        return selected;
      });

      expect(selected, endsWith('${folderName()}\\$name'));
    }, skip: !Platform.isWindows);
  }
}
