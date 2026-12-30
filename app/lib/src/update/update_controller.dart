import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'release.dart';

const _native = MethodChannel('easy_send/native');

/// 업데이트를 미루면 앱을 이만큼 열 때마다 다시 제안한다 (ADR-007).
const _opensPerProposal = 5;

/// GitHub의 비로그인 호출 한도는 IP당 시간당 60회다.
const _checkInterval = Duration(hours: 1);

final appVersionProvider = FutureProvider<String>(
    (ref) async => (await PackageInfo.fromPlatform()).version,
    retry: (_, _) => null);

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

/// 릴리스에 설치 파일을 올리는 플랫폼에서만 업데이트할 수 있다.
bool get canUpdate =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.macOS;

enum UpdateStep { idle, checking, latest, downloading, ready, copied, failed }

class UpdateState {
  const UpdateState(this.step, {this.percent = 0, this.error});

  final UpdateStep step;
  final int percent;
  final String? error;

  bool get busy =>
      step == UpdateStep.checking || step == UpdateStep.downloading;
}

/// 새 버전 확인부터 설치까지의 순서와 화면 상태.
/// Android는 APK를 받아 설치 화면을 열고, macOS는 설치 명령을 복사한다.
class UpdateController extends Notifier<UpdateState> {
  UpdateController({Uri? latestUrl})
      // releases/latest는 pre-release로 표시한 릴리스를 돌려주지 않는다
      : _latestUrl = latestUrl ??
            Uri.parse('https://api.github.com/repos/shininghyunho/easy-send/'
                'releases/latest');

  final Uri _latestUrl;
  String? _latestVersion;
  DateTime? _checkedAt;

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  @override
  UpdateState build() => const UpdateState(UpdateStep.idle);

  Future<Release> _fetchLatest() =>
      fetchRelease(_latestUrl, extension: _isAndroid ? '.apk' : '-macos.zip');

  // Android의 file_paths.xml이 이 폴더만 설치 화면에 넘길 수 있게 허용한다
  Future<File> _apkFile() async =>
      File('${(await getTemporaryDirectory()).path}/update/update.apk');

  Future<void> run() async {
    if (state.busy) return;
    state = const UpdateState(UpdateStep.checking);
    var error = '새 버전을 확인하지 못했습니다. 인터넷 연결을 확인하세요';
    try {
      final current = await ref.read(appVersionProvider.future);
      final release = await _fetchLatest();
      if (!isNewer(release.version, current)) {
        state = const UpdateState(UpdateStep.latest);
        return;
      }
      if (!_isAndroid) {
        error = '설치 명령을 복사하지 못했습니다';
        await Clipboard.setData(ClipboardData(text: macInstallCommand(release)));
        state = const UpdateState(UpdateStep.copied);
        return;
      }
      error = '업데이트를 내려받지 못했습니다';
      state = const UpdateState(UpdateStep.downloading);
      final apk = await _apkFile();
      await downloadRelease(release, apk,
          onProgress: (percent) => state =
              UpdateState(UpdateStep.downloading, percent: percent));
      state = const UpdateState(UpdateStep.ready);
      error = '설치 화면을 열지 못했습니다';
      await _native.invokeMethod('installApk', {'path': apk.path});
    } catch (e) {
      debugPrint('업데이트 실패: $e');
      state = UpdateState(UpdateStep.failed, error: error);
    }
  }

  /// 앱을 열 때마다 부른다. 지금 제안할 새 버전이 있으면 돌려준다.
  Future<String?> checkOnOpen() async {
    if (!canUpdate) return null;
    try {
      final current = await ref.read(appVersionProvider.future);
      final file = await _dismissedFile();
      final dismissed = _readDismissed(file);
      final opens = dismissed.opens + 1;
      _writeDismissed(file, dismissed.version, opens);

      final latest = await _latestVersionCached();
      if (!isNewer(latest, current)) {
        await _deleteInstalledApk();
        return null;
      }
      final waiting = dismissed.version == latest && opens < _opensPerProposal;
      return waiting ? null : latest;
    } catch (e) {
      // 사용자가 요청한 확인이 아니므로 화면에 알리지 않고, 다음에 열 때 다시 확인한다
      debugPrint('새 버전 확인 실패: $e');
      return null;
    }
  }

  Future<void> dismiss(String version) async =>
      _writeDismissed(await _dismissedFile(), version, 0);

  // 1시간 안에는 앞서 받은 버전으로 판단한다
  Future<String> _latestVersionCached() async {
    final checkedAt = _checkedAt;
    if (checkedAt == null ||
        DateTime.now().difference(checkedAt) >= _checkInterval) {
      _latestVersion = (await _fetchLatest()).version;
      _checkedAt = DateTime.now();
    }
    return _latestVersion!;
  }

  Future<void> _deleteInstalledApk() async {
    if (!_isAndroid || state.busy) return;
    final apk = await _apkFile();
    if (apk.existsSync()) apk.deleteSync();
  }

  Future<File> _dismissedFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/update_dismissed.json');

  // 읽을 수 없는 파일은 미룬 적 없는 것으로 본다. 다음에 쓸 때 덮어쓴다
  ({String? version, int opens}) _readDismissed(File file) {
    try {
      final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      return (version: json['version'] as String?, opens: json['opens'] as int);
    } catch (_) {
      return (version: null, opens: 0);
    }
  }

  void _writeDismissed(File file, String? version, int opens) =>
      file.writeAsStringSync(jsonEncode({'version': version, 'opens': opens}));
}

/// 파일을 다 받아 검사한 뒤에만 기존 앱을 종료하고 교체한다.
@visibleForTesting
String macInstallCommand(Release release) => '''
curl -fL -o /tmp/easy-send.zip '${release.url}' &&
echo '${release.sha256}  /tmp/easy-send.zip' | shasum -a 256 -c - &&
{ pkill -x easy_send_app; rm -rf /Applications/easy_send_app.app; } &&
ditto -x -k /tmp/easy-send.zip /Applications &&
open /Applications/easy_send_app.app
''';
