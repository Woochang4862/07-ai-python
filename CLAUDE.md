# CLAUDE.md — Sleepless (한국코드페어 출품작)

버스 운전기사 졸음·위험상황 감지 앱. Flutter, 앱 이름 "Sleepless", 패키지 `codefair_project`.
접수 마감 2026-05-25 (README 기준). 대화 언어는 한국어.

## 기술 스택 (README와 다름 — 실제 구현 기준)
- **AI는 Teachable Machine이 아니다.** Google ML Kit 얼굴 인식(`google_mlkit_face_detection`)으로 눈 윤곽 → EAR(눈 종횡비) 직접 계산. **졸음 판정은 EAR 만 쓴다** (ML Kit 의 '눈 뜸 확률' 등 분류 값은 의도적으로 배제 — 출품작의 판정 기준을 EAR 로 통일, 2026-10-18 사용자 결정). Python 연동 없음, Flutter 단독.
- 카메라 `camera`, 경고음 `audioplayers`, 음성 `flutter_tts`, 저장 `shared_preferences`,
  GPS `geolocator`, 가속도 `sensors_plus`, 화면유지 `wakelock_plus`, 전화/지도 `url_launcher`.
- SDK: Dart ^3.10.1 (Flutter 3.38 이상). Android: Java 17, Gradle 8.14, AGP 8.11.1, Kotlin 2.2.20.

## 구조 (lib/)
- `main.dart` — SleeplessApp → HomeScreen
- `screens/home_screen` 메뉴 / `detection_screen`(1127줄, 핵심) / `history_screen` / `settings_screen` / `calibration_screen`(EAR 자동 보정)
- `services/driver_face_reader` — **2단계 검출**: ①전체 프레임에서 얼굴 위치만(윤곽·분류 끔) → 면적 최대 얼굴=기사(4% 미만이면 없음) ②기사 얼굴만 잘라(여유 30%) 다시 검출하며 윤곽 켬 → 그 `eyeFace`의 윤곽으로 EAR 계산. ML Kit 은 윤곽을 "가장 두드러진 하나"에만 주고 기준을 못 정하므로 한 번에 처리하면 기사가 윤곽을 못 받을 수 있어서 도입. 정차/선글라스 모드(`needsEyes=false`)에서는 2단계 생략. 보정 화면도 같은 파이프라인 사용
- `services/drowsy_detector` — 상태머신 NORMAL / DROWSY / COLLAPSED
  - 졸음: 눈 감김 3초. 눈 감김 = (EAR < 임계값). 예전의 "OR 눈 뜸 확률 < 0.4" 는 슬라이더와 무관하게 경고가 울리는 원인이라 제거했다. 두 눈 윤곽을 다 얻으면 평균, 한쪽만 얻으면 그 눈의 EAR 로 판정(`EyeSource`; 디버그 정보창 "윤곽 ✓(한쪽)"), 둘 다 못 얻은 프레임만 눈 감김으로 보지 않는다("윤곽 ✗"). 얼굴이 없으면 윤곽 표시도 꺼진다.
  - 쓰러짐: 얼굴 2초 사라짐 / 고개 기울기 30° 초과 / 프레임 간 얼굴이 아래로 0.25 이상 하락
