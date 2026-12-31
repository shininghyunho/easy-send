import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'device_name.dart';
import 'rust/api/easy_send.dart';

/// Android는 MulticastLock(S2)·받은 파일 저장(S3), macOS는 저장 폴더 권한 보관과 창 꺼내기를 맡는 네이티브 채널.
const _native = MethodChannel('easy_send/native');

/// MediaStore가 Download/에 쓴 파일의 실제 공개 경로 (표시용).
const _androidDownloadsPath = '/storage/emulated/0/Download';

/// Android에서 사용자가 고른 저장 폴더. 파일 경로 대신 시스템이 준 URI로 쓴다.
typedef AndroidFolder = ({String uri, String name});

/// 전송이 끝나고 Android 서비스를 끄기까지의 여유. 받기가 끝났다는 이벤트가
/// 파일이 저장됐다는 이벤트보다 먼저 와서, 바로 끄면 저장 폴더로 옮기는 동안 서비스가 없다.
const transferServiceStopDelay = Duration(seconds: 1);

/// 앱 전역 설정 — baseDir/settings.json 1파일로 영속.
class AppSettings {
  const AppSettings({
    required this.alias,
    required this.saveDirPath,
    this.saveDirBookmark,
    this.androidFolder,
  });

  AppSettings.fromJson(Map<String, dynamic> json)
      : alias = json['alias'] as String,
        saveDirPath = json['saveDirPath'] as String,
        saveDirBookmark = json['saveDirBookmark'] as String?,
        androidFolder = switch (json['androidFolder']) {
          {'uri': final String uri, 'name': final String name} => (
              uri: uri,
              name: name
            ),
          _ => null,
        };

  final String alias;

  /// Rust 노드가 받은 파일을 쓰는 폴더. Android에서는 옮기기 전 대기 폴더다 (S3).
  final String saveDirPath;

  /// macOS 샌드박스 앱이 다시 켜진 뒤 [saveDirPath]의 권한을 되찾는 데이터.
  final String? saveDirBookmark;

  /// null이면 Downloads에 저장한다.
  final AndroidFolder? androidFolder;

  AppSettings withAlias(String alias) => AppSettings(
        alias: alias,
        saveDirPath: saveDirPath,
        saveDirBookmark: saveDirBookmark,
        androidFolder: androidFolder,
      );

  AppSettings withSaveDir(String path, String? bookmark) => AppSettings(
        alias: alias,
        saveDirPath: path,
        saveDirBookmark: bookmark,
      );

  AppSettings withAndroidFolder(AndroidFolder? folder) => AppSettings(
        alias: alias,
        saveDirPath: saveDirPath,
        androidFolder: folder,
      );

  Map<String, dynamic> toJson() => {
        'alias': alias,
        'saveDirPath': saveDirPath,
        'saveDirBookmark': ?saveDirBookmark,
        if (androidFolder case final folder?)
          'androidFolder': {'uri': folder.uri, 'name': folder.name},
      };
}

/// Rust 노드(신원·신뢰 목록·수신 서버·탐색)의 생명주기 소유자.
/// 설정 변경은 노드 재시작으로 반영한다.
class AppController extends ChangeNotifier {
  AppController._(this._baseDir, this._settings, this.isAndroid);

  final Directory _baseDir;
  final bool isAndroid;
  AppSettings _settings;

  NodeStatus? _node;
  StreamSubscription<List<DeviceSnapshot>>? _deviceSub;
  StreamSubscription<SavedFileEvent>? _savedSub;
  StreamSubscription<ReceiveProgress?>? _receiveSub;
  // 설정 변경으로 노드가 재시작돼도 UI 구독은 이 스트림 하나로 유지
  final _devicesOut = StreamController<List<DeviceSnapshot>>.broadcast();
  List<DeviceSnapshot> _currentDevices = const [];

  /// IP 직접 입력으로 추가한 기기 — 탐색과 달리 TTL 없이 유지 (PRD 4.2 폴백).
  final manualDevices = <DeviceSnapshot>[];

