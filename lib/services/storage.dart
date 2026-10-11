import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

// 기록 한 건의 종류
//   drowsy    : 졸음 감지
//   collapsed : 쓰러짐 감지
//   impact    : 충격 감지 (급가속·급감속)
//   alertCollapsed : 쓰러짐이 3초 넘어 승객 알림(긴급) 화면이 뜸
//   alertAccident  : 충격 + 무반응으로 119 신고 안내 화면이 뜸
enum EventKind { drowsy, collapsed, impact, alertCollapsed, alertAccident }

extension EventKindText on EventKind {
  String get label {
    switch (this) {
      case EventKind.drowsy:         return '졸음 감지';
      case EventKind.collapsed:      return '쓰러짐 감지';
      case EventKind.impact:         return '충격 감지';
      case EventKind.alertCollapsed: return '쓰러짐 경고 화면';
      case EventKind.alertAccident:  return '119 신고 안내 화면';
    }
  }

  // 저장용 문자열 (열거형 이름을 그대로 쓴다)
  String get code => name;

  static EventKind fromCode(String? code) {
    return EventKind.values.firstWhere(
      (k) => k.name == code,
      orElse: () => EventKind.drowsy, // 종류가 없던 예전 기록
    );
  }
}

// 감지 기록 한 건
class DrowsyEvent {
  final DateTime time;
  final double leftEyeOpen;
  final double rightEyeOpen;
  final EventKind kind;
  // 충격 기록에서만 쓰는 값 — 가속도 크기(m/s²)
  final double? magnitude;
  // 덧붙일 말 (예: 테스트 버튼으로 만든 기록)
  final String? memo;

  DrowsyEvent({
    required this.time,
    required this.leftEyeOpen,
    required this.rightEyeOpen,
    this.kind = EventKind.drowsy,
    this.magnitude,
    this.memo,
  });

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'left': leftEyeOpen,
        'right': rightEyeOpen,
        'kind': kind.code,
        if (magnitude != null) 'mag': magnitude,
        if (memo != null) 'memo': memo,
      };

  factory DrowsyEvent.fromJson(Map<String, dynamic> json) => DrowsyEvent(
        time: DateTime.parse(json['time'] as String),
        leftEyeOpen: (json['left'] as num).toDouble(),
        rightEyeOpen: (json['right'] as num).toDouble(),
        // 'kind' 가 없으면 예전 기록이므로 졸음으로 본다
        kind: EventKindText.fromCode(json['kind'] as String?),
        magnitude: (json['mag'] as num?)?.toDouble(),
        memo: json['memo'] as String?,
      );
}

// 설정 + 기록을 SharedPreferences로 저장하는 단일 저장소
class Storage {
  static const _kThreshold = 'eye_threshold';
  static const _kSoundOn = 'sound_on';
  static const _kHistory = 'history';
  static const _kSunglassesMode = 'sunglasses_mode';
  // ── 실험 기능(experimental-feature) 설정 키 ────────────────────
  static const _kDevMode = 'dev_mode';                // 개발자 옵션
  static const _kGpsGating = 'gps_gating';            // GPS 정지 시 감지 끄기
  static const _kStationarySpeed = 'stationary_speed'; // 정지 판단 속도(km/h)

  // ── 설정 ──────────────────────────────────────────────────────
  static Future<double> loadThreshold() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_kThreshold) ?? 0.25; // 파이썬 EAR_THRESHOLD 와 동일
  }

  static Future<void> saveThreshold(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kThreshold, v);
  }

  static Future<bool> loadSunglassesMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kSunglassesMode) ?? false;
  }

  static Future<void> saveSunglassesMode(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSunglassesMode, v);
  }

  static Future<bool> loadSoundOn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kSoundOn) ?? true;
  }

  static Future<void> saveSoundOn(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSoundOn, v);
  }

  // ── 개발자 옵션 ───────────────────────────────────────────────
  // 켜면 감지 화면에 충격 테스트 버튼과 가속도 값이 나온다.
  // 테스트용이라 기본값은 꺼짐.
  static Future<bool> loadDevMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kDevMode) ?? false;
  }

  static Future<void> saveDevMode(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDevMode, v);
  }

  // ── 실험 기능: GPS 정지 게이팅 ───────────────────────────────
  // 켜면 버스가 멈춰 있을 때(정류장·신호 대기) 졸음 경고를 울리지 않는다.
  // 실험 기능이라 기본값은 꺼짐(false).
  static Future<bool> loadGpsGating() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kGpsGating) ?? false;
  }

  static Future<void> saveGpsGating(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kGpsGating, v);
  }

  // 이 속도(km/h) 미만이면 '정지'로 본다. 기본 5km/h
  // (사람 걸음 속도가 약 4~5km/h 이므로 버스가 거의 멈춘 상태를 뜻한다.)
  static Future<double> loadStationarySpeed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_kStationarySpeed) ?? 5.0;
  }

  static Future<void> saveStationarySpeed(double v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kStationarySpeed, v);
  }

  // ── 기록 ──────────────────────────────────────────────────────
  static Future<List<DrowsyEvent>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_kHistory) ?? [];
    final events = raw
        .map((s) => DrowsyEvent.fromJson(jsonDecode(s) as Map<String, dynamic>))
        .toList();
    return events.reversed.toList(); // 최신이 위로
  }

  static Future<void> addEvent(DrowsyEvent event) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_kHistory) ?? [];
    list.add(jsonEncode(event.toJson()));
    if (list.length > 100) list.removeAt(0); // 최근 100건만 유지
    await prefs.setStringList(_kHistory, list);
  }

  static Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kHistory);
  }
}
