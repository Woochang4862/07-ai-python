// 충격(급가속·급감속) 감지 서비스
// ─────────────────────────────────────────────────────────
// 주행 중 가속도가 갑자기 크게 변하는 순간을 잡는다.
// 졸음·쓰러짐 판정과 '같이' 잡히면 이미 사고가 났을 가능성이 크다.
//
// [왜 userAccelerometer 인가]
//   accelerometer 는 중력(9.8)이 항상 섞여 있어 기준을 잡기 어렵다.
//   userAccelerometer 는 중력을 뺀 '기기가 실제로 받은 가속도'라서
//   멈춰 있으면 0 에 가깝고, 급제동·충돌 때만 값이 크게 튄다.
//
// [기준값]
//   _defaultThreshold = 15 m/s² ≈ 1.5G.
//   급정거가 대략 0.6~0.8G 라서 그보다 확실히 큰 값으로 잡았다.
//   실제 차에서 재 보고 조정해야 하는 값이다. (아직 실차 측정 전)

import 'dart:async';
import 'dart:math' show sqrt;

import 'package:sensors_plus/sensors_plus.dart';

class ImpactService {
  // 이 값(m/s²)을 넘으면 충격으로 본다
  final double thresholdMps2;

  // 충격을 감지하면 호출된다.
  //   magnitude : 가속도 크기(m/s²)
  //   simulated : 테스트 버튼으로 만든 것인지 (기록에 구분해 남기기 위함)
  final void Function(double magnitude, bool simulated) onImpact;

  ImpactService({this.thresholdMps2 = 15.0, required this.onImpact});

  StreamSubscription<UserAccelerometerEvent>? _sub;

  // 한 번의 충격에서 값이 여러 번 튀므로, 이 시간 안의 중복은 무시한다
  static const Duration _cooldown = Duration(seconds: 3);

  // ── 외부에서 읽는 상태 ────────────────────────────────────────
  double lastMagnitude = 0.0;  // 가장 최근 가속도 크기 (디버그 표시용)
  double peakMagnitude = 0.0;  // 감지 화면에 있는 동안의 최대값
  DateTime? lastImpactAt;      // 마지막으로 충격이라고 본 시각
  bool available = false;      // 센서가 동작 중인지

  void start() {
    try {
      _sub = userAccelerometerEventStream(
        samplingPeriod: SensorInterval.gameInterval, // 약 20ms 간격
      ).listen(
        (e) {
          final m = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
          lastMagnitude = m;
          if (m > peakMagnitude) peakMagnitude = m;
          if (m < thresholdMps2) return;

          final now = DateTime.now();
          if (lastImpactAt != null &&
              now.difference(lastImpactAt!) < _cooldown) {
            return; // 같은 충격의 잔진동
          }
          lastImpactAt = now;
          onImpact(m, false);
        },
        onError: (_) {
          available = false; // 센서 없는 기기
        },
        cancelOnError: true,
      );
      available = true;
    } catch (_) {
      available = false;
    }
  }

  // 테스트용 — 실제 충격 없이 감지된 것처럼 만든다 (디버그 버튼에서 호출)
  void simulate() {
    lastImpactAt = DateTime.now();
    onImpact(thresholdMps2, true);
  }

  // 충격이 이 시간 안에 있었는지 (졸음·쓰러짐과 겹쳐 보는 데 쓴다)
  bool hadImpactWithin(Duration window) {
    final at = lastImpactAt;
    if (at == null) return false;
    return DateTime.now().difference(at) <= window;
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}