  /// 이번 실행에서 받은 파일 (최신순, 영속 없음 — R5 히스토리 비목표).
  final recentReceived = <File>[];

  /// 끝난 승인 요청의 id. 승인 창은 자기 id가 오면 닫는다.
  Stream<int> get approvalEnded => _approvalEnded.stream;
  final _approvalEnded = StreamController<int>.broadcast();

  /// 받는 중이거나 방금 다 받았으면 진행률, 아니면 null. 자주 바뀌어서 다른 상태와 따로 알린다.
  final receiving = ValueNotifier<ReceiveProgress?>(null);
  Timer? _receiveDismissTimer;

  // 진행 중인 받기·보내기·저장. 하나라도 있으면 Android 서비스를 켜 둔다
  final _transfers = <Object>{};
  Timer? _serviceStopTimer;

  /// 신뢰 기기 캐시 — 시작·승인·추가·해제 시 Rust에서 다시 읽는다.
  List<TrustedDeviceView> trusted = const [];

  /// 수신 승인 다이얼로그. UI 계층이 앱 시작 시 연결한다.
  Future<bool> Function(ApprovalRequest request)? approvalHandler;

  // 실제로 저장하는 폴더. 고른 폴더를 쓸 수 없으면 settings.saveDirPath와 다르다
  late String _saveDirPath;

  /// 고른 폴더를 쓸 수 없어 Downloads에 저장하고 있으면 true.
  bool get saveFolderUnavailable => _saveFolderUnavailable;
  bool _saveFolderUnavailable = false;

  /// 화면에 보여줄 저장 폴더.
  String get saveFolderLabel => isAndroid
      ? _settings.androidFolder?.name ?? 'Downloads'
      : _saveDirPath;

  String get deviceType => isAndroid ? 'mobile' : 'desktop';
  AppSettings get settings => _settings;
  int get port => _node?.port ?? 0;
  String get fingerprint => _node?.fingerprint ?? '';
  Stream<List<DeviceSnapshot>> get devices => _devicesOut.stream;
  List<DeviceSnapshot> get currentDevices => _currentDevices;

  static Future<AppController> start({@visibleForTesting bool? android}) async {
    final isAndroid = android ?? Platform.isAndroid;
    if (isAndroid) {
      await _native.invokeMethod('acquireMulticastLock');
    }
    final baseDir = await getApplicationSupportDirectory();
    final settings = await _loadSettings(baseDir, isAndroid);
    final controller = AppController._(baseDir, settings, isAndroid);
    controller.receiving.addListener(() => controller.setTransferring(
        'receive', controller.receiving.value?.done == false));
    await controller._startServices();
    return controller;
  }

