import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:easy_send_app/main.dart';
import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/update/release.dart';
import 'package:easy_send_app/src/update/update_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const _native = MethodChannel('easy_send/native');
final _apkBytes = List.generate(200000, (i) => i % 251);

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getTemporaryPath() async => dir;
}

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
  final currentDevices = const <DeviceSnapshot>[];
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 화면 테스트용. 확인 결과를 정해 두고 미룬 버전을 기록한다.
class _FakeUpdateController extends UpdateController {
  _FakeUpdateController(this.proposal);
  final String? proposal;
  final dismissed = <String>[];
  var opens = 0;
  var runs = 0;

  @override
  Future<String?> checkOnOpen() async {
    opens++;
    return proposal;
  }

  @override
  Future<void> dismiss(String version) async => dismissed.add(version);

  @override
  Future<void> run() async => runs++;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('isNewer', () {
    for (final (candidate, current, expected) in [
      ('0.1.2', '0.1.1', true),
      ('0.10.0', '0.9.0', true),
      ('1.0.0', '1.0.0-beta', true),
      ('0.1.1', '0.1.1', false),
      ('0.1.0', '0.1.1', false),
      ('1.0.0-beta', '1.0.0', false),
    ]) {
      test('$candidate > $current → $expected',
          () => expect(isNewer(candidate, current), expected));
    }
  });

  group('Release.fromJson', () {
    Map<String, dynamic> json({String? digest = 'sha256:abc'}) => {
          'tag_name': 'v0.2.0',
          'assets': [
            {
              'name': 'easy-send-v0.2.0-macos.zip',
              'browser_download_url': 'https://example.com/a.zip',
              'digest': 'sha256:def',
            },
            {
              'name': 'easy-send-v0.2.0-android.apk',
              'browser_download_url': 'https://example.com/a.apk',
              'digest': digest,
            },
          ],
        };

    test('태그의 v를 떼고 확장자에 맞는 파일을 고른다', () {
      final release = Release.fromJson(json(), extension: '.apk');
      expect(release.version, '0.2.0');
      expect(release.url, Uri.parse('https://example.com/a.apk'));
      expect(release.sha256, 'abc');
    });

    test('맞는 파일이나 SHA-256 값이 없으면 실패한다', () {
      expect(() => Release.fromJson(json(), extension: '.exe'),
          throwsStateError);
      expect(() => Release.fromJson(json(digest: null), extension: '.apk'),
          throwsFormatException);
    });
  });

