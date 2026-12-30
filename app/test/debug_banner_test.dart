import 'dart:io';

import 'package:easy_send_app/main.dart';
import 'package:easy_send_app/src/app_controller.dart';
import 'package:easy_send_app/src/providers.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 실제 AppController는 Rust 노드가 있어야 만들 수 있어 화면이 읽는 값만 채운다.
class _FakeAppController extends ChangeNotifier implements AppController {
  @override
  Future<bool> Function(ApprovalRequest request)? approvalHandler;
  @override
  final settings = const AppSettings(alias: 'phone', saveDirPath: '/tmp');
  @override
  final isAndroid = false;
  @override
  final deviceType = 'mobile';
  @override
  final receiving = ValueNotifier<ReceiveProgress?>(null);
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

void main() {
  testWidgets('디버그 모드에서도 DEBUG 띠가 나오지 않는다', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('easy_send/share'), (_) async => <String>[]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appControllerProvider.overrideWithValue(_FakeAppController()),
      ],
      child: const EasySendApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(CheckedModeBanner), findsNothing);
  });
}