  static Future<AppSettings> _loadSettings(
      Directory baseDir, bool isAndroid) async {
    final file = File('${baseDir.path}/settings.json');
    if (file.existsSync()) {
      return AppSettings.fromJson(
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    }
    // Android는 saveDir가 MediaStore로 옮기기 전 대기 폴더 (S3 — 직접 쓰기 불가)
    final saveDirPath = isAndroid
        ? '${baseDir.path}/inbox'
        : await _downloadsPath(baseDir);
    final settings =
        AppSettings(alias: randomDeviceName(), saveDirPath: saveDirPath);
    // 바로 저장하지 않으면 앱을 켤 때마다 이름이 바뀐다
    _saveSettings(baseDir, settings);
    return settings;
  }

  static Future<String> _downloadsPath(Directory baseDir) async =>
      (await getDownloadsDirectory() ?? baseDir).path;

  static void _saveSettings(Directory baseDir, AppSettings settings) =>
      File('${baseDir.path}/settings.json')
          .writeAsStringSync(jsonEncode(settings.toJson()));

  /// 고른 폴더에 쓸 수 있는지 확인하고, 쓸 수 없으면 Downloads를 쓴다.
  Future<void> _openSaveDir() async {
    _saveFolderUnavailable = false;
    _saveDirPath = _settings.saveDirPath;
    if (isAndroid) return;
    final downloads = await _downloadsPath(_baseDir);
    if (_saveDirPath == downloads) return;
    try {
      if (_settings.saveDirBookmark case final bookmark?) {
        // 폴더 이름이 바뀌었거나 옮겨졌으면 새 경로가 온다
        _saveDirPath = (await _native.invokeMethod<String>(
            'openFolderBookmark', {'bookmark': bookmark}))!;
      }
      Directory(_saveDirPath)
        ..createSync(recursive: true)
        ..createTempSync('.easy-send-').deleteSync();
    } catch (e) {
      debugPrint('저장 폴더를 쓸 수 없음: $e');
      _saveDirPath = downloads;
      _saveFolderUnavailable = true;
    }
  }

  Future<void> _startServices() async {
    await _openSaveDir();
    _node = await nodeStart(
      config: NodeConfig(
        baseDir: _baseDir.path,
        saveDir: _saveDirPath,
        alias: _settings.alias,
        deviceType: deviceType,
      ),
      onApproval: _onApproval,
    );
    _deviceSub = nodeDeviceEvents().listen((list) {
      _currentDevices = list;
      _devicesOut.add(list);
    });
    _savedSub = nodeSavedEvents().listen(_onSaved);
    // 노드를 멈춰도 승인 대기 중이던 요청은 남아 있으므로 구독을 취소하지 않는다.
    // 그 요청까지 끝나면 Rust가 스트림을 닫는다
    nodeApprovalEndedEvents().listen(_approvalEnded.add);
    _receiveSub = nodeReceiveEvents().listen(_onReceive);
    await _refreshTrusted();
    notifyListeners();
  }

  /// Android는 화면에서 벗어난 앱의 연결을 끊는다. [owner]의 전송이 진행 중인 동안
  /// 포그라운드 서비스를 실행해 이를 막는다 (#38).
  void setTransferring(Object owner, bool active) {
    if (!isAndroid) return;
    final changed = active ? _transfers.add(owner) : _transfers.remove(owner);
    if (!changed) return;
    if (_transfers.isEmpty) {
      _serviceStopTimer = Timer(transferServiceStopDelay,
          () => unawaited(_native.invokeMethod('stopTransferService')));
    } else if (active && _transfers.length == 1) {
      _serviceStopTimer?.cancel();
      unawaited(_startTransferService());
    }
  }

  Future<void> _startTransferService() async {
    try {
      await _native.invokeMethod('startTransferService');
    } on PlatformException catch (e) {
      // 화면에 있는 동안은 서비스 없이도 전송되므로 전송을 멈추지 않는다
      debugPrint('전송 서비스를 시작하지 못함: $e');
    }
  }

  Future<bool> _onApproval(ApprovalRequest request) async {
    // macOS는 창이 완전히 가려지면 화면을 그리지 않아 승인 창도 뜨지 않는다
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      unawaited(_native.invokeMethod('showWindow'));
    }
    final approved = await approvalHandler?.call(request) ?? false;
    // 승인 시 Rust가 TOFU 기록을 남기므로 캐시를 따라간다
    if (approved) unawaited(_refreshTrusted());
    return approved;
  }

  void _onReceive(ReceiveProgress? progress) {
    _receiveDismissTimer?.cancel();
    receiving.value = progress;
    if (progress?.done == true) {
      _receiveDismissTimer =
          Timer(const Duration(seconds: 5), () => receiving.value = null);
    }
  }

  void _onSaved(SavedFileEvent event) {
    if (isAndroid) {
      final saved = File(event.path);
      setTransferring(saved, true);
      unawaited(_export(saved).whenComplete(() => setTransferring(saved, false)));
      return;
    }
    _recordReceived(File(event.path));
  }

  void _recordReceived(File file) {
    recentReceived.insert(0, file);
    if (recentReceived.length > 20) recentReceived.removeLast();
    notifyListeners();
  }

  /// 목록에서만 뺀다. 저장된 파일은 그대로 둔다.
  void removeReceived(File file) {
    recentReceived.remove(file);
    notifyListeners();
  }

