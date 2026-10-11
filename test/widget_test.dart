import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codefair_project/main.dart';

void main() {
  testWidgets('SleeplessApp 스모크 테스트', (WidgetTester tester) async {
    // 앱이 에러 없이 빌드되고 MaterialApp 이 올라오는지만 확인한다.
    await tester.pumpWidget(const SleeplessApp());

    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
