// 운전자 상태 감지 알고리즘
// ─────────────────────────────────────────────────────────
// 파이썬 07-ai-python/18_state_machine.py 의 Flutter 포팅 버전.
//
// [차이점]
//   파이썬: MediaPipe FaceLandmarker 의 478개 랜드마크 사용
//   Flutter: ML Kit FaceDetection 의 FaceContour(눈 윤곽 16점) 사용
//   → 랜드마크 형태는 다르지만 EAR 계산식과 상태 머신 로직은 동일.
//
// [상태 정의]
//   NORMAL     이상 없음
//   DROWSY     눈이 일정 시간 이상 감겨 있음
//   COLLAPSED  쓰러지거나 얼굴이 오래 사라짐

import 'dart:math';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

enum DriverState { normal, drowsy, collapsed }

extension DriverStateLabel on DriverState {
  String get label {
    switch (this) {
      case DriverState.normal:    return '정상';
      case DriverState.drowsy:    return '졸음';
      case DriverState.collapsed: return '위험';
    }
  }
}

// 이번 프레임의 EAR 을 어느 눈의 윤곽에서 얻었는지
//   both  : 두 눈 모두 → 평균 EAR
//   left/right : 한쪽 눈만 윤곽을 얻음 → 그 눈의 EAR 하나로 판정
//   none  : 두 눈 다 못 얻음 → EAR 을 잴 수 없어 졸음 판정 불가
enum EyeSource { none, both, left, right }

extension EyeSourceText on EyeSource {
  bool get available => this != EyeSource.none;

  // 디버그 정보창 표시용
  String get mark {
    switch (this) {
      case EyeSource.both:  return '✓';
      case EyeSource.left:
      case EyeSource.right: return '✓(한쪽)';
      case EyeSource.none:  return '✗';
    }
  }
}

class DrowsyDetector {
  // ── 임계값 (파이썬 18_state_machine.py 와 동일) ───────────────
  final double earThreshold;       // EAR_THRESHOLD     = 0.25
  final double drowsySeconds;      // DROWSY_SECONDS    = 1.49
  final double tiltThresholdDeg;   // TILT_THRESHOLD    = 30.0
  final bool sunglassesMode;
  final double missingSeconds;     // MISSING_SECONDS   = 2.0
  final double dropRatio;          // DROP_RATIO        = 0.25

  // 현재 시각을 돌려주는 함수 — 테스트에서 시간을 흉내 내려고 바꿔 끼울 수 있다.
  final DateTime Function() _clock;