  // 실제 HTTP 서버와 파일로 확인한다
  group('UpdateController', () {
    late HttpServer server;
    late Uri latestUrl;
    late Directory dir;
    late ProviderContainer container;
    late String latest;
    late String digest;
    late int apiCalls;
    late int apkDownloads;
    late List<MethodCall> nativeCalls;

    UpdateController controller() =>
        container.read(updateControllerProvider.notifier);
    UpdateState state() => container.read(updateControllerProvider);
    File apk() => File('${dir.path}/update/update.apk');

    // 앱을 새로 켠 것처럼 메모리 상태를 비운다
    void restart({String current = '0.1.1'}) {
      container = ProviderContainer(overrides: [
        appVersionProvider.overrideWith((ref) => current),
        updateControllerProvider
            .overrideWith(() => UpdateController(latestUrl: latestUrl)),
      ]);
      addTearDown(container.dispose);
    }

    setUp(() async {
      HttpOverrides.global = null; // flutter_test는 모든 요청에 400을 돌려준다
      dir = Directory.systemTemp.createTempSync('update_test');
      PathProviderPlatform.instance = _Paths(dir.path);
      latest = '0.2.0';
      digest = '${sha256.convert(_apkBytes)}';
      apiCalls = 0;
      apkDownloads = 0;
      nativeCalls = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      latestUrl = Uri.parse('http://localhost:${server.port}/latest');
      server.listen((request) {
        final response = request.response;
        if (request.uri.path == '/latest') {
          apiCalls++;
          Map<String, String> asset(String name) => {
                'name': name,
                'browser_download_url':
                    'http://localhost:${server.port}/$name',
                'digest': 'sha256:$digest',
              };
          response.write(jsonEncode({
            'tag_name': 'v$latest',
            'assets': [asset('app-android.apk'), asset('app-macos.zip')],
          }));
        } else {
          apkDownloads++;
          response.contentLength = _apkBytes.length;
          response.add(_apkBytes);
        }
        response.close();
      });
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_native,
          (call) async {
        nativeCalls.add(call);
        return null;
      });
      restart();
    });

    tearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    test('Android: APK를 받아 설치 화면을 연다', () async {
      final percents = <int>[];
      container.listen(updateControllerProvider, (_, s) {
        if (s.step == UpdateStep.downloading) percents.add(s.percent);
      });
      await controller().run();

      expect(state().step, UpdateStep.ready);
      expect(apk().readAsBytesSync(), _apkBytes);
      expect(percents.last, 100);
      expect(nativeCalls.single.method, 'installApk');
      expect(nativeCalls.single.arguments, {'path': apk().path});
    });

    test('Android: 이미 받은 APK는 다시 받지 않고 설치 화면만 연다', () async {
      await controller().run();
      await controller().run();

      expect(apkDownloads, 1);
      expect(nativeCalls.length, 2);
    });

    test('Android: SHA-256이 다르면 파일을 버리고 설치하지 않는다', () async {
      digest = '0' * 64;
      await controller().run();

      expect(state().step, UpdateStep.failed);
      expect(state().error, '업데이트를 내려받지 못했습니다');
      expect(apk().parent.listSync(), isEmpty);
      expect(nativeCalls, isEmpty);
    });

    test('최신 버전이면 내려받지 않는다', () async {
      latest = '0.1.1';
      await controller().run();

      expect(state().step, UpdateStep.latest);
      expect(apkDownloads, 0);
    });

    test('서버에 연결할 수 없으면 오류를 알린다', () async {
      await server.close(force: true);
      await controller().run();

      expect(state().step, UpdateStep.failed);
      expect(state().error, contains('인터넷 연결'));
    });

    test('macOS: 설치 명령을 복사한다', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      String? copied;
      binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await controller().run();

      expect(state().step, UpdateStep.copied);
      expect(copied, contains('/app-macos.zip'));
      expect(copied, contains(digest));
      expect(nativeCalls, isEmpty);
    });

