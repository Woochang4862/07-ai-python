# CLAUDE.md — Sleepless (한국코드페어 출품작)

버스 운전기사 졸음·위험상황 감지 앱. Flutter, 앱 이름 "Sleepless", 패키지 `codefair_project`.
접수 마감 2026-05-25 (README 기준). 대화 언어는 한국어.

## 기술 스택 (README와 다름 — 실제 구현 기준)
- **AI는 Teachable Machine이 아니다.** Google ML Kit 얼굴 인식(`google_mlkit_face_detection`)으로 눈 윤곽 → EAR(눈 종횡비) 계산 + 눈 뜸 확률 병행. Python 연동 없음, Flutter 단독.
- 카메라 `camera`, 경고음 `audioplayers`, 음성 `flutter_tts`, 저장 `shared_preferences`,
  GPS `geolocator`, 가속도 `sensors_plus`, 화면유지 `wakelock_plus`, 전화/지도 `url_launcher`.
- SDK: Dart ^3.10.1 (Flutter 3.38 이상). Android: Java 17, Gradle 8.14, AGP 8.11.1, Kotlin 2.2.20.

## 구조 (lib/, 약 3,200줄)
- `main.dart` — SleeplessApp → HomeScreen
- `screens/home_screen` 메뉴 / `detection_screen`(1127줄, 핵심) / `history_screen` / `settings_screen` / `calibration_screen`(EAR 자동 보정)
- `services/drowsy_detector` — 상태머신 NORMAL / DROWSY / COLLAPSED
  - 졸음: 눈 감김 3초. 눈 감김 = (EAR < 임계값) OR (눈 뜸 확률 < 0.4)
  - 쓰러짐: 얼굴 2초 사라짐 / 고개 기울기 30° 초과 / 프레임 간 얼굴이 아래로 0.25 이상 하락
- `services/movement_watcher` — 정차 모드 중에만 GPS 감시. 15km/h 이상 연속 3회(정확도 50m 초과 값 무시, speedAccuracy 차감) → 정차 모드 자동 해제
- `services/session_summary` — 감지 한 번 동안의 졸음/쓰러짐 시간·충격·승객 알림·정차 시간 집계(순수 로직, 테스트 있음). 감지 화면 뒤로 가기 → `screens/session_summary_screen` 요약 표시(저장 안 함)
- `services/impact_service` — userAccelerometer 크기 15 m/s²(≈1.5G) 이상 = 충격, 3초 쿨다운
- `services/rest_area_service` — `assets/data/rest_areas.csv`(졸음쉼터 253곳) 최근접 검색, 119용 위치 문장 생성
- `services/storage` — 설정/기록(최근 100건)
- `utils/face_image_converter` — CameraImage → ML Kit InputImage (Android NV21 / iOS BGRA)

## 구현 완료 기능
졸음·쓰러짐 감지, 기사 얼굴만 선택(가장 큰 얼굴, 화면 면적 4% 미만이면 무시),
경고음 반복+진동+잠 깨우는 TTS 안내, 졸음쉼터 안내(경보 해제 후 3분간 바, 카카오맵 연동),
쓰러짐 3초 → 승객용 긴급 화면+119 버튼+현재 위치, 충격+졸음/쓰러짐 → 10초 카운트다운 후 119 통화화면
(자동 발신 안 함, 오신고 방지), 감지 기록, 설정(민감도 슬라이더/소리/선글라스 모드/개발자 옵션),
정차 모드(감지 화면 왼쪽 위 토글 버튼, 기사가 직접 누름 — 졸음 경고·눈 감김 타이머만 멈추고 쓰러짐은 유지, 저장 안 함).
정차 중 GPS 로 주행 재개가 확인되면 자동 해제(GPS 기반 '정차 진입'은 없음). 앱 백그라운드 복귀 시 카메라 재시작.
실험: 민감도 자동 보정.