- `services/movement_watcher` — 정차 모드 중에만 GPS 감시. 15km/h 이상 연속 3회(정확도 50m 초과 값 무시, speedAccuracy 차감) → 정차 모드 자동 해제
- `services/session_summary` — 감지 한 번 동안의 졸음/쓰러짐 시간·충격·승객 알림·정차 시간 집계(순수 로직, 테스트 있음). 감지 화면 뒤로 가기 → `screens/session_summary_screen` 요약 표시(저장 안 함)
- `services/emergency_message` — **긴급 창 문구 한 곳**. 쓰러짐(3초)과 사고 의심(충격+졸음/쓰러짐)이 같은 창·같은 흐름(열림+카운트다운 10초 → 끝나면 119 통화 화면+신고 안내 문구, 취소 가능)을 쓰고 문장만 달라진다(제목·상세·카운트다운·안내·119 버튼·끄기 버튼 글자·음성). 창은 `_emergencyReason != null` 이면 떠 있고 카운트다운은 그 창의 한 단계(`_emergencyCounting`). 시작은 `_startEmergency(reason)`. 닫는 길은 끄기 버튼(`_onEmergencyDismiss`)뿐 — 얼굴 인식/EAR/판정 상태로 자동 해제 금지. 카운트다운 취소 시 기사가 아직 쓰러져 있으면 카운트다운 없이 신고 안내 단계로 남긴다(같은 카운트다운 재시작 방지). 카운트다운 박스는 `widgets/emergency_countdown_banner` (높이 고정, 한 줄)
- `services/impact_service` — userAccelerometer 크기 15 m/s²(≈1.5G) 이상 = 충격, 3초 쿨다운
- `services/rest_area_service` — `assets/data/rest_areas.csv`(졸음쉼터 253곳) 최근접 검색, 119용 위치 문장 생성
- `services/storage` — 설정/기록(최근 100건)
- `utils/face_image_converter` — CameraImage → ML Kit InputImage (Android NV21 / iOS BGRA) + **얼굴 영역 자르기**(`uprightRectToRaw`: 똑바로 세운 좌표 → 원본 버퍼 좌표, `cropNv21`/`cropBgra`). ML Kit 회전값은 "원본을 시계 방향으로 이만큼 돌리면 똑바로 선다"는 뜻

## 구현 완료 기능
졸음·쓰러짐 감지, 기사 얼굴만 선택(가장 큰 얼굴, 화면 면적 4% 미만이면 무시),
경고음 반복+진동+잠 깨우는 TTS 안내, 졸음쉼터 안내(경보 해제 후 3분간 바, 카카오맵 연동),
쓰러짐 3초 → 승객용 긴급 화면+119 버튼+현재 위치, 충격+졸음/쓰러짐 → 10초 카운트다운 후 119 통화화면
(자동 발신 안 함, 오신고 방지), 감지 기록, 설정(민감도 슬라이더/소리/선글라스 모드/개발자 옵션),
정차 모드(감지 화면 왼쪽 위 토글 버튼, 기사가 직접 누름 — 졸음 경고·눈 감김 타이머만 멈추고 쓰러짐은 유지, 저장 안 함).
정차 중 GPS 로 주행 재개가 확인되면 자동 해제(GPS 기반 '정차 진입'은 없음). 앱 백그라운드 복귀 시 카메라 재시작.
실험: 민감도 자동 보정.

## 현재 상황 (2026-10-11 기준)
- **빌드·설치·실행은 확인됨**: Galaxy A17(SM-A175N, `RFKYA00XNEH`)과 Galaxy S22 Ultra(SM-S908N, `R3CT80CRTGM`)에 디버그 APK 설치·실행 (연결된 기기는 db devices 로 확인), 시작 직후 크래시/에러 로그 없음.
  단, **감지 화면 안의 동작은 사람이 직접 써 보며 확인하지 못했다** (카메라·판정·경보·정차 버튼·GPS 해제·백그라운드 복귀·요약 화면 모두 미검증).