    test('Windows: 배포 파일이 없으므로 새 버전을 확인하지 않는다', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;

      expect(await controller().checkOnOpen(), isNull);
      expect(apiCalls, 0);
    });

    test('미루면 앱을 5번째로 열 때마다 다시 제안한다', () async {
      expect(await controller().checkOnOpen(), '0.2.0');
      for (var round = 0; round < 2; round++) {
        await controller().dismiss('0.2.0');
        final proposals = <String?>[];
        for (var i = 0; i < 5; i++) {
          restart();
          proposals.add(await controller().checkOnOpen());
        }
        expect(proposals, [null, null, null, null, '0.2.0']);
      }
    });

    test('미룬 것보다 새로운 버전이 나오면 바로 제안한다', () async {
      await controller().dismiss('0.2.0');
      latest = '0.2.1';
      expect(await controller().checkOnOpen(), '0.2.1');
    });

    test('확인에 실패하면 제안하지 않고, 연 횟수는 유지한다', () async {
      await controller().dismiss('0.2.0');
      for (var i = 0; i < 5; i++) {
        restart();
        latest = 'broken';
        expect(await controller().checkOnOpen(), isNull);
      }
      latest = '0.2.0';
      restart();
      expect(await controller().checkOnOpen(), '0.2.0');
    });

    test('1시간 안에 다시 열면 GitHub에 다시 묻지 않는다', () async {
      await controller().checkOnOpen();
      await controller().checkOnOpen();
      expect(apiCalls, 1);
    });

    test('업데이트를 마치면 받아 둔 APK를 지운다', () async {
      await controller().run();
      restart();
      await controller().checkOnOpen();
      expect(apk().existsSync(), isTrue, reason: '설치 전에는 남긴다');

      restart(current: '0.2.0');
      expect(await controller().checkOnOpen(), isNull);
      expect(apk().existsSync(), isFalse);
    });
  });

  // 명령을 실제로 실행하면 이 Mac에 설치된 앱이 바뀌므로 경로와 종료 명령만 바꿔 실행한다
  group('macInstallCommand', () {
    late Directory dir;
    late File installed;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('mac_install');
      final source = File('${dir.path}/new/easy_send_app.app/version')
        ..createSync(recursive: true)
        ..writeAsStringSync('new');
      installed = File('${dir.path}/Applications/easy_send_app.app/version')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      Process.runSync('ditto', [
        '-c', '-k', '--keepParent', source.parent.path, '${dir.path}/a.zip', //
      ]);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    ProcessResult install(String sha) {
      final command = macInstallCommand(Release(
              version: '0.2.0', url: Uri.file('${dir.path}/a.zip'), sha256: sha))
          .replaceAll('/Applications', '${dir.path}/Applications')
          .replaceAll('/tmp/easy-send.zip', '${dir.path}/download.zip')
          .replaceAll('pkill -x easy_send_app', 'false')
          .replaceAll('\nopen ', '\ntest -d ');
      return Process.runSync('zsh', ['-c', command]);
    }

    test('파일이 맞으면 앱을 교체한다', () {
      final sha =
          '${sha256.convert(File('${dir.path}/a.zip').readAsBytesSync())}';
      expect(install(sha).exitCode, 0);
      expect(installed.readAsStringSync(), 'new');
    });

    test('SHA-256이 다르면 기존 앱을 그대로 둔다', () {
      expect(install('0' * 64).exitCode, isNot(0));
      expect(installed.readAsStringSync(), 'old');
    });
  }, skip: !Platform.isMacOS);

  group('업데이트 화면', () {
    late _FakeUpdateController updater;

    Future<void> pumpHome(WidgetTester tester, {String? proposal}) async {
      updater = _FakeUpdateController(proposal);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          appControllerProvider.overrideWithValue(_FakeAppController()),
          sharedFilesProvider.overrideWithBuild((_, _) => []),
          appVersionProvider.overrideWith((ref) => '0.1.1'),
          updateControllerProvider.overrideWith(() => updater),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('새 버전이 있으면 제안하고, 나중에를 누르면 미룬다', (tester) async {
      await pumpHome(tester, proposal: '0.2.0');
      expect(find.textContaining('v0.2.0'), findsOneWidget);

      await tester.tap(find.text('나중에'));
      await tester.pumpAndSettle();
      expect(find.text('새 버전이 있습니다'), findsNothing);
      expect(updater.dismissed, ['0.2.0']);
    });

    testWidgets('새 버전이 없으면 창이 없고, 설정 탭에서 직접 확인할 수 있다', (tester) async {
      await pumpHome(tester);
      expect(find.text('새 버전이 있습니다'), findsNothing);

      await tester.tap(find.text('설정'));
      await tester.pumpAndSettle();
      expect(find.text('버전 0.1.1'), findsOneWidget);
      await tester.tap(find.text('업데이트'));
      expect(updater.runs, 1);
    });

    testWidgets('Windows의 설정 탭에는 버전만 있고 업데이트 버튼이 없다', (tester) async {
      await pumpHome(tester);
      await tester.tap(find.text('설정'));
      await tester.pumpAndSettle();

      expect(find.text('버전 0.1.1'), findsOneWidget);
      expect(find.text('업데이트'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('다른 앱에 있다가 돌아오면 다시 확인한다', (tester) async {
      await pumpHome(tester);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpAndSettle();
      expect(updater.opens, 2);
    });
  });
}
