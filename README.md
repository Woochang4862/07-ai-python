# Sleepless — 버스 운전기사 졸음·위험상황 감지 앱

**한국코드페어 출품작** · 접수 마감: 2026.05.25
앱 이름 `Sleepless`, 패키지 `codefair_project`

## 프로젝트 개요
**버스 운전기사 위험상황 인지 대응 시스템.**
스마트폰 전면 카메라로 기사의 얼굴을 실시간 분석해 졸음과 쓰러짐을 감지하고,
경고음·음성 안내로 깨우거나 승객이 119에 신고할 수 있게 돕는 Flutter 앱.
서버·Python 연동 없이 **기기 안에서(온디바이스) 모두 처리**한다.

## 기술 스택
- **프레임워크**: Flutter (Dart ^3.10.1, Flutter 3.38 이상)
- **얼굴 인식**: Google ML Kit (`google_mlkit_face_detection`)
  - 눈 윤곽 16점으로 **EAR(눈 종횡비)** 계산 + ML Kit **눈 뜸 확률**을 함께 사용
  - 눈 감김 = (EAR < 임계값) **OR** (눈 뜸 확률 < 0.4)
- **주요 패키지**

  | 용도 | 패키지 |
  |------|--------|
  | 카메라 | `camera` |
  | 경고음 | `audioplayers` |
  | 음성 안내 | `flutter_tts` |
  | 설정·기록 저장 | `shared_preferences` |
  | 위치(졸음쉼터·119 위치) | `geolocator` |
  | 충격 감지 | `sensors_plus` |
  | 화면 꺼짐 방지 | `wakelock_plus` |
  | 전화·지도 연결 | `url_launcher` |

- **플랫폼**: Android(주 테스트: Galaxy), iOS
- **Android 빌드 환경**: Java 17, Gradle 8.14, AGP 8.11.1, Kotlin 2.2.20
  (JDK 25 이상은 Gradle 8.14와 호환되지 않으므로 JDK 17 사용)

> 초기 기획에는 Teachable Machine(Python 연동)이 있었으나, 실제 구현은
> ML Kit + EAR 방식의 Flutter 단독 앱이다.

## 주요 기능

### 감지
| 상태 | 판정 조건 |
|------|-----------|
| **졸음 (DROWSY)** | 눈 감김이 **3초** 이상 지속 |
| **쓰러짐 (COLLAPSED)** | 얼굴이 **2초** 이상 사라짐 / 고개 기울기 **30°** 초과 / 프레임 간 얼굴이 아래로 **0.25** 이상 급락 |
| 정상 (NORMAL) | 그 외 |

- **기사 얼굴만 선택**: 가장 큰 얼굴을 기사로 보고, 화면 면적의 4% 미만인 얼굴은 무시(뒤 승객 구분)
- **선글라스 모드**: 눈 깜빡임(EAR)을 무시하고 고개 움직임만으로 감지

### 경고
- 졸음: 경고음 반복 + 진동 + 잠 깨우는 음성(TTS) 안내(창문 열기, 환기, 노래 등을 돌아가며 안내)
- 쓰러짐: 위험음 반복. **3초** 지속되면 승객용 긴급 화면(119 버튼 + 현재 위치 문장)
- 경고음은 알람 볼륨, TTS는 미디어 볼륨을 따른다.

### 졸음쉼터 안내
- 경보 해제 후 **3분간** 화면 아래에 가장 가까운 졸음쉼터 안내 바 표시
- 전국 졸음쉼터 253곳(`assets/data/rest_areas.csv`)에서 최근접 검색
- 바를 누르면 카카오맵으로 길 안내

### 충격(사고) 감지
- 가속도(`userAccelerometer`) 크기가 **15 m/s²(≈1.5G)** 이상이면 충격으로 판정(3초 쿨다운)
  — 기준값은 실차 측정 전의 추정값이다.
- 충격 직후 졸음/쓰러짐이 확인되면 **10초 카운트다운** 후 119 통화 화면을 연다.
- **119 자동 발신은 하지 않는다.** 통화 화면까지만 열고 사람이 마지막 버튼을 누른다(오신고 방지).

