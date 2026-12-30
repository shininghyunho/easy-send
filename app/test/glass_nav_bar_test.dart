import 'dart:ui' as ui;

import 'package:easy_send_app/src/theme.dart';
import 'package:easy_send_app/src/widgets/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('탭 막대는 뒤의 내용이 비친다', (tester) async {
    final screen = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: screen,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          backgroundColor: Colors.black,
          extendBody: true,
          body: const SizedBox.expand(),
          bottomNavigationBar: GlassNavBar(
            selectedIndex: 0,
            onSelected: (_) {},
            tabs: const [
              (icon: Icons.send_outlined, label: '보내기'),
              (icon: Icons.tune, label: '설정'),
            ],
          ),
        ),
      ),
    ));
    final bar = tester.getRect(find.byType(Glass));
    // 선택하지 않은 탭에서 아이콘과 글자가 없는 왼쪽 위 지점
    final point = Offset(bar.center.dx + 20, bar.top + 10);

    final red = await tester.runAsync(() async {
      final boundary = screen.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage();
      final bytes = (await image.toByteData())!;
      return bytes.getUint8(
          (point.dy.round() * image.width + point.dx.round()) * 4);
    });

    // 검은 바탕 위라서 막대가 불투명할수록 밝다
    expect(red, lessThan(80));
  });
}
