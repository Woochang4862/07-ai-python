// 한 번의 감지(주행) 동안 있었던 일을 모아 두는 기록기
// ─────────────────────────────────────────────────────────
// 감지 화면에서 상태가 바뀔 때마다 알려 주면, 감지를 끝낸 뒤
//   - 총 감지 시간 / 정차 시간
//   - 졸음·쓰러짐 횟수와 시간(총합, 가장 길었던 것)
//   - 충격 횟수와 최대 가속도, 승객 알림 횟수
//   - 시각 순서의 사건 목록
// 을 계산해 준다. 화면과 무관한 순수 로직이라 테스트하기 쉽다.
//
// [시간의 기준]
//   '졸음 시간'은 졸음 경보가 울린 시간이다. 눈을 감은 지 3초가 지나 졸음으로
//   판정된 순간부터 정상으로 돌아올 때까지를 잰다. (판정 전 3초는 포함하지 않음)

import 'drowsy_detector.dart';

// 사건 종류 (요약 화면의 목록용)
enum SessionEventKind { drowsy, collapsed, impact, alertCollapsed, alertAccident }

extension SessionEventKindText on SessionEventKind {
  String get label {
    switch (this) {
      case SessionEventKind.drowsy:         return '졸음';
      case SessionEventKind.collapsed:      return '쓰러짐';
      case SessionEventKind.impact:         return '충격';
      case SessionEventKind.alertCollapsed: return '승객 알림 (쓰러짐)';
      case SessionEventKind.alertAccident:  return '승객 알림 (사고 의심)';
    }
  }
}

// 사건 한 건. 졸음·쓰러짐은 지속 시간이 있고, 충격·알림은 순간이다.
class SessionEvent {
  final SessionEventKind kind;
  final DateTime start;
  final Duration duration;       // 순간 사건은 Duration.zero
  final double? magnitude;       // 충격의 가속도(m/s²)
  final bool simulated;          // 테스트 버튼으로 만든 사건인지

  const SessionEvent({
    required this.kind,
    required this.start,
    this.duration = Duration.zero,
    this.magnitude,
    this.simulated = false,
  });
}

class SessionStats {
  final DateTime Function() _clock;

  SessionStats({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now {
    startedAt = _clock();
  }

  late final DateTime startedAt;
  DateTime? endedAt;

  final List<SessionEvent> _events = [];

  // 지금 진행 중인 졸음/쓰러짐 (정상이면 null)
  DriverState _current = DriverState.normal;
  DateTime? _currentStart;

  // 정차 모드 누적
  bool _stopped = false;
  DateTime? _stoppedSince;
  Duration _stoppedTotal = Duration.zero;

  double _peakImpact = 0.0;

  // ── 감지 화면이 알려 주는 것들 ────────────────────────────────

  // 판정 상태가 바뀔 때 호출 (같은 상태를 다시 알려도 무시)
  void onState(DriverState next) {
    if (endedAt != null || next == _current) return;
    final now = _clock();
    _closeCurrent(now);
    _current = next;
    _currentStart = next == DriverState.normal ? null : now;
  }

  void onImpact(double magnitude, {bool simulated = false}) {
    if (endedAt != null) return;
    if (magnitude > _peakImpact) _peakImpact = magnitude;
    _events.add(SessionEvent(
      kind: SessionEventKind.impact,
      start: _clock(),
      magnitude: magnitude,
      simulated: simulated,
    ));
  }

  // 승객용 긴급 화면이 떴을 때 (사고 의심이면 accident = true)
  void onPassengerAlert({required bool accident}) {
    if (endedAt != null) return;
    _events.add(SessionEvent(
      kind: accident
          ? SessionEventKind.alertAccident
          : SessionEventKind.alertCollapsed,
      start: _clock(),
    ));
  }

  void onStopped(bool stopped) {
    if (endedAt != null || stopped == _stopped) return;
    final now = _clock();
    if (stopped) {
      _stoppedSince = now;
    } else {
      _stoppedTotal += now.difference(_stoppedSince!);
      _stoppedSince = null;
    }
    _stopped = stopped;
  }

  // 감지를 끝낸다. 진행 중이던 졸음·쓰러짐과 정차도 여기서 마무리한다.
  void finish() {
    if (endedAt != null) return;
    final now = _clock();
    _closeCurrent(now);
    _current = DriverState.normal;
    _currentStart = null;
    if (_stopped) {
      _stoppedTotal += now.difference(_stoppedSince!);
      _stoppedSince = null;
      _stopped = false;
    }
    endedAt = now;
  }

  void _closeCurrent(DateTime now) {
    final start = _currentStart;
    if (start == null || _current == DriverState.normal) return;
    _events.add(SessionEvent(
      kind: _current == DriverState.drowsy
          ? SessionEventKind.drowsy
          : SessionEventKind.collapsed,
      start: start,
      duration: now.difference(start),
    ));
  }

  // ── 요약 값 ──────────────────────────────────────────────────

  // 사건 목록 (시작 시각 순)
  List<SessionEvent> get events =>
      List.of(_events)..sort((a, b) => a.start.compareTo(b.start));

  Duration get totalDuration => (endedAt ?? _clock()).difference(startedAt);
  Duration get stoppedDuration => _stoppedTotal;
  // 실제로 졸음 감지가 켜져 있던 시간
  Duration get activeDuration => totalDuration - stoppedDuration;

  Iterable<SessionEvent> _of(SessionEventKind k) =>
      _events.where((e) => e.kind == k);

  int get drowsyCount => _of(SessionEventKind.drowsy).length;
  Duration get drowsyTotal => _sum(_of(SessionEventKind.drowsy));
  Duration get drowsyLongest => _longest(_of(SessionEventKind.drowsy));

  int get collapsedCount => _of(SessionEventKind.collapsed).length;
  Duration get collapsedTotal => _sum(_of(SessionEventKind.collapsed));

  int get impactCount => _of(SessionEventKind.impact).length;
  double get peakImpact => _peakImpact;

  int get passengerAlertCount =>
      _of(SessionEventKind.alertCollapsed).length +
      _of(SessionEventKind.alertAccident).length;

  // 아무 일 없이 끝났는지
  bool get isUneventful => _events.isEmpty;

  static Duration _sum(Iterable<SessionEvent> es) =>
      es.fold(Duration.zero, (a, e) => a + e.duration);

  static Duration _longest(Iterable<SessionEvent> es) =>
      es.fold(Duration.zero, (a, e) => e.duration > a ? e.duration : a);
}

// 시간을 "1시간 5분 3초" 형태로 (0이면 "0초")
String formatDuration(Duration d) {
  final total = d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final parts = <String>[
    if (h > 0) '$h시간',
    if (m > 0) '$m분',
    if (s > 0 || (h == 0 && m == 0)) '$s초',
  ];
  return parts.join(' ');
}
