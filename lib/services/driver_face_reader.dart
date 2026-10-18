// 기사 얼굴 찾기 + 눈 윤곽 추출 (2단계)
// ─────────────────────────────────────────────────────────
// 카메라에 얼굴이 둘 이상 보여도 '화면에서 가장 많은 픽셀을 차지하는 얼굴'
// (= 카메라에 가장 가까운 기사)의 눈 윤곽으로 EAR 을 계산하기 위한 파이프라인.
//
//   1단계  전체 프레임에서 얼굴 위치만 찾는다 (윤곽 끔 → 가볍다)
//          → 얼굴 상자 면적이 가장 큰 얼굴을 기사로 고른다.
//   2단계  기사 얼굴 영역만 잘라 낸 이미지에서 다시 검출하며 눈 윤곽을 켠다.
//          → 잘라 낸 이미지에는 기사 얼굴이 사실상 하나뿐이라, ML Kit 이
//            윤곽을 그 얼굴에 준다.
//   EAR 은 이 윤곽 점으로 앱(DrowsyDetector)이 직접 계산한다.
//
// 왜 두 번 하나:
//   ML Kit 은 여러 얼굴 중 '가장 두드러진 하나'에만 윤곽을 주는데, 그 기준을
//   우리가 정할 수 없다. 한 번에 처리하면 기사가 아닌 얼굴이 윤곽을 받거나
//   기사 얼굴이 윤곽을 못 받을 수 있다.
//
// ML Kit 이 따로 주는 '눈 뜸 확률' 같은 분류 값은 쓰지 않는다 (분류 꺼 둠).

import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../utils/face_image_converter.dart';

// 한 프레임을 처리한 결과
class DriverFaceReading {
  // 기사 얼굴 (위치·기울기용). 기사로 볼 얼굴이 없으면 null.
  final Face? face;
  // 잘라 낸 이미지에서 얻은 얼굴 — 눈 윤곽(EAR 계산용)이 들어 있다. 못 얻으면 null.
  final Face? eyeFace;
  // 기사 후보 얼굴의 화면 대비 면적 비율 (디버그 표시용, 얼굴이 없으면 0)
  final double sizeRatio;

  const DriverFaceReading({this.face, this.eyeFace, this.sizeRatio = 0.0});
}

class DriverFaceReader {
  // 가장 큰 얼굴이 화면 면적의 이 비율 미만이면 '기사 없음'(멀리 있는 승객뿐)으로 본다.
  final double minDriverAreaRatio;
  // 얼굴 상자를 사방으로 이만큼 넓혀서 자른다 (눈·이마·턱이 잘리지 않게 여유)
  final double cropMargin;

  DriverFaceReader({
    double minFaceSize = 0.15,
    this.minDriverAreaRatio = 0.04,
    this.cropMargin = 0.3,
  })  : _finder = FaceDetector(
          options: FaceDetectorOptions(
            // 1단계: 위치만. 윤곽·분류는 모두 끈다.
            enableContours: false,
            enableClassification: false,
            performanceMode: FaceDetectorMode.fast,
            // 너무 작은 얼굴(먼 승객·노이즈)은 처음부터 걸러 낸다.
            minFaceSize: minFaceSize,
          ),
        ),
        _contourDetector = FaceDetector(
          options: FaceDetectorOptions(
            // 2단계: 잘라 낸 이미지에서 눈 윤곽만 얻는다.
            enableContours: true,
            enableClassification: false,
            performanceMode: FaceDetectorMode.fast,
          ),
        );

  final FaceDetector _finder;
  final FaceDetector _contourDetector;

  // 프레임 하나를 읽는다.
  //   needEyes=false 면 2단계를 건너뛴다 (정차 모드·선글라스 모드에서는 EAR 이
  //   필요 없으므로 계산·배터리를 아낀다).
  Future<DriverFaceReading> read(
    CameraImage image,
    CameraDescription camera, {
    bool needEyes = true,
  }) async {
    final input = toInputImage(image, camera);
    if (input == null) return const DriverFaceReading();

    // 1단계: 얼굴 위치 찾기 → 기사 고르기
    final faces = await _finder.processImage(input);
    final picked = pickDriver(
      faces,
      imageWidth: image.width,
      imageHeight: image.height,
      minAreaRatio: minDriverAreaRatio,
    );
    final driver = picked.face;
    if (driver == null || !needEyes) {
      return DriverFaceReading(face: driver, sizeRatio: picked.ratio);
    }

    // 2단계: 기사 얼굴만 잘라 내서 눈 윤곽 얻기
    final crop = cropToInputImage(
      image,
      camera,
      driver.boundingBox,
      margin: cropMargin,
    );
    Face? eyeFace;
    if (crop != null) {
      final cropped = await _contourDetector.processImage(crop);
      eyeFace = largestFace(cropped);
    }
    return DriverFaceReading(
      face: driver,
      eyeFace: eyeFace,
      sizeRatio: picked.ratio,
    );
  }

  Future<void> close() async {
    await _finder.close();
    await _contourDetector.close();
  }

  // ── 순수 함수 (테스트용으로 분리) ─────────────────────────────

  // 얼굴 상자 면적이 가장 큰 얼굴. 없으면 null.
  static Face? largestFace(List<Face> faces) {
    if (faces.isEmpty) return null;
    Face best = faces.first;
    double bestArea = _area(best);
    for (final f in faces.skip(1)) {
      final a = _area(f);
      if (a > bestArea) {
        best = f;
        bestArea = a;
      }
    }
    return best;
  }

  // 기사 고르기: 가장 큰 얼굴을 기사로 본다.
  //   - 기사 = 카메라(거치 폰)에 가장 가까운 사람 = 화면에서 가장 큰 얼굴
  //   - 가장 큰 얼굴조차 화면 면적의 minAreaRatio 미만이면 '기사 없음(null)'.
  //     → 기사가 쓰러져 사라지고 뒤 승객만 보이는 경우 쓰러짐 감지가 작동한다.
  //   - 면적으로 비교하므로 카메라 회전(가로/세로)과 무관하다.
  static ({Face? face, double ratio}) pickDriver(
    List<Face> faces, {
    required int imageWidth,
    required int imageHeight,
    required double minAreaRatio,
  }) {
    final biggest = largestFace(faces);
    if (biggest == null) return (face: null, ratio: 0.0);
    final imageArea = (imageWidth * imageHeight).toDouble();
    final ratio = imageArea > 0 ? _area(biggest) / imageArea : 0.0;
    if (ratio < minAreaRatio) return (face: null, ratio: ratio);
    return (face: biggest, ratio: ratio);
  }

  static double _area(Face f) => f.boundingBox.width * f.boundingBox.height;
}