## 현재 상황
- iPhone 테스트에서 **Samsung Galaxy(Android)** 테스트로 전환 중. PC는 Windows (`C:\Users\Coding\Desktop\06-codefair-project`), 터미널은 Warp + Claude CLI.
- **git 저장소가 아님** (.git 없음). 첫 작업으로 `git init` + 커밋 권장.
- 아직 한 번도 빌드/실행을 확인하지 못함 (이전 세션 환경에 Flutter 없었음). 아래 내용은 코드 읽기 기반 판단.

## 해야 할 일 (우선순위 순)
1. `git init` + 첫 커밋.
2. 개발 환경: Android Studio + SDK Platform/Build-Tools/Command-line Tools, Samsung USB Driver,
   Windows 개발자 모드, `flutter doctor --android-licenses`, `flutter doctor`. NDK는 첫 빌드 때 자동 설치(오래 걸림).
   갤럭시: USB 디버깅 ON, 자동 차단(Auto Blocker) OFF, 컴퓨터 허용. `flutter devices` 확인.
3. 코드 수정 (갤럭시 첫 실행 전):
   - **TTS iOS 전용 호출 보호**: `detection_screen.dart` `_initialize()`의 `setSharedInstance(true)`,
     `setIosAudioCategory(...)`를 `Platform.isIOS`로 감싸거나 try/catch. 예외 시 카메라 초기화가 중단되어
     "카메라 준비 중..."에서 멈출 수 있음 (미검증 추정, 수정 비용 낮음).
   - **세로 고정**: 회전 보정이 sensorOrientation만 사용(세로 가정). `AndroidManifest.xml` activity에
     `android:screenOrientation="portrait"` 또는 `SystemChrome.setPreferredOrientations`. 가로 거치가 필요하면 보정 코드 별도 구현.
   - **GPS 정차 시 쓰러짐 감지가 꺼지는 버그**: `_onCameraFrame`에서 정차 중이면 상태를 무조건 normal로 만듦.
     README는 "졸음 경고만 끈다"이므로 `drowsy`만 무시하고 `collapsed`는 유지해야 함.
   - `test/widget_test.dart`는 기본 템플릿(`MyApp`, 카운터)이라 컴파일 실패. 삭제하거나 SleeplessApp 스모크 테스트로 교체.
4. 갤럭시 실행(`flutter run`): 카메라 권한, 얼굴 인식, 경고음, TTS(한국어), 위치 권한, 가속도 확인.
5. 검증: 졸음/쓰러짐 판정, 민감도 보정, 정차 버튼, 충격 기준값 실차 측정(현재 15 m/s²는 미측정 추정값).
6. 문서: README(Teachable Machine/Python 서술, 빈 체크리스트, "experimental-feature 브랜치" 언급이 사실과 다름) 및
   발표 자료를 실제 구현(ML Kit + EAR)에 맞게 수정. `assets/sounds/README.md`는 alert.mp3라 했으나 실제는 alert.wav/danger.wav.

## 갤럭시 테스트 주의사항
- 경고음은 `AndroidUsageType.alarm` → **알람 볼륨**을 따름. TTS는 미디어 볼륨. 둘 다 확인.
- 삼성 TTS 한국어 데이터가 없으면 설정에서 설치. 절전/배터리 최적화가 장시간 감지를 멈출 수 있음 → 충전 + 최적화 제외.
- 119는 `tel:119`로 통화 화면까지만 열림(Android도 자동 발신 불가).
- iOS 설정(Info.plist 등)은 건드릴 필요 없음.

## 알려진 사소한 문제
- `detection_screen.dart` 충격 테스트 버튼 주석은 "10초"인데 실제 `_impactWindow`는 5초.
- 기록 필드는 `ear` 하나로 정리됨 (예전 기록의 `left` 키는 읽을 때 호환).

## 작업 규칙
- 코드 주석·UI 문구는 기존처럼 한국어. 기존 스타일(상세한 한국어 주석) 유지.
- 119 자동 발신 금지(오신고 과태료 위험). 사람이 마지막 버튼을 누르는 흐름 유지.
- 정차 모드는 기사가 직접 켠 경우에만 졸음 경고를 끈다. 앱 시작 시 항상 "운행 중"(감지 ON)으로 시작하는 안전 우선 원칙 유지.