  DrowsyDetector({
    this.earThreshold      = 0.25,
    this.drowsySeconds     = 1.49,
    this.tiltThresholdDeg  = 30.0,
    this.missingSeconds    = 2.0,
    this.dropRatio         = 0.25,
    this.sunglassesMode = false,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  // ── 내부 상태 (파이썬의 메인 루프 변수와 1:1 대응) ─────────────
  DateTime? _eyeClosedStart;     // eye_closed_start
  DateTime? _faceMissingStart;   // face_missing_start
  double?   _prevFaceY;          // prev_face_y

  // 정차 모드 — true 면 졸음(눈 감김) 판정과 타이머를 멈춘다. 쓰러짐은 계속 감지.
  bool drowsyPaused = false;

  // 마지막 프레임 결과 (디버그/UI 표시용)
  double lastEar = 1.0;
  double lastTiltDeg = 0.0;
  bool   lastFaceDetected = false;
  // 이번 프레임에 어느 눈에서 EAR 을 얻었는지 (none 이면 졸음 판정 불가)
  EyeSource lastEyeSource = EyeSource.none;
  // 눈 윤곽을 하나라도 얻었는지
  bool get lastContoursOk => lastEyeSource.available;

  // ── 두 점 사이 유클리드 거리 (파이썬 distance 함수) ───────────
  double _dist(Point<int> a, Point<int> b) {
    final dx = (a.x - b.x).toDouble();
    final dy = (a.y - b.y).toDouble();
    return sqrt(dx * dx + dy * dy);
  }

  // ── EAR 계산 (파이썬 calculate_ear 와 동일한 공식) ─────────────
  //
  //         세로1 + 세로2
  //  EAR = ────────────────
  //         2 × 가로
  //
  // ML Kit FaceContour 의 눈 윤곽 점 16개에서:
  //   - 가로 : 가장 왼쪽 점 ↔ 가장 오른쪽 점
  //   - 세로1 : 가로 1/3 지점의 위/아래 점 거리
  //   - 세로2 : 가로 2/3 지점의 위/아래 점 거리
  // 이 방식으로 파이썬 6랜드마크 EAR 와 같은 의미의 비율을 얻는다.
  //   윤곽이 모자라거나 모양이 깨져 계산할 수 없으면 null (그 눈은 쓰지 않는다).
  double? _calculateEar(List<Point<int>> contour) {
    if (contour.length < 4) return null;

    // x 좌표 기준 정렬 → 가로 양 끝점 확보
    final byX = List<Point<int>>.from(contour)
      ..sort((a, b) => a.x.compareTo(b.x));
    final left  = byX.first;
    final right = byX.last;
    final horizontal = _dist(left, right);
    if (horizontal == 0) return null;

    // 가로 1/3, 2/3 지점 x 좌표
    final x1 = left.x + (right.x - left.x) * 1 ~/ 3;
    final x2 = left.x + (right.x - left.x) * 2 ~/ 3;

    // 위쪽 점 / 아래쪽 점 분리 (수평선 대비 위는 y가 작음)
    final midY = (left.y + right.y) / 2;
    final upper = contour.where((p) => p.y < midY).toList();
    final lower = contour.where((p) => p.y > midY).toList();
    if (upper.isEmpty || lower.isEmpty) return null;

    // 가장 가까운 x 위치의 위/아래 점을 골라서 세로 거리 계산
    Point<int> nearestX(List<Point<int>> list, int targetX) {
      list.sort((a, b) => (a.x - targetX).abs().compareTo((b.x - targetX).abs()));
      return list.first;
    }

    final v1 = _dist(nearestX(upper, x1), nearestX(lower, x1));
    final v2 = _dist(nearestX(upper, x2), nearestX(lower, x2));

    return (v1 + v2) / (2.0 * horizontal);
  }

  // ── 얼굴의 눈 윤곽에서 EAR 읽기 ───────────────────────────────
  //   두 눈 모두 쓸 수 있으면 평균, 한쪽만 쓸 수 있으면 그 눈의 EAR, 둘 다
  //   못 쓰면 ear=null. (EAR 은 눈 하나의 가로세로 비율이라 한 눈만으로도
  //   감김을 판단할 수 있고, 졸음일 때는 두 눈이 함께 감긴다.)
  //   쓸 수 없는 눈의 값(1.0 등)을 평균에 섞지 않는다.
  ({double? ear, EyeSource source}) _readEar(Face? face) {
    if (face == null) return (ear: null, source: EyeSource.none);
    final earL = _calculateEar(
        face.contours[FaceContourType.leftEye]?.points ?? const []);
    final earR = _calculateEar(
        face.contours[FaceContourType.rightEye]?.points ?? const []);
    if (earL != null && earR != null) {
      return (ear: (earL + earR) / 2.0, source: EyeSource.both);
    }
    if (earL != null) return (ear: earL, source: EyeSource.left);
    if (earR != null) return (ear: earR, source: EyeSource.right);
    return (ear: null, source: EyeSource.none);
  }

  // ── EAR 만 계산 (상태머신 부작용 없음) ─────────────────────────
  // 민감도 자동 보정 화면에서 사용한다. 판정(update)과 같은 규칙으로 읽는다.
  //   - 얼굴/눈 윤곽이 없으면 null 반환 (샘플에서 제외)
  //   - update() 와 달리 내부 타이머·이전 위치를 건드리지 않는다.
  double? computeEar(Face? face) => _readEar(face).ear;

  // ── 상태 머신 (파이썬 check_state 와 동일한 로직) ──────────────
  // 이번 프레임에 눈(EAR)이 필요한가. 정차 모드·선글라스 모드에서는 졸음 판정에
  // 눈을 쓰지 않으므로 false → 호출하는 쪽이 눈 윤곽 추출(2단계)을 건너뛸 수 있다.
  bool get needsEyes => !drowsyPaused && !sunglassesMode;

  // face    : 기사 얼굴 (위치·기울기 판정용)
  // eyeFace : 눈 윤곽(EAR)을 읽을 얼굴. 기사 얼굴만 잘라 다시 검출한 결과
  //           (DriverFaceReader 의 2단계). 생략하면 face 에서 윤곽을 읽는다.
  DriverState update(Face? face, {Face? eyeFace}) {
    final now = _clock();
    lastFaceDetected = face != null;

    // 1단계: 얼굴이 보이지 않을 때
    if (face == null) {
      _faceMissingStart ??= now;
      _eyeClosedStart = null;
      lastEar = 0.0;
      lastTiltDeg = 0.0;
      // 얼굴이 없으면 눈 윤곽도 없다. 여기서 비우지 않으면 직전 프레임 값이 남아
      // '얼굴 ✗ 인데 윤곽 ✓' 같은 모순된 표시가 나온다.
      lastEyeSource = EyeSource.none;
      // 일정 시간 지속되면 쓰러짐으로 본다
      if (now.difference(_faceMissingStart!).inMilliseconds >=
          (missingSeconds * 1000)) {
        return DriverState.collapsed;
      }
      return DriverState.normal;
    }

    // 얼굴이 다시 보이면 사라짐 타이머 리셋
    _faceMissingStart = null;

    // ── 눈 감김 판단 ──────────────────────────────────────────────
    // 눈 윤곽 점으로 EAR 을 계산해 설정한 임계값(민감도)과 직접 비교한다.
    //   이 앱의 졸음 판정은 EAR 하나만 쓴다. ML Kit 이 따로 주는 '눈 뜸 확률'
    //   같은 분류 값은 쓰지 않는다 (판정 기준을 우리가 계산한 EAR 로 통일).
    //   ML Kit 은 가장 두드러진 얼굴 하나에만 윤곽을 주므로, 윤곽을 못 얻은
    //   프레임(두 눈 다 못 얻음, lastContoursOk=false)은 눈 뜸으로 보지 않고
    //   감김 타이머를 초기화한다. 한쪽 눈만 얻었다면 그 눈으로 판정한다.
    //   ※ 어느 얼굴에 윤곽을 줄지는 ML Kit 이 정한다. 우리가 고른 '가장 큰 얼굴'
    //     (감지 화면의 기사 얼굴 선택)은 윤곽을 받는다는 보장이 없다. 지금은
    //     minFaceSize 로 작은 얼굴을 미리 걸러 두 얼굴이 겹칠 가능성만 줄인다.
    //   한쪽 눈 윤곽만 얻어도 그 눈의 EAR 로 판정한다 (_readEar 참고).
    final read = _readEar(eyeFace ?? face);
    lastEyeSource = read.source;
    // 윤곽이 하나도 없으면 EAR 을 모르므로 1.0(눈 뜸 값)으로 표시만 해 둔다.
    lastEar = read.ear ?? 1.0;

    // 눈 감김 = EAR 이 임계값 미만 (선글라스 모드에서는 눈을 보지 않는다)
    final eyesClosed = sunglassesMode
        ? false
        : (read.ear != null && read.ear! < earThreshold);

    // 고개 기울기 (Z축 회전 = 좌우 기울기, 파이썬 face_tilt_angle 대응)
    lastTiltDeg = face.headEulerAngleZ ?? 0.0;

    // 얼굴 위치 (Y 좌표) — 얼굴 자체 높이를 기준으로 정규화
    //   같은 화면에서 카메라 해상도와 얼굴 크기가 다양하므로
    //   '얼굴 박스 높이'를 1.0 단위로 삼아 상대 변화량을 잰다.
    final box = face.boundingBox;
    final faceY = box.height > 0 ? box.center.dy / box.height : 0.0;

    // 2단계: 쓰러짐 감지 (3가지 중 하나라도 해당)
    //   (1) 한 프레임 사이 얼굴이 '아래로' dropRatio 만큼 떨어짐
    //       → 앞으로 고꾸라짐 (DROP_RATIO = 0.25)
    //   화면 좌표는 아래로 갈수록 y가 커지므로, (현재 - 직전)이 양수면
    //   얼굴이 아래로 내려간 것이다. 위로 올라가는 움직임(음수)은 무시한다.
    //   → 얼굴을 위아래로 흔드는 정도로는 발동하지 않고, 실제로 푹 수그릴
    //     때만 잡는다.
    if (_prevFaceY != null && (faceY - _prevFaceY!) > dropRatio) {
      _prevFaceY = faceY;
      return DriverState.collapsed;
    }
    _prevFaceY = faceY;

    //   (2) 고개가 30° 이상 기울어짐 → 옆으로 쓰러짐
    if (lastTiltDeg.abs() > tiltThresholdDeg) {
      return DriverState.collapsed;
    }

    // 정차 중(drowsyPaused)에는 눈 감김 타이머를 멈추고 0으로 되돌린다.
    //   → 정차 중 눈을 감고 있다가 '운행 시작'을 눌러도, 그 순간부터
    //     다시 3초를 센다. (쓰러짐 판정은 위에서 이미 끝났으므로 영향 없음)
    if (drowsyPaused) {
      _eyeClosedStart = null;
      return DriverState.normal;
    }

    // 3단계: 졸음 감지 (EAR 로 판단)
    if (eyesClosed) {
      _eyeClosedStart ??= now;
      final closedMs = now.difference(_eyeClosedStart!).inMilliseconds;
      if (closedMs >= drowsySeconds * 1000) {
        return DriverState.drowsy;
      }
    } else {
      _eyeClosedStart = null;
    }

    return DriverState.normal;
  }

  // 화면 전환 시 상태 초기화
  void reset() {
    _eyeClosedStart = null;
    _faceMissingStart = null;
    _prevFaceY = null;
    lastEar = 1.0;
    lastTiltDeg = 0.0;
    lastFaceDetected = false;
    lastEyeSource = EyeSource.none;
  }
}
