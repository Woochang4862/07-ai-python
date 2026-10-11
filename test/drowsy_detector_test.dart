import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import 'package:codefair_project/services/drowsy_detector.dart';

// 윤곽 없이 '눈 뜸 확률'만 있는 얼굴을 만든다 (윤곽 없으면 확률로 판정).
Face _face({double eyeOpen = 1.0, double tilt = 0.0}) => Face(
      boundingBox: const Rect.fromLTWH(100, 100, 200, 200),
      landmarks: {},
      contours: {},
      headEulerAngleZ: tilt,
      leftEyeOpenProbability: eyeOpen,
      rightEyeOpenProbability: eyeOpen,
    );

void main() {
  late DateTime now;
  late DrowsyDetector detector;

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    detector = DrowsyDetector(clock: () => now);
  });

  // 시간을 흘려 보낸 뒤 판정한다
  DriverState step(Face? face, {double afterSeconds = 0}) {
    now = now.add(Duration(milliseconds: (afterSeconds * 1000).round()));
    return detector.update(face);
  }

  group('졸음', () {
    test('눈을 3초 감고 있으면 졸음', () {
      expect(step(_face(eyeOpen: 0.0)), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 2.9), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 0.1), DriverState.drowsy);
    });

    test('중간에 눈을 뜨면 타이머가 0으로 돌아간다', () {
      step(_face(eyeOpen: 0.0));
      step(_face(eyeOpen: 0.0), afterSeconds: 2.5);
      expect(step(_face(eyeOpen: 1.0), afterSeconds: 0.1), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 0.1), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 2.5), DriverState.normal);
    });
  });

  group('정차 모드(drowsyPaused)', () {
    test('정차 중에는 눈을 오래 감고 있어도 졸음이 아니다', () {
      detector.drowsyPaused = true;
      step(_face(eyeOpen: 0.0));
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 10), DriverState.normal);
    });

    test('정차를 풀면 그 순간부터 3초를 새로 센다', () {
      detector.drowsyPaused = true;
      step(_face(eyeOpen: 0.0));
      step(_face(eyeOpen: 0.0), afterSeconds: 10);

      detector.drowsyPaused = false;
      // 풀린 직후에는 바로 졸음이 되면 안 된다 (정차 중 감은 시간이 쌓이지 않음)
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 0.1), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 2.8), DriverState.normal);
      expect(step(_face(eyeOpen: 0.0), afterSeconds: 0.2), DriverState.drowsy);
    });

    test('정차 중에도 고개가 30도 넘게 기울면 쓰러짐', () {
      detector.drowsyPaused = true;
      expect(step(_face(tilt: 40)), DriverState.collapsed);
    });

    test('정차 중에도 얼굴이 2초 사라지면 쓰러짐', () {
      detector.drowsyPaused = true;
      expect(step(null), DriverState.normal);
      expect(step(null, afterSeconds: 2.0), DriverState.collapsed);
    });
  });

  group('쓰러짐', () {
    test('얼굴이 2초 이상 안 보이면 쓰러짐, 1.9초면 아직 정상', () {
      expect(step(null), DriverState.normal);
      expect(step(null, afterSeconds: 1.9), DriverState.normal);
      expect(step(null, afterSeconds: 0.1), DriverState.collapsed);
    });

    test('고개가 30도 넘게 기울면 쓰러짐', () {
      expect(step(_face(tilt: 31)), DriverState.collapsed);
      expect(step(_face(tilt: -31)), DriverState.collapsed);
      expect(step(_face(tilt: 10)), DriverState.normal);
    });
  });
}
