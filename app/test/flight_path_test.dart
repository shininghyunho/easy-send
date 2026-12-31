import 'package:easy_send_app/src/widgets/tickets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// 폭 250, 비행기 50이면 비행기 왼쪽 끝은 0에서 200까지 움직인다.
  Future<void> pumpPath(WidgetTester tester, double progress,
          {bool reduceMotion = false}) =>
      tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 250,
              child: FlightPath(progress: progress, planeSize: 50),
            ),
          ),
        ),
      ));

  double planeLeft(WidgetTester tester) =>
      tester.getRect(find.byIcon(Icons.flight)).left;

  for (final (progress, left) in [(0.0, 0.0), (.5, 100.0), (1.0, 200.0)]) {
    testWidgets('진행률 $progress이면 비행기가 $left 위치에 있다', (tester) async {
      await pumpPath(tester, progress);
      await tester.pumpAndSettle();
      expect(planeLeft(tester), moreOrLessEquals(left));
    });
  }

  testWidgets('진행률이 늘면 부드럽게 옮기고 그 자리에서 멈춘다', (tester) async {
    await pumpPath(tester, .2);
    await tester.pumpAndSettle();
    await pumpPath(tester, .6);
    await tester.pump(const Duration(milliseconds: 150));
    expect(planeLeft(tester), inExclusiveRange(40, 120));

    await tester.pump(const Duration(milliseconds: 150));
    expect(planeLeft(tester), moreOrLessEquals(120));
    await tester.pump(const Duration(minutes: 1));
    expect(planeLeft(tester), moreOrLessEquals(120));
  });

  testWidgets('애니메이션 줄이기가 켜져 있으면 바로 옮긴다', (tester) async {
    await pumpPath(tester, .2, reduceMotion: true);
    await pumpPath(tester, .6, reduceMotion: true);
    await tester.pump();
    expect(planeLeft(tester), moreOrLessEquals(120));
  });

  testWidgets('새 전송이 시작되면 거꾸로 날지 않고 바로 출발점에 선다', (tester) async {
    await pumpPath(tester, 1);
    await tester.pumpAndSettle();
    await pumpPath(tester, 0);
    await tester.pump();
    expect(planeLeft(tester), moreOrLessEquals(0));
  });
}
