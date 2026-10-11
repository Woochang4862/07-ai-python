import 'package:flutter_test/flutter_test.dart';

import 'package:codefair_project/services/drowsy_detector.dart';
import 'package:codefair_project/services/session_summary.dart';

void main() {
  late DateTime now;
  late SessionStats stats;

  void advance(int seconds) => now = now.add(Duration(seconds: seconds));

  setUp(() {
    now = DateTime(2026, 1, 1, 9);
    stats = SessionStats(clock: () => now);
  });

  test('아무 일 없으면 사건이 없고 총 시간만 잰다', () {
    advance(600);
    stats.finish();
    expect(stats.isUneventful, isTrue);
    expect(stats.totalDuration, const Duration(seconds: 600));
    expect(stats.drowsyCount, 0);
  });

  test('졸음 횟수·총 시간·가장 긴 시간을 센다', () {
    advance(10);
    stats.onState(DriverState.drowsy); // 첫 졸음 8초
    advance(8);
    stats.onState(DriverState.normal);
    advance(30);
    stats.onState(DriverState.drowsy); // 두 번째 졸음 12초
    advance(12);
    stats.onState(DriverState.normal);
    advance(5);
    stats.finish();

    expect(stats.drowsyCount, 2);
    expect(stats.drowsyTotal, const Duration(seconds: 20));
    expect(stats.drowsyLongest, const Duration(seconds: 12));
    expect(stats.totalDuration, const Duration(seconds: 65));
  });

  test('졸음 중에 쓰러짐으로 바뀌면 각각 따로 센다', () {
    stats.onState(DriverState.drowsy);
    advance(4);
    stats.onState(DriverState.collapsed);
    advance(6);
    stats.onState(DriverState.normal);
    stats.finish();

    expect(stats.drowsyCount, 1);
    expect(stats.drowsyTotal, const Duration(seconds: 4));
    expect(stats.collapsedCount, 1);
    expect(stats.collapsedTotal, const Duration(seconds: 6));
  });

  test('같은 상태를 다시 알려도 중복으로 세지 않는다', () {
    stats.onState(DriverState.drowsy);
    advance(3);
    stats.onState(DriverState.drowsy);
    advance(3);
    stats.finish();

    expect(stats.drowsyCount, 1);
    expect(stats.drowsyTotal, const Duration(seconds: 6));
  });

  test('졸음 중에 감지를 끝내면 그 시점까지를 졸음 시간으로 센다', () {
    stats.onState(DriverState.drowsy);
    advance(7);
    stats.finish();

    expect(stats.drowsyCount, 1);
    expect(stats.drowsyTotal, const Duration(seconds: 7));
  });

  test('정차 시간을 모으고, 정차 중 끝내도 마무리한다', () {
    advance(60);
    stats.onStopped(true);
    advance(20);
    stats.onStopped(false); // 20초
    advance(40);
    stats.onStopped(true);
    advance(10);
    stats.finish(); // 정차 중 종료 → 10초 더

    expect(stats.stoppedDuration, const Duration(seconds: 30));
    expect(stats.totalDuration, const Duration(seconds: 130));
    expect(stats.activeDuration, const Duration(seconds: 100));
  });

  test('충격은 횟수와 최대 가속도를, 승객 알림은 횟수를 센다', () {
    stats.onImpact(16.2);
    stats.onImpact(21.5);
    stats.onPassengerAlert(accident: true);
    stats.onPassengerAlert(accident: false);
    stats.finish();

    expect(stats.impactCount, 2);
    expect(stats.peakImpact, 21.5);
    expect(stats.passengerAlertCount, 2);
    expect(stats.isUneventful, isFalse);
  });

  test('사건 목록은 시작 시각 순으로 나온다', () {
    advance(5);
    stats.onImpact(15.0);
    advance(5);
    stats.onState(DriverState.drowsy);
    advance(3);
    stats.onState(DriverState.normal);
    stats.finish();

    final kinds = stats.events.map((e) => e.kind).toList();
    expect(kinds, [SessionEventKind.impact, SessionEventKind.drowsy]);
  });

  test('끝낸 뒤에 들어오는 알림은 무시한다', () {
    stats.finish();
    stats.onImpact(30.0);
    stats.onState(DriverState.drowsy);
    expect(stats.impactCount, 0);
    expect(stats.drowsyCount, 0);
  });

  test('formatDuration 은 시·분·초를 읽기 좋게 만든다', () {
    expect(formatDuration(Duration.zero), '0초');
    expect(formatDuration(const Duration(seconds: 45)), '45초');
    expect(formatDuration(const Duration(seconds: 125)), '2분 5초');
    expect(formatDuration(const Duration(seconds: 3600)), '1시간');
    expect(formatDuration(const Duration(seconds: 3723)), '1시간 2분 3초');
  });
}
