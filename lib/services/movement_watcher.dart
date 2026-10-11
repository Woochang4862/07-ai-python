// 주행 감지기 (정차 모드 자동 해제용)
// ─────────────────────────────────────────────────────────
// 기사가 '정차 중'을 눌러 두었는데 버스가 다시 달리기 시작하면,
// 졸음 감지가 꺼진 채로 달리는 위험한 상황이 된다.
// 그래서 정차 모드 동안만 GPS 속도를 지켜보다가, 확실히 달리고 있다고
// 판단되면 onDriving 으로 알려 정차 모드를 풀게 한다.
//
// [GPS 오차를 고려한 판정]
//   - 정지해 있어도 GPS 는 1~3km/h 정도 떨린다 → 속도 기준을 넉넉히 높게(15km/h)
//   - 순간적으로 튀는 값 하나로 해제되지 않게 '연속 3회' 이상일 때만 인정
//   - 위치 정확도가 나쁜 값(accuracy 50m 초과)은 버린다 (터널 입구·실내 등)
//   - 속도 오차(speedAccuracy)가 보고되면, 오차만큼 뺀 값으로 비교한다
//   - 기준 아래로 떨어진 값이 나오면 연속 횟수를 0 으로 되돌린다
//
// [안전 원칙]
//   - 반대 방향(주행 → 정차 자동 전환)은 하지 않는다. 정차는 사람이 직접 누른다.
//   - GPS 를 못 쓰면 자동 해제도 못 한다. available=false 로 알려
//     화면에서 "수동으로 풀어 주세요" 안내를 띄운다.
//   - 정차 모드 중에만 GPS 를 켜서 배터리를 아낀다.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:geolocator/geolocator.dart';

class MovementWatcher {
  // 이 속도(km/h) 이상이면 '달리는 중'으로 본다.
  // 걷는 속도(약 5km/h)와 GPS 떨림(1~3km/h)보다 확실히 높게 잡았다.
  static const double drivingKmh = 15.0;
  // 이 횟수만큼 연속으로 기준을 넘어야 인정 (1초 간격이면 약 3초)
  static const int requiredConsecutive = 3;
  // 이보다 정확도가 나쁜 위치(m)는 무시
  static const double maxAccuracyMeters = 50.0;

  // 확실히 달리고 있다고 판단되면 한 번 호출된다
  final void Function() onDriving;
  // 상태(GPS 사용 가능 여부 등)가 바뀔 때 호출 — 화면 갱신용
  final void Function()? onStatusChanged;

  MovementWatcher({required this.onDriving, this.onStatusChanged});

  StreamSubscription<Position>? _sub;
  int _count = 0;
  bool _fired = false;

  // ── 외부에서 읽는 상태 ────────────────────────────────────────
  bool available = false;   // GPS 값이 들어오고 있는지
  double speedKmh = 0.0;    // 가장 최근 속도(오차 보정 후, 디버그/표시용)

  Future<void> start() async {
    await stop();
    _count = 0;
    _fired = false;
    available = false;

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        onStatusChanged?.call();
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        onStatusChanged?.call();
        return;
      }

      _sub = Geolocator.getPositionStream(locationSettings: _settings())
          .listen(_onPosition, onError: (_) {
        available = false;
        onStatusChanged?.call();
      });
    } catch (_) {
      available = false;
      onStatusChanged?.call();
    }
  }

  void _onPosition(Position pos) {
    // 위치 정확도가 나쁜 값은 판단에 쓰지 않는다 (연속 횟수도 건드리지 않음)
    if (pos.accuracy.isFinite && pos.accuracy > maxAccuracyMeters) return;

    if (!available) {
      available = true;
      onStatusChanged?.call();
    }

    // 속도(m/s) → km/h. 음수·NaN 은 '모름'이라 0 으로 본다.
    var mps = (pos.speed.isNaN || pos.speed < 0) ? 0.0 : pos.speed;
    // 기기가 속도 오차를 알려 주면, 그만큼 뺀 보수적인 값으로 비교한다
    final err = pos.speedAccuracy;
    if (err.isFinite && err > 0) mps = (mps - err).clamp(0.0, double.infinity);
    speedKmh = mps * 3.6;

    if (speedKmh >= drivingKmh) {
      _count++;
      if (_count >= requiredConsecutive && !_fired) {
        _fired = true; // 한 번만 알린다
        onDriving();
      }
    } else {
      _count = 0;
    }
  }

  // 1초 간격으로 계속 받는다. iOS 는 정차 중에도 자동 일시정지하지 않게 한다.
  LocationSettings _settings() {
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        activityType: ActivityType.automotiveNavigation,
        pauseLocationUpdatesAutomatically: false,
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
    );
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _count = 0;
    speedKmh = 0.0;
  }
}
