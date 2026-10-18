import 'dart:io' show Platform;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' show Rect;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart' show Size;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

// 카메라가 주는 CameraImage를 ML Kit이 받을 수 있는 InputImage로 변환한다.
//
// 플랫폼마다 픽셀 형식이 달라서 분기가 필요하다:
//   - Android : NV21 (단일 plane)
//   - iOS     : BGRA8888 (단일 plane)
//
// 변환에 실패하면 null을 돌려준다 (해당 프레임은 건너뛴다).
InputImage? toInputImage(CameraImage image, CameraDescription camera) {
  // 1) 카메라 회전값 → ML Kit이 이해하는 회전값으로
  final rotation = InputImageRotationValue.fromRawValue(camera.sensorOrientation);
  if (rotation == null) return null;

  // 2) 픽셀 포맷
  final format = InputImageFormatValue.fromRawValue(image.format.raw);
  if (format == null) return null;

  // 3) 플랫폼별 허용 포맷만 통과
  if (Platform.isAndroid && format != InputImageFormat.nv21) return null;
  if (Platform.isIOS && format != InputImageFormat.bgra8888) return null;
  if (image.planes.length != 1) return null;

  final plane = image.planes.first;
  return InputImage.fromBytes(
    bytes: plane.bytes,
    metadata: InputImageMetadata(
      size: Size(image.width.toDouble(), image.height.toDouble()),
      rotation: rotation,
      format: format,
      bytesPerRow: plane.bytesPerRow,
    ),
  );
}

// ─────────────────────────────────────────────────────────────
// 얼굴 영역 자르기
//
// 기사 얼굴 영역만 잘라 낸 이미지를 ML Kit 에 다시 넣으면, 그 얼굴이 이미지의
// 유일한(가장 두드러진) 얼굴이 되어 눈 윤곽을 반드시 받을 수 있다.
// (ML Kit 은 여러 얼굴 중 '가장 두드러진 하나'에만 윤곽을 주고, 그 기준은 우리가
//  정할 수 없기 때문이다.)
//
// [좌표계 주의]
//   ML Kit 이 돌려주는 얼굴 상자는 '똑바로 세운(upright)' 이미지 기준이다.
//   카메라 원본 버퍼는 센서 방향 그대로라서(예: 전면 카메라는 270° 돌아가 있음)
//   상자를 원본 버퍼 좌표로 되돌려서 잘라야 한다. 회전값은 ML Kit 과 같은
//   뜻이다: "원본을 시계 방향으로 이만큼 돌리면 똑바로 선다".
// ─────────────────────────────────────────────────────────────

// 원본 버퍼 안의 사각형 (left/top 포함, width/height 만큼)
class RawRect {
  final int left;
  final int top;
  final int width;
  final int height;
  const RawRect(this.left, this.top, this.width, this.height);

  @override
  bool operator ==(Object other) =>
      other is RawRect &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'RawRect($left, $top, ${width}x$height)';
}

// '똑바로 세운 이미지' 기준 사각형 → 원본 버퍼(width x height) 기준 사각형.
//   margin : 상자를 사방으로 이 비율만큼 넓혀서 자른다 (얼굴 주변 여유).
// NV21 의 색 정보가 2x2 픽셀 단위라서 위치·크기를 짝수로 맞춘다.
RawRect uprightRectToRaw({
  required Rect rect,
  required int rotationDegrees,
  required int width,
  required int height,
  double margin = 0.3,
}) {
  final swap = rotationDegrees == 90 || rotationDegrees == 270;
  final uw = (swap ? height : width).toDouble(); // 똑바로 세운 이미지의 폭
  final uh = (swap ? width : height).toDouble();

  // 여유를 주고, 이미지 밖으로 나가지 않게 자른다
  final mx = rect.width * margin;
  final my = rect.height * margin;
  final l = (rect.left - mx).clamp(0.0, uw);
  final t = (rect.top - my).clamp(0.0, uh);
  final r = (rect.right + mx).clamp(0.0, uw);
  final b = (rect.bottom + my).clamp(0.0, uh);

  // 모서리 두 개를 원본 좌표로 옮긴다 (연속 좌표 기준)
  //   시계 방향 90°  : 원본 (x, y) → 똑바로 (H - y, x)   ⇒ 역: x = v,     y = H - u
  //   시계 방향 180° : 원본 (x, y) → 똑바로 (W - x, H - y) ⇒ 역: x = W - u, y = H - v
  //   시계 방향 270° : 원본 (x, y) → 똑바로 (y, W - x)   ⇒ 역: x = W - v, y = u
  (double, double) toRaw(double u, double v) {
    switch (rotationDegrees) {
      case 90:
        return (v, height - u);
      case 180:
        return (width - u, height - v);
      case 270:
        return (width - v, u);
      default:
        return (u, v);
    }
  }

  final (x1, y1) = toRaw(l, t);
  final (x2, y2) = toRaw(r, b);
  var left = (x1 < x2 ? x1 : x2).floor();
  var top = (y1 < y2 ? y1 : y2).floor();
  var right = (x1 > x2 ? x1 : x2).ceil();
  var bottom = (y1 > y2 ? y1 : y2).ceil();

  // 짝수 정렬 (왼쪽/위는 내리고, 오른쪽/아래는 올린다) + 이미지 안으로
  left = (left - (left & 1)).clamp(0, width);
  top = (top - (top & 1)).clamp(0, height);
  right = (right + (right & 1)).clamp(0, width);
  bottom = (bottom + (bottom & 1)).clamp(0, height);

  return RawRect(left, top, right - left, bottom - top);
}

