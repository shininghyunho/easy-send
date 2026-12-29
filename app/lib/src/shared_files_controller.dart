import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _shareChannel = MethodChannel('easy_send/share');

/// 다른 앱의 공유 메뉴로 받은, 아직 보내지 않은 파일 (Android 전용).
class SharedFilesController extends AsyncNotifier<List<File>> {
  @override
  Future<List<File>> build() async {
    if (defaultTargetPlatform != TargetPlatform.android) return const [];
    _shareChannel.setMethodCallHandler((call) async {
      if (call.method != 'sharedFilesArrived') return;
      // Riverpod은 로딩·에러 중에도 이전 값을 유지하므로 이전 공유를 먼저 비운다
      clear();
      state = const AsyncLoading();
      state = await AsyncValue.guard(_fetch);
    });
    return _fetch();
  }

  Future<List<File>> _fetch() async {
    final paths =
        await _shareChannel.invokeListMethod<String>('getSharedFiles');
    return (paths ?? const []).map(File.new).toList();
  }

  void clear() => state = const AsyncData([]);
}
