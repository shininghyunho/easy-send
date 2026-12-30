import 'dart:async';

import 'package:easy_send_app/src/approval_dialog.dart';
import 'package:easy_send_app/src/rust/api/easy_send.dart';
import 'package:easy_send_app/src/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ApprovalRequest _request(int id, String alias) => ApprovalRequest(
      id: id,
      senderAlias: alias,
      senderFingerprint: 'fedcba9876543210fedcba9876543210',
      isNewDevice: false,
      files: const [FileItem(id: 'f1', name: 'a.txt', size: 1)],
    );

void main() {
  late StreamController<int> ended;
  late BuildContext context;

  Future<void> pumpHome(WidgetTester tester) async {
    ended = StreamController<int>.broadcast();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(builder: (c) {
        context = c;
        return const Text('홈');
      }),
    ));
  }

  testWidgets('요청이 끝나면 답하지 않은 승인 창이 닫힌다', (tester) async {
    await pumpHome(tester);
    final answer = showApprovalDialog(context, _request(1, 'old'), ended.stream);
    await tester.pumpAndSettle();
    expect(find.byType(ApprovalDialog), findsOneWidget);

    ended.add(1);
    await tester.pumpAndSettle();

    expect(find.byType(ApprovalDialog), findsNothing);
    expect(find.text('홈'), findsOneWidget);
    expect(await answer, isNull);
  });

  testWidgets('다른 요청이 끝나도 새 승인 창은 남아 답할 수 있다', (tester) async {
    await pumpHome(tester);
    final oldAnswer = showApprovalDialog(context, _request(1, 'old'), ended.stream);
    final newAnswer = showApprovalDialog(context, _request(2, 'new'), ended.stream);
    await tester.pumpAndSettle();

    ended.add(1);
    await tester.pumpAndSettle();
    expect(await oldAnswer, isNull);
    expect(find.text('old의 전송 요청'), findsNothing);
    expect(find.text('new의 전송 요청'), findsOneWidget);

    await tester.tap(find.text('승인'));
    await tester.pumpAndSettle();
    expect(await newAnswer, isTrue);
  });

  testWidgets('답한 직후 끝남 알림이 와도 뒤 화면은 닫히지 않는다', (tester) async {
    await pumpHome(tester);
    final answer = showApprovalDialog(context, _request(1, 'old'), ended.stream);
    await tester.pumpAndSettle();

    await tester.tap(find.text('거절'));
    ended.add(1);
    await tester.pumpAndSettle();

    expect(await answer, isFalse);
    expect(find.text('홈'), findsOneWidget);
  });
}
