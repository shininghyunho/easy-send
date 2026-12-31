import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app_controller.dart';
import 'src/approval_dialog.dart';
import 'src/providers.dart';
import 'src/rust/api/easy_send.dart';
import 'src/rust/frb_generated.dart';
import 'src/tabs/receive_tab.dart';
import 'src/tabs/send_tab.dart';
import 'src/tabs/settings_tab.dart';
import 'src/theme.dart';
import 'src/update/update_controller.dart';
import 'src/update/update_view.dart';
import 'src/widgets/glass.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final controller = await AppController.start();
  runApp(ProviderScope(
    overrides: [appControllerProvider.overrideWithValue(controller)],
    child: const EasySendApp(),
  ));
}

class EasySendApp extends ConsumerStatefulWidget {
  const EasySendApp({super.key});

  @override
  ConsumerState<EasySendApp> createState() => _EasySendAppState();
}

class _EasySendAppState extends ConsumerState<EasySendApp> {
  @override
  void initState() {
    super.initState();
    ref.read(appControllerProvider).approvalHandler = _onApprovalRequest;
  }

  Future<bool> _onApprovalRequest(ApprovalRequest request) async {
    final context = navigatorKey.currentContext;
    if (context == null) return false;
    final approved = await showApprovalDialog(
        context, request, ref.read(appControllerProvider).approvalEnded);
    return approved == true;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'easy-send',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: buildTheme(),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _index = 0;
  late final AppLifecycleListener _lifecycle;
  bool _proposing = false;
  late final ValueNotifier<ReceiveProgress?> _receiving;
  bool _wasReceiving = false;

  @override
  void initState() {
    super.initState();
    // 앱이 계속 켜져 있을 수 있어, 다른 앱에 있다가 돌아올 때도 확인한다
    _lifecycle = AppLifecycleListener(onShow: _proposeUpdate);
    _proposeUpdate();
    _receiving = ref.read(appControllerProvider).receiving
      ..addListener(_onReceiving);
  }

  @override
  void dispose() {
    _receiving.removeListener(_onReceiving);
    _lifecycle.dispose();
    super.dispose();
  }

  /// 받기 시작할 때 한 번만 옮긴다. 받는 중에 사용자가 고른 탭은 그대로 둔다.
  void _onReceiving() {
    final progress = _receiving.value;
    // 작은 파일은 받는 중인 상태 없이 완료만 올 수 있다
    if (progress != null && !_wasReceiving) setState(() => _index = 0); // 받기 탭
    _wasReceiving = progress?.done == false;
  }

  Future<void> _proposeUpdate() async {
    if (_proposing) return;
    _proposing = true;
    final updater = ref.read(updateControllerProvider.notifier);
    final version = await updater.checkOnOpen();
    if (version != null && mounted) {
      await showUpdateDialog(context, version);
      await updater.dismiss(version);
    }
    _proposing = false;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sharedFilesProvider, (_, shared) {
      final hasShare =
          shared.isLoading || shared.hasError || shared.requireValue.isNotEmpty;
      if (hasShare) setState(() => _index = 1); // 보내기 탭
    });
    return Scaffold(
      // 목록이 떠 있는 탭 막대 뒤로 지나가게 한다
      extendBody: true,
      body: Stack(
        children: [
          const Positioned.fill(child: GlassBackground()),
          SafeArea(
            bottom: false,
            child: IndexedStack(
              index: _index,
              children: const [ReceiveTab(), SendTab(), SettingsTab()],
            ),
          ),
        ],
      ),
      bottomNavigationBar: GlassNavBar(
        selectedIndex: _index,
        onSelected: (i) => setState(() => _index = i),
        tabs: const [
          (icon: Icons.file_download_outlined, label: '받기'),
          (icon: Icons.send_outlined, label: '보내기'),
          (icon: Icons.tune, label: '설정'),
        ],
      ),
    );
  }
}