// NV21 (Y 평면 + VU 교차 평면) 에서 사각형을 잘라 새 버퍼로 만든다.
//   stride : 한 줄의 바이트 수 (Y 평면 기준, 보통 width). VU 평면도 같은 stride.
//   사각형의 left/top/width/height 는 모두 짝수여야 한다.
Uint8List cropNv21(Uint8List src, int stride, int srcHeight, RawRect rc) {
  final cw = rc.width;
  final ch = rc.height;
  final out = Uint8List(cw * ch + cw * (ch ~/ 2));

  // Y 평면: 줄 단위 복사
  for (var row = 0; row < ch; row++) {
    final from = (rc.top + row) * stride + rc.left;
    out.setRange(row * cw, row * cw + cw, src, from);
  }
  // VU 평면: 세로로 절반 줄 수, 가로는 같은 바이트 수 (V,U 한 쌍이 픽셀 2개 분량)
  final uvStart = stride * srcHeight;
  for (var row = 0; row < ch ~/ 2; row++) {
    final from = uvStart + ((rc.top ~/ 2) + row) * stride + rc.left;
    out.setRange(cw * ch + row * cw, cw * ch + row * cw + cw, src, from);
  }
  return out;
}

// BGRA8888 (한 픽셀 4바이트) 에서 사각형을 잘라 새 버퍼로 만든다.
Uint8List cropBgra(Uint8List src, int stride, RawRect rc) {
  final rowBytes = rc.width * 4;
  final out = Uint8List(rowBytes * rc.height);
  for (var row = 0; row < rc.height; row++) {
    final from = (rc.top + row) * stride + rc.left * 4;
    out.setRange(row * rowBytes, row * rowBytes + rowBytes, src, from);
  }
  return out;
}

// 얼굴 상자(똑바로 세운 이미지 기준)를 잘라 ML Kit 에 넣을 InputImage 로 만든다.
// 실패하면 null (해당 프레임은 눈 윤곽 없이 처리된다).
InputImage? cropToInputImage(
  CameraImage image,
  CameraDescription camera,
  Rect uprightBox, {
  double margin = 0.3,
}) {
  final rotation =
      InputImageRotationValue.fromRawValue(camera.sensorOrientation);
  if (rotation == null) return null;
  final format = InputImageFormatValue.fromRawValue(image.format.raw);
  if (format == null) return null;
  if (image.planes.length != 1) return null;

  final plane = image.planes.first;
  final rc = uprightRectToRaw(
    rect: uprightBox,
    rotationDegrees: camera.sensorOrientation,
    width: image.width,
    height: image.height,
    margin: margin,
  );
  // 너무 작게 잘리면 얼굴로 쓸 수 없다
  if (rc.width < 16 || rc.height < 16) return null;

  final Uint8List bytes;
  final int bytesPerRow;
  if (Platform.isAndroid && format == InputImageFormat.nv21) {
    // 원본이 줄 끝에 여백을 둔 경우까지 고려해 stride 로 읽는다
    final need = plane.bytesPerRow * image.height * 3 ~/ 2;
    if (plane.bytes.length < need) return null;
    bytes = cropNv21(plane.bytes, plane.bytesPerRow, image.height, rc);
    bytesPerRow = rc.width;
  } else if (Platform.isIOS && format == InputImageFormat.bgra8888) {
    bytes = cropBgra(plane.bytes, plane.bytesPerRow, rc);
    bytesPerRow = rc.width * 4;
  } else {
    return null;
  }

  return InputImage.fromBytes(
    bytes: bytes,
    metadata: InputImageMetadata(
      // 잘라 낸 원본 버퍼의 크기. 회전값은 원본과 같다(같은 방향으로 잘랐으므로).
      size: Size(rc.width.toDouble(), rc.height.toDouble()),
      rotation: rotation,
      format: format,
      bytesPerRow: bytesPerRow,
    ),
  );
}