- 자동 검증: `flutter analyze` 이슈 0건, `flutter test` 23개 통과 (판정 로직·집계·쉼터 검색·요약 화면).
- **저장소/경로 (2026-10-18 변경)**: 이 앱은 이제 모노레포 `Woochang4862/seyoung-ai-code-fair`(origin) 안의
  `06-codefair-project/` 폴더에 있다. git 루트는 한 단계 위(`C:\Users\Coding\Desktop\06-codefair-project`)이고,
  Flutter 명령(`flutter run/test/analyze`)은 **이 폴더(`06-codefair-project/06-codefair-project`)에서** 실행한다.
  - 브랜치: `experimental-feature`(정우창 님 원본, 옛 버전)에서 새로 딴 **`sleepless-app`** 에 작업을 옮겼다(미커밋 상태).
    예전 평평한 구조의 작업 이력은 로컬/원격 `main`(`eef72f6`)에 그대로 남아 있다(공통 조상 없는 별개 이력).
  - 원본 대비 바뀐 점: GPS 정차 UI(`speed_service.dart`)를 삭제하고 정차 버튼+`movement_watcher` 로 교체, 졸음쉼터·충격·운행 요약·테스트·문서 추가.
  - 모노레포 `.gitignore` 가 `CLAUDE.md` 를 무시한다 → 이 파일은 디스크에만 있고 `sleepless-app` 에서는 추적되지 않는다.
  - git `user.name`/`user.email` 미설정 → 커밋 때 `-c user.name="Coding" -c user.email="mangchya069@gmail.com"` 로 지정. **push 는 사용자가 요청할 때만** (원격은 팀 공용 저장소).
  - 루트에 남은 `android/ ios/ build/ .dart_tool/` 는 예전 평평한 구조의 빌드 찌꺼기(git 무시). 지워도 되지만 아직 두었다.- 개발 환경(PC, Windows 11): Flutter 3.47.7 → `C:\src\flutter` (PATH 등록, 새 터미널부터 적용), Android SDK `%LOCALAPPDATA%\Android\Sdk`
  (cmdline-tools, platform-tools, NDK 28.2.13676358 설치됨), **JDK 17**(Temurin) 설치 후 `flutter config --jdk-dir` 로 지정.
  시스템/Android Studio 기본 JDK 는 25 라서 Gradle 8.14 와 호환되지 않으니 바꾸지 말 것.
- 실행: `flutter run`(핫리로드) 또는 `flutter build apk --debug` → `adb -s <시리얼> install -r build\app\outputs\flutter-apk\app-debug.apk`.
  adb 가 기기를 `unauthorized` 로 보이면 폰에서 USB 디버깅 허용 팝업을 눌러야 한다.

## 완료된 작업
- 환경 구축(Flutter/SDK/JDK17/NDK), 로컬 git, 갤럭시 연결·설치.
- 갤럭시 첫 실행 전 수정: TTS iOS 전용 호출 보호, Android 세로 고정, `test/widget_test.dart` 교체.
- 정차 모드: GPS 기반 정차 *진입* 제거 → 기사가 누르는 토글 버튼. 정차 중 졸음 판정·눈 감김 타이머 정지(쓰러짐 유지),
  하단 라벨 "정차 중" 표시, 정차 중 GPS 로 주행(15km/h 이상 연속 3회) 확인되면 자동 해제.
- 감지 화면 상단 UI 겹침·RIGHT OVERFLOWED 수정, 디버그 정보창을 개발자 옵션 스위치로 분리(기본 꺼짐).
- 앱 백그라운드 → 복귀 시 카메라 재시작(지도·119 통화·화면 잠금 대응).
- 운행 요약: 감지 화면 뒤로 가기 → 졸음/쓰러짐 시간·충격·승객 알림·정차 시간·사건 목록 (홈 버튼은 SafeArea 하단 고정).
- 정리: 기록 필드 `ear` 통합, 불필요한 `RECORD_AUDIO` 제거, 린트 정리, README·`assets/sounds/README.md` 실제 구현에 맞게 수정,
  `DrowsyDetector` 단위 테스트(시계 주입).

