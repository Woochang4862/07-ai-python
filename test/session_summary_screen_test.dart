import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codefair_project/screens/session_summary_screen.dart';
import 'package:codefair_project/services/drowsy_detector.dart';
import 'package:codefair_project/services/session_summary.dart';

void main() {
  testWidgets('운행 요약 화면이 졸음 시간과 사건 목록을 보여 준다', (tester) async {
    var now = DateTime(2026, 1, 1, 9);
    final stats = SessionStats(clock: () => now);

    now = now.add(const Duration(seconds: 30));
    stats.onState(DriverState.drowsy);
    now = now.add(const Duration(seconds: 8));
    stats.onState(DriverState.normal);
    stats.onImpact(18.0);
    now = now.add(const Duration(seconds: 60));
    stats.finish();

    await tester.pumpWidget(MaterialApp(home: SessionSummaryScreen(stats: stats)));

    expect(find.text('졸음이 감지되었습니다'), findsOneWidget);
    expect(find.text('1회'), findsWidgets); // 졸음 횟수
    expect(find.text('8초'), findsWidgets); // 총 졸음 시간 / 가장 긴 졸음
    expect(find.text('1분 38초'), findsWidgets); // 총 감지 시간(정차 없음 → 동작 시간과 같음)

    // 사건 목록은 화면 아래쪽이라 스크롤해서 확인
    await tester.scrollUntilVisible(find.text('18.0 m/s²'), 200);
    expect(find.text('18.0 m/s²'), findsOneWidget); // 사건 목록의 충격
  });

  testWidgets('아무 일 없으면 이상 없음으로 보여 준다', (tester) async {
    var now = DateTime(2026, 1, 1, 9);
    final stats = SessionStats(clock: () => now);
    now = now.add(const Duration(minutes: 10));
    stats.finish();

    await tester.pumpWidget(MaterialApp(home: SessionSummaryScreen(stats: stats)));

    expect(find.text('이상 없이 운행했습니다'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('기록된 사건이 없습니다'), 200);
    expect(find.text('기록된 사건이 없습니다'), findsOneWidget);
  });
}