### 정차 모드
정류장·신호 대기처럼 버스가 멈춰 있을 땐 기사가 잠깐 눈을 감아도 위험하지 않다.
감지 화면 왼쪽 위의 **정차/운행 토글 버튼**을 기사가 직접 눌러 전환한다.
- **정차 중**: 졸음 판정과 눈 감김 타이머를 멈춘다. **쓰러짐은 계속 감지한다.**
- **운행 중**: 졸음·쓰러짐 모두 감지.
- 설정을 저장하지 않는다. 감지 화면에 들어올 때마다 항상 **운행 중(감지 ON)** 으로 시작한다.
- 정차에서 운행으로 바꾸면 그 순간부터 눈 감김 3초를 새로 센다.
- **GPS 자동 해제**: 정차 모드 동안만 GPS 속도를 지켜보다가, 버스가 다시 달리면(**15km/h 이상이 연속 3회**, 정확도 50m 초과 값은 무시, 보고된 속도 오차는 차감) 정차 모드를 자동으로 끄고 알려 준다.
  반대 방향(주행 → 정차)은 자동으로 하지 않는다. GPS를 못 쓰면 자동 해제가 안 되므로 버튼에 그 사실이 표시되고 수동으로 풀어야 한다.
- 정차 중에는 하단 큰 라벨도 주황색 **정차 중 · 졸음 경고 꺼짐**으로 바뀐다.

### 설정 · 기록
- 설정: 졸음 민감도 슬라이더, 경고음 on/off, 선글라스 모드
- **민감도 자동 보정(실험)**: 눈을 크게 뜬 EAR와 감은 EAR를 카메라로 측정해
  중간값을 임계값으로 저장 — `threshold = (뜬눈EAR + 감은눈EAR) / 2`
- 감지 기록: 최근 100건 저장
- **개발자 옵션**: 충격 테스트 버튼(+가속도 표시), 디버그 정보창(얼굴·EAR·눈뜸·기울기·크기)

## 프로젝트 구조 (`lib/`)
```
main.dart                      SleeplessApp → HomeScreen
screens/
  home_screen.dart             메뉴
  detection_screen.dart        감지 화면 (핵심: 카메라·판정·경보·긴급 화면)
  history_screen.dart          감지 기록
  settings_screen.dart         설정
  calibration_screen.dart      EAR 자동 보정
services/
  drowsy_detector.dart         상태머신 NORMAL / DROWSY / COLLAPSED
  impact_service.dart          충격 감지
  movement_watcher.dart        정차 모드 중 GPS 속도로 주행 재개 감지(자동 해제)
  rest_area_service.dart       졸음쉼터 최근접 검색, 119용 위치 문장
  storage.dart                 설정·기록 저장
utils/
  face_image_converter.dart    CameraImage → ML Kit InputImage
assets/
  data/rest_areas.csv          졸음쉼터 목록
  sounds/alert.wav, danger.wav 경고음
```

## 실행 방법
```bash
flutter pub get
flutter devices          # 기기 확인
flutter run              # 연결된 Android 기기에서 실행
```
- Android 기기: 개발자 옵션에서 **USB 디버깅** 켜기(삼성은 **자동 차단(Auto Blocker)** 끄기)
- 삼성 기기는 TTS 한국어 데이터 설치, 장시간 감지 시 충전 + 배터리 최적화 제외 권장
- 119는 `tel:119`로 통화 화면까지만 열린다(Android·iOS 모두 자동 발신 불가).

## 알려진 한계 / 앞으로 할 일
- 충격 기준값(15 m/s²) 실차 측정 필요
- 졸음/쓰러짐 판정과 민감도의 실제 기기·실차 검증 필요
- 앱을 나갔다 돌아오면(지도·119 통화·화면 잠금) 카메라를 다시 켜도록 처리했지만 실기기 검증 전
- 앱이 백그라운드에 있는 동안은 감지가 멈춘다(포그라운드 서비스 미구현)
- 가로 거치 미지원(회전 보정이 세로 가정) — Android는 세로로 고정

## 참고 자료
- Google ML Kit Face Detection: https://developers.google.com/ml-kit/vision/face-detection
- Flutter 카메라 패키지: `camera` (pub.dev)
- 졸음쉼터 위치 데이터: `assets/data/rest_areas.csv`