## 남은 작업 (우선순위 순)
1. **실기기 동작 검증** — 폰을 거치하고 직접 확인:
   - 카메라 권한 → 얼굴 인식 → EAR 값(디버그 정보창 켜고) → 눈 감기 3초 졸음 / 고개 기울이기·얼굴 가리기 쓰러짐
   - 경고음(알람 볼륨)·진동·TTS 한국어, 졸음쉼터 안내 바(경보 해제 후 3분)·카카오맵 이동
   - 쓰러짐 3초 → 승객 긴급 화면·119 버튼·위치 문장, 충격 테스트 버튼 → 10초 카운트다운 → 119 통화 화면
   - 정차 버튼: 정차 중 눈 감아도 경보 없음 / 쓰러짐은 감지 / 라벨·버튼 문구 / 개발자 옵션 켠 상태에서 줄무늬 없음
   - **정차 GPS 자동 해제**: 실외에서 걷기(해제 안 돼야 함)·차량 이동(15km/h↑ 해제), 위치 권한 거부·실내(GPS 없음) 문구
   - **백그라운드 복귀**: 카카오맵·홈 버튼·화면 잠금 후 돌아와 카메라·감지가 살아나는지, 경고음이 계속 울리지 않는지
   - **운행 요약**: 졸음 후 뒤로 가기 → 요약 값, "홈으로" 버튼이 내비게이션 바에 가려지지 않는지(3버튼/제스처 모두)
   - 설정: 민감도 슬라이더, 자동 보정, 선글라스 모드, 개발자 옵션 두 스위치
2. **실차/현장 검증**: 충격 기준값 15 m/s² (현재 미측정 추정값), 거치 위치·거리에 따른 기사 얼굴 크기 기준 4%,
   얼굴 사라짐 2초 → 쓰러짐 오탐(모자·마스크·역광·손으로 얼굴 가림), 장시간 동작(충전 + 배터리 최적화 제외).
3. **제출 준비**
   - ⚠ **접수 마감이 2026-05-25 로 적혀 있는데 오늘(2026-10-11)은 이미 지났다.** 마감일/제출 형태를 사용자에게 확인할 것.
   - 발표 자료: 프로젝트 폴더에 ppt0906 (1) (2).pptx 가 있다(git 미추적, 내용은 아직 검토하지 않음).
     실제 구현(ML Kit + EAR, 정차 모드, 운행 요약 등)과 다른 서술(Teachable Machine·Python 등)이 없는지 확인하고 수정한다.
   - 정식 제출·배포를 한다면: `android/app/build.gradle.kts` 의 `applicationId`(`com.example.codefair_project`)와
     release 서명(현재 debug 키) 설정 — 키스토어·앱 ID 는 사용자가 정해야 함. 시연용 APK 만 쓰면 불필요.
4. **개선 후보 (사용자 결정 필요)**
   - 앱이 백그라운드에 있는 동안은 감지가 멈춘다 → 포그라운드 서비스 미구현.
   - 운행 요약을 저장해 기록 화면에서 다시 보게 할지(현재는 화면에서만 보여 주고 저장 안 함).
   - '졸음 시간'을 경보가 울린 시간으로 셈(판정 전 눈 감은 3초 제외). 3초 포함을 원하면 `session_summary.dart` 수정.
   - 정차 모드에 시간 제한(자동 복귀 타이머)을 추가할지 — 지금은 GPS 해제와 수동 해제만 있다.
5. **테스트 보강**: `MovementWatcher`(GPS 모킹), 라이프사이클 복귀, 정차 버튼 UI 는 자동 테스트가 없다.
## 갤럭시 테스트 주의사항
- 경고음은 `AndroidUsageType.alarm` → **알람 볼륨**을 따름. TTS는 미디어 볼륨. 둘 다 확인.
- 삼성 TTS 한국어 데이터가 없으면 설정에서 설치. 절전/배터리 최적화가 장시간 감지를 멈출 수 있음 → 충전 + 최적화 제외.
- 119는 `tel:119`로 통화 화면까지만 열림(Android도 자동 발신 불가).
- iOS 설정(Info.plist 등)은 건드릴 필요 없음.

## 참고
- 기록 필드는 `ear` 하나로 정리됨 (예전 기록의 `left` 키는 읽을 때 호환).

## 작업 규칙
- 코드 주석·UI 문구는 기존처럼 한국어. 기존 스타일(상세한 한국어 주석) 유지.
- 119 자동 발신 금지(오신고 과태료 위험). 사람이 마지막 버튼을 누르는 흐름 유지.
- 정차 모드는 기사가 직접 켠 경우에만 졸음 경고를 끈다. 앱 시작 시 항상 "운행 중"(감지 ON)으로 시작하는 안전 우선 원칙 유지.
