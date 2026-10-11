# 경고음 파일

감지 화면에서 아래 두 파일을 재생한다. (`pubspec.yaml`의 assets 에 등록되어 있다)

| 파일 | 사용처 |
|------|--------|
| `alert.wav`  | 졸음(DROWSY) — 단일 비프 반복 |
| `danger.wav` | 쓰러짐(COLLAPSED) — 3연속 비프 반복 |

## 교체 방법

1. 짧은(1~2초) 경고음을 같은 이름(`alert.wav` / `danger.wav`)으로 이 폴더에 덮어쓴다.
2. 다른 파일 형식(mp3 등)을 쓰려면 `lib/screens/detection_screen.dart`의
   `sounds/alert.wav`, `sounds/danger.wav` 경로도 함께 바꾼다.
3. `flutter pub get` 후 다시 실행한다.

## 추천 사이트

- https://pixabay.com/sound-effects/search/alarm/ (저작권 무료)
- https://freesound.org/

## 참고

- Android에서는 `AndroidUsageType.alarm`으로 재생하므로 **알람 볼륨**을 따른다.
- 파일이 없으면 경고음만 울리지 않고 앱은 계속 동작한다.
