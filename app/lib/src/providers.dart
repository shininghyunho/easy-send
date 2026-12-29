import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_controller.dart';
import 'rust/api/easy_send.dart';
import 'send_controller.dart';
import 'shared_files_controller.dart';

/// main()에서 실제 인스턴스로 override된다.
final appControllerProvider = Provider<AppController>(
    (ref) => throw UnimplementedError('main()에서 override'));

final discoveredDevicesProvider = StreamProvider<List<DeviceSnapshot>>(
    (ref) => ref.watch(appControllerProvider).devices);

final sendControllerProvider =
    NotifierProvider<SendController, SendProgress?>(SendController.new);

// 자동 재시도를 끈다 — 읽기 실패를 사용자에게 그대로 보여준다
final sharedFilesProvider =
    AsyncNotifierProvider<SharedFilesController, List<File>>(
        SharedFilesController.new,
        retry: (_, _) => null);