  /// 대기 폴더의 파일을 고른 폴더로 옮긴다. 실패하면 Downloads로 옮긴다.
  Future<void> _export(File saved) async {
    if (_settings.androidFolder case final folder?) {
      try {
        final name = await _native.invokeMethod<String>(
            'saveToFolder', {'path': saved.path, 'uri': folder.uri});
        _saveFolderUnavailable = false;
        _recordReceived(File('${folder.name}/$name'));
        return;
      } catch (e) {
        debugPrint('고른 폴더에 저장하지 못함: $e');
        _saveFolderUnavailable = true;
      }
    }
    try {
      final name = await _native
          .invokeMethod<String>('saveToDownloads', {'path': saved.path});
      _recordReceived(
          File('$_androidDownloadsPath/${name ?? saved.uri.pathSegments.last}'));
    } catch (_) {
      // MediaStore 이동 실패 시 대기 폴더 원본 위치로 표시
      _recordReceived(saved);
    }
  }

  /// 시스템 폴더 선택 화면을 열고, 고른 폴더를 반영한 설정을 돌려준다. 취소하면 null.
  Future<AppSettings?> pickSaveFolder() async {
    if (isAndroid) {
      final picked =
          await _native.invokeMapMethod<String, String>('pickFolder');
      if (picked == null) return null;
      return _settings
          .withAndroidFolder((uri: picked['uri']!, name: picked['name']!));
    }
    final path = await FilePicker.platform.getDirectoryPath();
    if (path == null) return null;
    // macOS의 권한은 폴더를 고른 이번 실행에만 있으므로 지금 보관해야 한다
    final bookmark = defaultTargetPlatform == TargetPlatform.macOS
        ? await _native
            .invokeMethod<String>('createFolderBookmark', {'path': path})
        : null;
    return _settings.withSaveDir(path, bookmark);
  }

  Future<void> _refreshTrusted() async {
    trusted = await trustList();
    notifyListeners();
  }

  Future<void> _stopServices() async {
    // FRB 스트림의 취소는 다음 이벤트가 오거나 노드가 멈춰야 끝난다.
    // 여기서 기다리면 아래 nodeStop에 도달하지 못한다. 이벤트 전달은 즉시 멈춘다.
    unawaited(_deviceSub?.cancel());
    unawaited(_savedSub?.cancel());
    unawaited(_receiveSub?.cancel());
    _deviceSub = null;
    _savedSub = null;
    _receiveSub = null;
    _receiveDismissTimer?.cancel();
    receiving.value = null;
    await nodeStop();
  }

  /// 실패하면 이전 설정으로 노드를 다시 시작하고 오류를 던진다.
  Future<void> applySettings(AppSettings next) async {
    final previous = _settings;
    try {
      await _restartWith(next);
      // 시작에 성공한 설정만 저장한다 — 잘못된 설정이 남으면 다음 실행 때 앱이 켜지지 않는다
      _saveSettings(_baseDir, next);
    } catch (_) {
      await _restartWith(previous);
      rethrow;
    }
  }

  Future<void> _restartWith(AppSettings settings) async {
    await _stopServices();
    _settings = settings;
    await _startServices();
  }

  /// UI 새로고침 버튼 = 즉시 announce 1회 (PRD 4.2).
  void refreshDiscovery() => unawaited(nodeAnnounce());

  void addManualDevice(DeviceSnapshot device) {
    if (device.fingerprint == fingerprint) return;
    manualDevices.removeWhere((d) => d.fingerprint == device.fingerprint);
    manualDevices.add(device);
    notifyListeners();
  }

  Future<bool> isTrusted(String fingerprint) =>
      trustContains(fingerprint: fingerprint);

  Future<void> addTrusted(String fingerprint, String alias) async {
    await trustAdd(fingerprint: fingerprint, alias: alias);
    await _refreshTrusted();
  }

  Future<void> removeTrusted(String fingerprint) async {
    await trustRemove(fingerprint: fingerprint);
    await _refreshTrusted();
  }
}
