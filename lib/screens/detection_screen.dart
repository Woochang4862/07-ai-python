import 'dart:async' show Timer;
import 'dart:io' show Platform;

import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HapticFeedback, SystemChrome, SystemUiMode, SystemUiOverlay;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../services/drowsy_detector.dart';
import '../services/emergency_message.dart';
import '../services/driver_face_reader.dart';
import '../services/impact_service.dart';
import '../services/movement_watcher.dart';
import '../services/rest_area_service.dart';
import '../services/session_summary.dart';
import '../services/storage.dart';
import '../widgets/emergency_countdown_banner.dart';
import 'session_summary_screen.dart';

// 카메라로 운전자 얼굴을 실시간 분석해서
//   NORMAL (정상) / DROWSY (졸음) / COLLAPSED (쓰러짐)
// 3가지 상태를 판정한다.
//
// 알고리즘 본체는 services/drowsy_detector.dart 에 분리되어 있고,
// 이 파일은 카메라 → 얼굴 검출 → 상태기 → UI 렌더링 만 담당한다.
//
// 파이썬 원본: 07-ai-python/18_state_machine.py
class DetectionScreen extends StatefulWidget {
  const DetectionScreen({super.key});

  @override
  State<DetectionScreen> createState() => _DetectionScreenState();
}

class _DetectionScreenState extends State<DetectionScreen>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  CameraDescription? _camera;
  late final DriverFaceReader _reader;
  final AudioPlayer _audioPlayer = AudioPlayer();
  // 권한 체크 전 build()가 먼저 호출돼도 안전하도록 즉시 초기화
  // (실제 사용자 임계값은 _initialize 안에서 새 인스턴스로 교체)
  DrowsyDetector _detector = DrowsyDetector();

  bool _isProcessing = false;
  bool _isCameraReady = false;
  String _initStatus = '카메라 준비 중...';

  bool _soundOn = true;
  // 개발자 옵션 — 켜면 충격 테스트 버튼과 가속도 값이 화면에 나온다
  bool _devMode = false;
  // 개발자 옵션 — 켜면 화면 위쪽에 EAR·기울기 등 디버그 정보창이 나온다
  bool _showDebugInfo = false;

  // ── 졸음 감지 시 안내 ─────────────────────────────────────────
  //   음성: 잠을 깨는 행동 권하기 (창문 열기 등)
  //   경보가 풀리면 화면 아래에 쉼터 길 안내 바를 띄운다
  final FlutterTts _tts = FlutterTts();
  final RestAreaService _restAreas = RestAreaService();
  bool _speaking = false;   // 음성이 나오는 중이면 겹쳐 말하지 않는다
  // 음성이 나오는 동안 경고음을 이 크기로 줄인다 (0 = 무음, 1 = 최대).
  // 완전히 끄지 않는 이유: 졸음 중에는 경고음이 끊기면 안 되기 때문.
  static const double _duckVolume = 0.35;

  // ── 졸음 경보가 풀린 뒤 뜨는 길 안내 바 ───────────────────────
  // 졸음 중에는 화면을 볼 수 없으니, 경보가 풀린 뒤에 조용히 띄운다.
  bool _showRouteBar = false;
  Timer? _routeBarTimer;
  // 이 시간 동안만 띄우고 스스로 사라진다 (운전 화면을 계속 가리지 않도록)
  static const Duration _routeBarShow = Duration(minutes: 3);

  // ── 승객 알림 (쓰러짐 3초 이상) ───────────────────────────────
  // 기사가 쓰러진 채 이 시간이 지나면 스스로 회복하지 못하는 상황으로 보고
  // 화면과 음성으로 '승객'에게 알린다. (기사를 깨우는 경고와 목적이 다르다)
  static const Duration _passengerDelay = Duration(seconds: 3);
  // 승객이 못 듣고 지나치지 않도록 이 간격으로 반복해서 말한다
  static const Duration _passengerRepeatGap = Duration(seconds: 8);
  Timer? _collapseTimer;        // 쓰러짐 3초 재기
  Timer? _emergencyRepeatTimer; // 긴급 화면 음성 반복
  // 긴급 화면이 왜 떴는지. null 이면 화면이 안 떠 있는 상태.
  //   collapsed = 기사가 쓰러진 채 3초 경과
  //   accident  = 충격 + 졸음/쓰러짐 (카운트다운을 취소하지 않음)
  EmergencyReason? _emergencyReason;
  String? _passengerLocation;   // 119 에 불러줄 현재 위치 문장

  // ── 충격 + 졸음/쓰러짐 = 사고 의심 ────────────────────────────
  // 가속도가 갑자기 크게 변한 직후(또는 직전)에 졸음·쓰러짐이 잡히면
  // 이미 사고가 났을 가능성이 크다고 보고 신고 절차를 시작한다.
  ImpactService? _impact;
  // 충격과 졸음 판정이 이 시간 안에 같이 일어나야 사고로 본다.
  //   판정에 걸리는 시간: 졸음 3초(눈 감김 유지) / 쓰러짐 2초(얼굴 사라짐).
  //   사고라면 충격 직후 바로 반응을 못 하므로 3초 안에 판정이 난다.
  //   여기에 여유 2초를 더해 5초로 잡았다. 더 길게 잡으면 과속방지턱 같은
  //   무관한 충격 뒤에 잡힌 졸음까지 사고로 오해한다.
  static const Duration _impactWindow = Duration(seconds: 5);
  // 신고 화면으로 넘어가기 전에 기사가 취소할 수 있는 시간
  Timer? _emergencyTimer;
  int _emergencySecondsLeft = 0;
  // 긴급 창 안에서 '119 통화 화면 자동 열림 카운트다운'이 도는 중인지.
  // (긴급 창은 하나이고, 이것은 그 창의 한 단계일 뿐이다 — 창은 _emergencyReason != null 이면 떠 있다)
  bool _emergencyCounting = false;
  // 잠을 깨는 행동 — 같은 말만 반복하면 익숙해지므로 돌아가며 말한다.
  // (운전 중에도 할 수 있는 것만. 손을 오래 쓰는 행동은 넣지 않는다)
  static const List<String> _wakeTips = [
    '졸음이 감지되었습니다. 창문을 열어 찬 바람을 쐬세요.',
    '졸음이 감지되었습니다. 에어컨을 차갑게 틀어 환기하세요.',
    '졸음이 감지되었습니다. 소리 내어 말하거나 노래를 불러 보세요.',
  ];
  int _tipIndex = 0;

  // ── 정차 모드 (기사가 직접 누르는 버튼) ──────────────────────
  // 켜면 버스가 멈춰 있다고 보고(정류장·신호 대기) 졸음 경고만 울리지 않는다.
  // 쓰러짐은 정차 중에도 위험하므로 계속 감지한다.
  // 안전을 위해 저장하지 않는다 — 감지 화면에 들어올 때마다 '운행 중'으로 시작.
  bool _stopped = false;
  // 정차 모드 동안만 GPS 로 '다시 달리는지' 지켜보다가 자동으로 해제한다.
  MovementWatcher? _movement;

  // 이번 감지 동안 있었던 일 (졸음·쓰러짐 시간, 충격, 승객 알림 등)
  // 감지를 끝내면 '운행 요약' 화면으로 보여 준다.
  final SessionStats _stats = SessionStats();

  // ── 기사 얼굴 선택 (뒤 승객 구분) ────────────────────────────
  // 화면 면적의 이 비율 미만으로 작은 얼굴은 '멀리 있는 승객'으로 보고
  // 기사로 인정하지 않는다. (거치 거리에 따라 조정 필요 — 디버그 표시 참고)
  static const double _minDriverAreaRatio = 0.04;
  double _driverSizeRatio = 0.0; // 현재 기사 후보 얼굴의 화면 대비 면적(디버그용)

  // 마지막 판정 결과 (UI 갱신용)
  DriverState _state = DriverState.normal;

  @override
  void initState() {
    super.initState();
    // 감지 화면에 있는 동안 화면이 꺼지지 않게 한다.
    // (운전 중 화면이 꺼지면 카메라·졸음 감지가 멈추므로)
    WakelockPlus.enable();
    // 앱이 백그라운드로 갔다 돌아올 때 카메라를 다시 켜기 위해 구독
    WidgetsBinding.instance.addObserver(this);
    _hideNavigationBar();
    // 기사 얼굴 찾기 + 눈 윤곽 추출 (2단계 — services/driver_face_reader.dart)
    //   1단계: 전체 프레임에서 얼굴 위치만 찾고 가장 큰 얼굴을 기사로 고른다.
    //          얼굴 너비가 화면 너비의 15% 미만인 얼굴(먼 승객·노이즈)은 걸러 낸다.
    //   2단계: 기사 얼굴 영역만 잘라 낸 이미지에서 눈 윤곽을 뽑아 EAR 을 계산한다.
    //   분류(눈 뜸/미소 확률)는 쓰지 않는다 — 졸음 판정은 EAR 로만 한다.
    _reader = DriverFaceReader(
      minFaceSize: 0.15,
      minDriverAreaRatio: _minDriverAreaRatio,
    );
    _initialize();
  }

  Future<void> _initialize() async {
    // 0) 오디오 세션 설정 — iOS 무음 모드여도 경고음이 들리도록
    await _audioPlayer.setAudioContext(AudioContext(
      iOS: AudioContextIOS(
        category: AVAudioSessionCategory.playback,
        options: const {AVAudioSessionOptions.mixWithOthers},
      ),
      android: const AudioContextAndroid(
        usageType: AndroidUsageType.alarm,
        contentType: AndroidContentType.sonification,
      ),
    ));

    // 0-1) 음성 안내(TTS) 설정 — 한국어, 조금 느리게, 경고음과 같이 들리게
    await _tts.setLanguage('ko-KR');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.awaitSpeakCompletion(true); // speak() 가 말을 다 끝낼 때까지 기다림
    // iOS: 스피커로 크게 나오도록 설정
    //   - playback 카테고리는 원래 아래쪽 큰 스피커로 나온다
    //     (defaultToSpeaker 옵션은 playAndRecord 에서만 허용 — 넣으면
    //      설정 전체가 실패(-50 에러)하므로 넣지 않는다)
    //   - voicePrompt 모드는 소리를 작게 처리해서 기본 모드를 쓴다
    //   - Android 에서는 지원되지 않아 예외가 날 수 있고, 그러면 카메라 초기화가
    //     중단되므로 iOS 에서만 호출하고 실패해도 계속 진행한다
    if (Platform.isIOS) {
      try {
        await _tts.setSharedInstance(true);
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [IosTextToSpeechAudioCategoryOptions.mixWithOthers],
          IosTextToSpeechAudioMode.defaultMode,
        );
      } catch (_) {/* 오디오 카테고리 설정 실패해도 감지는 계속 */}
    }

    // 0-2) 졸음쉼터 목록 불러오기 (실패해도 감지는 계속)
    try {
      await _restAreas.load();
    } catch (_) {/* 목록 없으면 위치 없이 휴식만 권한다 */}

    // 1) 저장된 설정 불러오기 (민감도/소리)
    final threshold = await Storage.loadThreshold();
    _soundOn = await Storage.loadSoundOn();
    _devMode = await Storage.loadDevMode();
    _showDebugInfo = await Storage.loadDebugInfo();
    final sgMode = await Storage.loadSunglassesMode();

    // 파이썬 18_state_machine.py 의 임계값을 그대로 사용.
    // 단 EAR_THRESHOLD 만 사용자 설정값(슬라이더)을 반영한다.
    _detector = DrowsyDetector(earThreshold: threshold, sunglassesMode: sgMode);

    // 1-1) 졸음쉼터 안내·119 위치 문장에 위치가 필요하므로
    // 감지 시작 전에 위치 권한을 미리 받아 둔다.
    // (졸음 경고 도중에 권한 창이 뜨면 안 되기 때문)
    try {
      if (await Geolocator.checkPermission() == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
    } catch (_) {/* 권한 없으면 위치 없이 안내 */}

    // 1-2) 충격(급가속·급감속) 감지 시작
    _impact = ImpactService(onImpact: _onImpact);
    _impact!.start();

    // 2) 카메라 권한 요청
    final status = await Permission.camera.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() {
          _initStatus = status.isPermanentlyDenied
              ? '카메라 권한 거부됨 — 설정에서 허용해주세요'
              : '카메라 권한이 필요합니다';
        });
        if (status.isPermanentlyDenied) _showSettingsDialog();
      }
      return;
    }

    // 3) 전면 카메라 초기화 + 4) 매 프레임 콜백 등록
    _initialized = true; // 이후 백그라운드에서 돌아오면 카메라를 다시 켠다
    await _startCamera();
  }

  // 안드로이드 하단 내비게이션 바(3버튼/제스처 바)를 숨긴다.
  //   거치한 폰에서 바가 화면을 가리거나 실수로 눌리지 않게 하기 위함.
  //   상단 상태 표시줄은 남긴다. 화면 아래에서 위로 쓸어 올리면 잠깐 나타난다.
  void _hideNavigationBar() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: [SystemUiOverlay.top],
    );
  }

  // 카메라를 켜고 프레임 스트림을 시작한다.
  // 처음 켤 때와, 백그라운드에서 돌아왔을 때 모두 이 함수를 쓴다.
  bool _cameraStarting = false;
  Future<void> _startCamera() async {
    if (_cameraStarting || _cameraController != null) return;
    _cameraStarting = true;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) setState(() => _initStatus = '카메라를 찾을 수 없습니다');
        return;
      }
      _camera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        _camera!,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      // 초기화하는 동안 화면이 닫혔거나 다시 백그라운드로 갔으면 바로 정리
      if (!mounted || _inBackground) {
        await controller.dispose();
        return;
      }
      _cameraController = controller;
      setState(() => _isCameraReady = true);

      await controller.startImageStream(_onCameraFrame);
    } catch (_) {
      if (mounted) setState(() => _initStatus = '카메라를 켜지 못했습니다');
    } finally {
      _cameraStarting = false;
    }
  }

  // 카메라 스트림을 멈추고 자원을 반납한다.
  Future<void> _stopCamera() async {
    final controller = _cameraController;
    _cameraController = null;
    if (mounted) setState(() => _isCameraReady = false);
    if (controller == null) return;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {/* 이미 멈춘 경우 */}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  // ── 앱 라이프사이클 ───────────────────────────────────────────
  // 졸음쉼터 길 안내(지도 앱)나 119 통화 화면으로 넘어가거나, 화면이 잠기면
  // 안드로이드가 카메라를 빼앗는다. 그대로 두면 돌아와도 카메라가 죽은 채라
  // 감지가 조용히 멈춘다. → 나갈 때 카메라를 정리하고, 돌아오면 다시 켠다.
  bool _inBackground = false;
  bool _initialized = false; // 권한 확인까지 끝나 카메라를 켤 수 있는 상태인지

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_inBackground) return;
      _inBackground = true;
      // 카메라가 없으면 감지도 없으므로, 졸음 경고음이 계속 울리지 않게 끈다.
      // (긴급 화면·카운트다운은 별개라 건드리지 않는다)
      _audioPlayer.stop();
      _stopCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (!_inBackground) return;
      _inBackground = false;
      _hideNavigationBar(); // 앱을 나갔다 오면 시스템이 바를 되돌려 놓을 수 있다
      // 돌아온 시점부터 다시 판정한다 — 자리를 비운 동안의 타이머는 버린다.
      _detector.reset();
      // 긴급 상황이 아니면 상태를 정상으로 되돌린다.
      //   (졸음 상태 그대로면 경고음이 다시 울리지 않기 때문)
      if (_emergencyReason == null &&
          _state != DriverState.normal && mounted) {
        _stats.onState(DriverState.normal);
        setState(() => _state = DriverState.normal);
      }
      // 처음 권한 창이 떠 있는 동안에는 _initialize 가 카메라를 켠다
      if (_initialized) _startCamera();
    }
  }

  // 카메라가 새 프레임을 줄 때마다 호출 (≈30fps)
  Future<void> _onCameraFrame(CameraImage image) async {
    if (_isProcessing) return; // 이전 프레임이 아직 처리 중이면 스킵
    _isProcessing = true;

    try {
      // 정차 모드 ──────────────────────────────────────────────────
      // 기사가 '정차 중' 버튼을 눌러 두었으면(정류장·신호 대기) 졸음 판정과
      // 눈 감김 타이머를 멈춘다. 정차 중 잠깐 눈을 감아도 경고가 울리지 않게
      // 하기 위함. 쓰러짐(COLLAPSED)은 정차 중에도 위험하므로 그대로 감지한다.
      // (버튼을 다시 눌러 '운행 중'으로 바꾸면 그 순간부터 다시 3초를 센다)
      _detector.drowsyPaused = _stopped;

      // 기사 얼굴 찾기 → 그 얼굴만 잘라 눈 윤곽 얻기 (2단계, DriverFaceReader)
      //   · 뒤 승객이 아니라 '기사'(화면에서 가장 큰 얼굴, 최소 크기 이상)만 고른다.
      //     기사로 볼 만한 얼굴이 없으면 face 가 null → '얼굴 사라짐 → 쓰러짐' 작동.
      //   · 눈 윤곽(EAR 계산용)은 기사 얼굴만 잘라 낸 이미지에서 다시 뽑는다.
      //   · 정차 모드·선글라스 모드에서는 EAR 이 필요 없어 눈 윤곽 추출을 건너뛴다.
      final reading = await _reader.read(
        image,
        _camera!,
        needEyes: _detector.needsEyes,
      );
      _driverSizeRatio = reading.sizeRatio;

      // 알고리즘 본체에 위임 → 새 상태 반환
      final newState =
          _detector.update(reading.face, eyeFace: reading.eyeFace);

      // 상태 전환 처리
      //   - 비정상 상태로 진입 → 알림 시작 (사운드 무한반복)
      //   - 비정상 → 비정상 (DROWSY ↔ COLLAPSED 등 변경) → 사운드 교체
      //   - 정상으로 복귀 → 사운드 정지
      if (newState != _state) {
        _stats.onState(newState);
        if (newState == DriverState.normal) {
          await _stopAlert();
        } else {
          await _triggerAlert(newState);
        }
      }

      if (mounted && newState != _state) {
        setState(() => _state = newState);
      } else if (mounted) {
        // EAR/기울기 디버그 표시 갱신용
        setState(() {});
      }
    } catch (_) {
      // 한 프레임 실패는 무시
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _triggerAlert(DriverState state) async {
    // 기록 저장 (위험 상태 진입/전환 1회만)
    await Storage.addEvent(DrowsyEvent(
      time: DateTime.now(),
      ear: _detector.lastEar,
      kind: state == DriverState.collapsed
          ? EventKind.collapsed
          : EventKind.drowsy,
    ));

    // 햅틱 피드백 — 진입 시점 1회 강하게
    //   DROWSY     → 한 번 강한 진동
    //   COLLAPSED  → 두 번 강한 진동 (긴급)
    if (state == DriverState.drowsy) {
      HapticFeedback.heavyImpact();
    } else if (state == DriverState.collapsed) {
      HapticFeedback.heavyImpact();
      Future.delayed(const Duration(milliseconds: 200),
          () => HapticFeedback.heavyImpact());
    }

    // 사운드 — 위험 상태가 끝날 때까지 무한 반복 재생
    //   DROWSY     → alert.wav (단일 비프 반복)
    //   COLLAPSED  → danger.wav (3연속 비프 반복)
    if (_soundOn) {
      try {
        final asset = state == DriverState.collapsed
            ? 'sounds/danger.wav'
            : 'sounds/alert.wav';
        await _audioPlayer.stop();
        await _audioPlayer.setReleaseMode(ReleaseMode.loop); // 무한 반복
        await _audioPlayer.play(AssetSource(asset));
      } catch (_) {/* 자산 없으면 무음 */}
    }

    // 졸음 안내 — 졸음이 한 번만 감지돼도 바로 안내한다.
    //   자막: 가장 가까운 졸음쉼터 (소리를 꺼 둬도 보여준다)
    //   음성: 잠을 깨는 행동 권하기
    //   쓰러짐(COLLAPSED)은 쉼터 안내가 의미 없으므로 경고음만 울린다.
    //   카메라 프레임 처리를 막지 않도록 기다리지 않고(await 없이) 실행.
    if (state == DriverState.drowsy) {
      // 경보가 풀렸을 때 길 안내 바를 띄울 수 있도록 미리 쉼터를 찾아 둔다
      _restAreas.updateNearest();
      if (_soundOn) _speakWakeTip();
    }

    // 조금 전에 충격이 있었는데 지금 졸음·쓰러짐이면 사고로 보고 신고 절차
    if (_impact?.hadImpactWithin(_impactWindow) ?? false) {
      _startEmergency(EmergencyReason.accident);
    }

    // 쓰러짐 — 3초 넘게 이어지면 승객에게 알린다.
    //   바로 알리지 않는 이유: 고개를 잠깐 숙였다가 드는 경우가 있어서.
    if (state == DriverState.collapsed) {
      _collapseTimer?.cancel();
      _collapseTimer = Timer(_passengerDelay, () {
        if (_state == DriverState.collapsed) {
          _startEmergency(EmergencyReason.collapsed);
        }
      });
    } else {
      // 쓰러짐이 아닌 상태로 바뀌었다. 아직 '3초 대기 중'이던 알림은 취소하지만,
      // 이미 떠 있는 긴급 화면은 닫지 않는다 (수동으로 끌 때까지 유지).
      _cancelPendingCollapse();
    }
  }

  // 잠을 깨는 행동을 음성으로 권한다.
  // 경고음과 '같이' 나온다 — 말하는 동안만 경고음을 작게 줄인다.
  Future<void> _speakWakeTip() async {
    if (_speaking) return; // 말이 겹치는 것만 막는다
    // 긴급 화면이 떠 있으면 승객 안내가 우선이라 기사용 안내는 건너뛴다
    if (_emergencyReason != null) return;
    _speaking = true;
    try {
      final message = _wakeTips[_tipIndex % _wakeTips.length];
      _tipIndex++;
      await _audioPlayer.setVolume(_duckVolume);
      await _tts.speak(message);
    } catch (_) {
      /* 음성 안내 실패해도 경고음은 계속 */
    } finally {
      try {
        await _audioPlayer.setVolume(1.0);
      } catch (_) {}
      _speaking = false;
    }
  }

  // 충격이 감지됐을 때 — 그 시점에 이미 졸음·쓰러짐이면 바로 사고로 본다
  void _onImpact(double magnitude, bool simulated) {
    if (!mounted) return;
    _stats.onImpact(magnitude, simulated: simulated);
    setState(() {}); // 디버그 표시 갱신
    // 충격 자체를 기록에 남긴다. 사고로 이어지지 않아도 남겨야
    // 나중에 '어떤 충격에서 오작동했는지' 확인할 수 있다.
    Storage.addEvent(DrowsyEvent(
      time: DateTime.now(),
      ear: _detector.lastEar,
      kind: EventKind.impact,
      magnitude: magnitude,
      memo: simulated ? '테스트 버튼' : null,
    ));
    if (_state != DriverState.normal) _startEmergency(EmergencyReason.accident);
  }

  // ── 긴급 창 (쓰러짐·사고 의심을 하나로) ───────────────────────
  // 긴급 창은 하나다. 창이 떠 있는지는 _emergencyReason != null 로 안다.
  //   · 구성(제목·상세·카운트다운·안내·119 버튼·위치·끄기 버튼)은 항상 같고,
  //     상황에 따라 문장만 달라진다 → services/emergency_message.dart
  //   · 쓰러짐이든 충격이든 흐름이 같다:
  //       창이 열림(카운트다운 10초, 취소 가능) → 끝나면 119 통화 화면이 열리고
  //       창은 '신고 안내' 문구로 바뀜(음성 반복) → 끄기 버튼으로만 닫힘
  //   · 쓰러짐 3초 : reason = collapsed   /   충격 + 졸음·쓰러짐 : reason = accident
  //   · 창은 얼굴 인식·EAR·판정 상태로는 닫히지 않는다. (다른 승객의 얼굴이 잡혀
  //     판정이 '정상'이 되어도 유지)
  //   · 앱이 스스로 119 에 전화를 걸지 않는다 — 오작동 신고는 소방기본법상 과태료
  //     대상이라서, 통화 화면까지만 열고 마지막 한 번은 사람이 누르게 한다.

  // 긴급 창을 열고 카운트다운을 시작한다.
  //   reason : 쓰러짐(collapsed) 또는 사고 의심(accident)
  // 이미 창이 떠 있으면 새로 열지 않는다. 다만 쓰러짐 창(신고 안내 단계)이 떠 있는
  // 중에 충격이 오면 같은 창이 사고 의심 문구로 바뀌어 카운트다운을 다시 한다.
  void _startEmergency(EmergencyReason reason) {
    if (_emergencyCounting) return;
    if (_emergencyReason == EmergencyReason.accident) return;
    if (_emergencyReason == EmergencyReason.collapsed &&
        reason == EmergencyReason.collapsed) {
      return;
    }
    _emergencyCounting = true;
    _cancelPendingCollapse(); // 쓰러짐 3초 대기도 멈춘다 (중복 발동 방지)
    _stopEmergencyVoice();    // 카운트다운 안내와 기존 안내가 서로 끊지 않게
    _emergencySecondsLeft = emergencyCountdownSeconds;
    if (mounted) setState(() => _emergencyReason = reason);
    _loadEmergencyLocation(); // 카운트다운 중에도 위치를 미리 채워 둔다
    _speakEmergencyScreen();
    _emergencyTimer?.cancel();
    _emergencyTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _emergencySecondsLeft--);
      // 5초 남았을 때 한 번 더 알린다
      if (_emergencySecondsLeft == 5) _speakEmergencyScreen();
      if (_emergencySecondsLeft <= 0) {
        t.cancel();
        _finishEmergencyCountdown();
      }
    });
  }

  // 카운트다운이 끝남 — 같은 창이 '신고 안내' 문구로 바뀌고 119 통화 화면이 열린다.
  void _finishEmergencyCountdown() {
    _emergencyTimer?.cancel();
    _emergencyTimer = null;
    _enterReportPhase(_emergencyReason ?? EmergencyReason.accident);
    _call119();
  }

  // 창을 '신고 안내' 단계로 둔다 (카운트다운 없음). 승객 안내 음성을 반복한다.
  void _enterReportPhase(EmergencyReason reason) {
    if (!mounted) return;
    setState(() {
      _emergencyCounting = false;
      _emergencyReason = reason;
    });
    _recordPassengerAlert(reason);
    _startEmergencyVoice();
  }

  // 어떤 경고 창이 승객에게 안내 단계까지 갔는지 기록과 운행 요약에 남긴다.
  // (카운트다운 중에 취소해서 끝난 경우는 오경보라서 남기지 않는다)
  void _recordPassengerAlert(EmergencyReason reason) {
    final accident = reason == EmergencyReason.accident;
    _stats.onPassengerAlert(accident: accident);
    Storage.addEvent(DrowsyEvent(
      time: DateTime.now(),
      ear: _detector.lastEar,
      kind: accident ? EventKind.alertAccident : EventKind.alertCollapsed,
    ));
  }

  // 창의 '끄기' 버튼 — 카운트다운 중에는 '취소', 그 뒤에는 '알림 끄기'.
  // 긴급 창을 닫는 유일한 길이다.
  void _onEmergencyDismiss() {
    if (_emergencyCounting) {
      // 카운트다운 취소 — 119 통화 화면이 자동으로 열리는 것을 멈춘다.
      _emergencyTimer?.cancel();
      _emergencyTimer = null;
      _tts.stop();
      // 그래도 기사가 아직 쓰러져 있으면 창을 닫지 않고 '신고 안내' 단계로 남긴다.
      // 승객이 직접 119 를 누를 수 있게 하기 위함이다. (이때는 카운트다운을 다시
      // 시작하지 않는다 — 취소한 직후 같은 카운트다운이 또 도는 것을 막는다)
      if (_state == DriverState.collapsed) {
        _enterReportPhase(EmergencyReason.collapsed);
        return;
      }
    }
    _dismissEmergency();
  }
  // 119 에 불러줄 현재 위치를 받아 창에 표시한다
  Future<void> _loadEmergencyLocation() async {
    try {
      final line = await _restAreas.buildLocationLine();
      if (!mounted || _emergencyReason == null) return;
      setState(() => _passengerLocation = line);
    } catch (_) {/* 위치 없이도 신고 버튼은 쓸 수 있다 */}
  }

  // 지금 창의 문구 (화면과 음성이 같은 것을 쓴다)
  EmergencyMessage? _currentEmergencyMessage() {
    final reason = _emergencyReason;
    if (reason == null) return null;
    return emergencyMessage(
      reason,
      counting: _emergencyCounting,
      secondsLeft: _emergencySecondsLeft,
    );
  }

  // 긴급 창 음성 — 기사를 깨우는 안내보다 우선이라 말하던 것을 끊고 말한다
  Future<void> _speakEmergencyScreen() async {
    final message = _currentEmergencyMessage();
    if (message == null) return;
    try {
      await _tts.stop();
      await _tts.speak(message.speech);
    } catch (_) {/* 음성 실패해도 화면 알림은 남는다 */}
  }

  // 승객 안내 음성을 바로 한 번 말하고, 일정 간격으로 계속 반복한다
  void _startEmergencyVoice() {
    _emergencyRepeatTimer?.cancel();
    _speakEmergencyScreen();
    _emergencyRepeatTimer = Timer.periodic(_passengerRepeatGap, (t) {
      // 화면이 사라졌을 때만 멈춘다. 얼굴 인식·EAR·판정 상태가 어떻게 바뀌든
      // (예: 다른 승객의 얼굴이 카메라에 잡혀 '정상'이 되어도) 창과 안내 음성은
      // 사용자가 끄기 버튼을 눌러 끌 때까지 계속된다.
      if (!mounted) {
        t.cancel();
        return;
      }
      _speakEmergencyScreen();
    });
  }

  void _stopEmergencyVoice() {
    _emergencyRepeatTimer?.cancel();
    _emergencyRepeatTimer = null;
  }
  // 길 안내 바 띄우기 (3분 뒤 자동으로 사라짐)
  void _showRouteBarNow() {
    if (!mounted) return;
    setState(() => _showRouteBar = true);
    _routeBarTimer?.cancel();
    _routeBarTimer = Timer(_routeBarShow, () {
      if (mounted) setState(() => _showRouteBar = false);
    });
  }

  void _hideRouteBar() {
    _routeBarTimer?.cancel();
    _routeBarTimer = null;
    if (mounted) setState(() => _showRouteBar = false);
  }

  // 지도 앱으로 졸음쉼터 길 안내 시작.
  //   카카오맵 링크를 쓴다 — 앱이 깔려 있으면 앱이 열리고, 없으면 웹 지도가
  //   열린다. 애플 지도는 한국에서 자동차 길 안내를 제공하지 않아 쓰지 않는다.
  Future<void> _openRestAreaRoute() async {
    final area = _restAreas.lastNearest;
    if (area == null) return;
    final name = Uri.encodeComponent('${area.name} 졸음쉼터');
    final url = 'https://map.kakao.com/link/to/$name,${area.lat},${area.lng}';
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {/* 지도를 못 열면 바만 남는다 */}
  }

  // 119 통화 화면 띄우기 (승객이 통화 버튼만 누르면 되도록)
  //   앱이 스스로 전화를 걸 수는 없다 — iOS·안드로이드 모두 막혀 있다.
  Future<void> _call119() async {
    try {
      await launchUrl(Uri.parse('tel:119'));
    } catch (_) {/* 전화 못 거는 기기면 화면 안내만 남는다 */}
  }

  // 쓰러짐 '3초 대기'만 취소한다. 이미 떠 있는 긴급 화면은 건드리지 않는다.
  //   기사가 3초 안에 회복하면 알림 자체를 띄우지 않기 위한 것이다.
  void _cancelPendingCollapse() {
    _collapseTimer?.cancel();
    _collapseTimer = null;
  }

  // 긴급 창을 닫고 관련 상태를 모두 되돌린다.
  //   _onEmergencyDismiss(끄기 버튼)에서만 호출한다. 긴급 창은 얼굴 인식·EAR·
  //   판정 상태로는 절대 자동으로 닫히지 않는다. (기사가 쓰러진 사이 다른 승객이
  //   카메라에 얼굴을 비추면 판정이 '정상'으로 돌아오는데, 그때 신고 창이
  //   사라지면 안 되기 때문이다)
  void _dismissEmergency() {
    _cancelPendingCollapse();
    _stopEmergencyVoice();
    _emergencyTimer?.cancel();
    _emergencyTimer = null;
    _emergencyCounting = false;
    if (_emergencyReason != null) {
      _tts.stop();
      if (mounted) {
        setState(() {
          _emergencyReason = null;
          _passengerLocation = null;
        });
      }
    }
  }
  // 위험 상태에서 정상으로 복귀할 때 호출 — 사운드 정지
  Future<void> _stopAlert() async {
    // 판정이 정상으로 돌아왔다. 3초 대기 중이던 쓰러짐 알림은 취소하지만,
    // 이미 떠 있는 긴급 화면은 그대로 둔다 (다른 사람 얼굴이 잡혔을 수도 있다).
    _cancelPendingCollapse();
    // 졸음 경보가 풀렸다 → 쉼터 길 안내 바를 띄운다.
    // (졸음 중에는 화면을 볼 수 없으므로 풀린 다음에 안내한다)
    if (_restAreas.lastNearest != null) _showRouteBarNow();
    try {
      await _audioPlayer.stop();
      await _audioPlayer.setVolume(1.0); // 줄여 둔 크기가 남지 않게
    } catch (_) {/* 무시 */}
  }

  void _showSettingsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('카메라 권한 필요'),
        content: const Text(
          '졸음 감지를 위해 카메라 권한이 필요합니다.\n'
          '설정에서 카메라 접근을 허용해주세요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              openAppSettings();
            },
            child: const Text('설정 열기'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _cameraController?.stopImageStream();
    _cameraController?.dispose();
    _reader.close();
    _audioPlayer.dispose();
    _tts.stop();
    _collapseTimer?.cancel();
    _emergencyRepeatTimer?.cancel();
    _emergencyTimer?.cancel();
    _routeBarTimer?.cancel();
    _impact?.stop();
    _movement?.stop();
    WidgetsBinding.instance.removeObserver(this);
    // 감지 화면을 벗어나면 시스템 바를 원래대로 (요약·홈 화면에서는 내비게이션 바가 보여야 한다)
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // 감지 화면을 벗어나면 화면 꺼짐 방지 해제 (배터리 절약)
    WakelockPlus.disable();
    super.dispose();
  }

  // ── UI ──────────────────────────────────────────────────────────

  Color _stateColor(DriverState s) {
    switch (s) {
      case DriverState.normal:    return Colors.green;
      case DriverState.drowsy:    return Colors.amber;
      case DriverState.collapsed: return Colors.red;
    }
  }

  String _stateText(DriverState s) {
    switch (s) {
      case DriverState.normal:    return '✓ 정상 운행 중';
      case DriverState.drowsy:    return '⚠ 졸음 감지!';
      case DriverState.collapsed: return '🚨 위험! 쓰러짐 감지';
    }
  }

  // 정차 모드를 켜거나 끈다.
  //   켤 때: GPS 감시 시작 (정차는 사람이 직접 누른 경우에만 켜진다)
  //   끌 때: GPS 감시 중지 — 버튼을 직접 눌렀든, 달려서 자동으로 풀렸든 같다.
  void _setStopped(bool value) {
    if (_stopped == value) return;
    setState(() => _stopped = value);
    _stats.onStopped(value);
    if (value) {
      _movement = MovementWatcher(
        onDriving: _onDrivingDetected,
        onStatusChanged: () {
          if (mounted) setState(() {});
        },
      )..start();
    } else {
      _movement?.stop();
      _movement = null;
    }
  }

  // GPS 로 '확실히 달리는 중'이 확인됨 → 정차 모드를 자동으로 해제한다.
  void _onDrivingDetected() {
    if (!mounted || !_stopped) return;
    _setStopped(false);
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('주행이 감지되어 정차 모드를 해제했습니다. 졸음 감지가 켜졌습니다.'),
        duration: Duration(seconds: 4),
      ));
  }

  // 정차 모드 토글 버튼 — 기사가 직접 누른다.
  //   운행 중 → 파랑 "🚌 운행 중 · 눌러서 정차"      (졸음·쓰러짐 모두 감지)
  //   정차 중 → 주황 "⏸ 정차 중 · 눌러서 운행 시작"  (졸음 경고만 끔, 쓰러짐은 감지)
  //   정차 중에는 GPS 로 다시 달리는지 지켜보고, 달리면 자동으로 '운행 중'이 된다.
  //   GPS 를 못 쓰면 자동 해제가 안 되므로 버튼에 그 사실을 적어 준다.
  Widget _buildStopToggle() {
    final color = _stopped ? Colors.orange : Colors.blue;
    final gpsOk = _movement?.available ?? false;
    final text = !_stopped
        ? '🚌 운행 중 · 눌러서 정차'
        : (gpsOk
            ? '⏸ 정차 중 · 달리면 자동 해제'
            : '⏸ 정차 중 · 눌러서 운행 시작\n(GPS 없음 — 자동 해제 안 됨)');
    return Material(
      color: color.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _setStopped(!_stopped),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  // 긴급 창 — 쓰러짐과 사고 의심(카운트다운 포함)이 같은 창을 쓴다.
  // 구성은 항상 같고, 상황에 따라 문장만 달라진다 (services/emergency_message.dart).
  //
  //   아이콘
  //   제목        (상황)
  //   상세        (왜 떴는지)
  //   [카운트다운] (사고 의심 카운트다운 중일 때만)
  //   안내        (승객이 할 일)
  //   119 신고하기 버튼
  //   현재 위치
  //   끄기 버튼    (카운트다운 중에는 '취소', 그 뒤에는 '알림 끄기')
  Widget _buildEmergencyOverlay() {
    final message = _currentEmergencyMessage() ??
        emergencyMessage(EmergencyReason.collapsed);

    return Container(
      color: Colors.red.shade900,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const SizedBox(height: 8),
              const Icon(Icons.emergency, color: Colors.white, size: 56),
              const SizedBox(height: 14),
              Text(
                message.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message.detail,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 16),
              ),

              // 카운트다운 — 있을 때만 이 자리에 한 줄 더 들어간다 (창 구성은 그대로)
              if (message.countdown != null) ...[
                const SizedBox(height: 16),
                // 높이가 고정된 한 줄 박스 — 남은 초가 10초에서 9초로 바뀌어도 크기가 변하지 않는다
                EmergencyCountdownBanner(text: message.countdown!),

              ],

              const SizedBox(height: 18),
              Text(
                message.instruction,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _call119,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.red.shade900,
                    padding: const EdgeInsets.symmetric(vertical: 20),
                  ),
                  icon: const Icon(Icons.call, size: 30),
                  label: Text(
                    message.callLabel,
                    style: const TextStyle(
                        fontSize: 27, fontWeight: FontWeight.bold),
                  ),
                ),
              ),

              const SizedBox(height: 14),
              // 신고할 때 그대로 읽으면 되는 현재 위치
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '현재 위치 (이대로 불러 주세요)',
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _passengerLocation ?? '위치 확인 중...',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),

              // 끄기 버튼 — 이 창을 닫는 유일한 길
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _onEmergencyDismiss,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white70),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                ),
                icon: const Icon(Icons.close),
                label: Text(message.dismissLabel,
                    style: const TextStyle(fontSize: 17)),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
  // 감지를 끝내고 '운행 요약' 화면으로 넘어간다.
  //   뒤로 가기를 누르면 바로 홈으로 나가지 않고, 이번 운행 요약을 먼저 보여 준다.
  //   요약 화면에서 뒤로 가면 홈으로 돌아간다. (pushReplacement 로 이 화면은 정리된다)
  void _finishSession() {
    if (_finishing) return;
    _finishing = true;
    _stats.finish();
    _tts.stop();
    _audioPlayer.stop();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => SessionSummaryScreen(stats: _stats)),
    );
  }

  bool _finishing = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finishSession();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('감지 화면'),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        children: [
          // ── 카메라 미리보기 (비율 보존) ─────────────────────────
          Positioned.fill(
            child: _isCameraReady && _cameraController != null
                ? Center(
                    child: AspectRatio(
                      aspectRatio: 1 / _cameraController!.value.aspectRatio,
                      child: CameraPreview(_cameraController!),
                    ),
                  )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(_initStatus),
                      ],
                    ),
                  ),
          ),

          // ── 위험/졸음 상태 시 화면 테두리 ───────────────────────
          if (_state != DriverState.normal)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: _stateColor(_state), width: 12),
                  ),
                ),
              ),
            ),

          // ── 상단 영역: 디버그 정보창 / 정차 버튼 / 개발자 테스트 ────
          //   서로 겹치지 않도록 위에서 아래로 한 줄씩 쌓는다.
          //   (정보창은 줄바꿈으로 높이가 달라지므로 따로 위치를 박지 않는다)
          Positioned(
            left: 16,
            right: 16,
            top: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 디버그 정보창 (EAR / 기울기 / 얼굴 검출)
                //   설정 → 개발자 옵션 → 디버그 정보창 으로 켜고 끈다.
                if (_showDebugInfo)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '얼굴 ${_detector.lastFaceDetected ? "✓" : "✗"}   '
                      'EAR ${_detector.lastEar.toStringAsFixed(2)}   '
                      // 정차·선글라스 모드에서는 눈 윤곽을 뽑지 않으므로 '-' 로 보여 준다
                      '윤곽 ${!_detector.needsEyes ? "-" : _detector.lastEyeSource.mark}   '
                      '기울기 ${_detector.lastTiltDeg.toStringAsFixed(1)}°   '
                      '크기 ${(_driverSizeRatio * 100).toStringAsFixed(1)}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                if (_showDebugInfo) const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 정차 모드 토글 (기사가 직접 누름)
                    //   충격 테스트와 한 줄에 놓이면 가로가 모자랄 수 있으므로
                    //   Flexible 로 감싸 남는 폭 안에서 글자가 줄바꿈되게 한다.
                    //   (안 감싸면 'RIGHT OVERFLOWED' 줄무늬가 생긴다)
                    Flexible(child: _buildStopToggle()),
                    const SizedBox(width: 8),
                    // ── 개발자 옵션: 충격 감지 테스트 ─────────────────
                    //   설정 → 개발자 옵션 → 충격 테스트 를 켰을 때만 나온다.
                    //   실제로 차를 들이받아 볼 수 없으므로, 버튼으로 '지금 충격이
                    //   있었다'고 알려 사고 판정 흐름을 확인한다.
                    //   현재 가속도(m/s²)와 최대값도 같이 보여 기준값을 정하는 데 쓴다.
                    if (_devMode)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '가속도 ${(_impact?.lastMagnitude ?? 0).toStringAsFixed(1)}'
                              ' / 최대 ${(_impact?.peakMagnitude ?? 0).toStringAsFixed(1)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          // 짧게 누르기: 충격만 발생 (5초 안에 졸음·쓰러짐이면 사고 판정)
                          // 길게 누르기: 신고 카운트다운 화면을 바로 확인
                          GestureDetector(
                            onLongPress: () => _startEmergency(EmergencyReason.accident),
                            child: FilledButton.icon(
                              onPressed: () => _impact?.simulate(),
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.deepPurple,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 8),
                              ),
                              icon: const Icon(Icons.bolt, size: 18),
                              label: const Text('충격 테스트',
                                  style: TextStyle(fontSize: 13)),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),

          // ── 긴급 화면 (하나로 통합) ─────────────────────────────
          //   쓰러짐 3초 / 사고 의심 / 신고 카운트다운을 한 화면에서 처리한다.
          //   화면이 겹쳐 뜨지 않도록 여기 한 곳에서만 그린다.
          if (_emergencyReason != null)
            Positioned.fill(child: _buildEmergencyOverlay()),

          // ── 졸음 경보 해제 후 길 안내 바 ────────────────────────
          //   경보가 풀린 뒤에만, 작게, 화면 아래쪽에 띄운다.
          //   누르면 지도 앱이 열려 실제 길 안내가 시작된다.
          //   긴급 화면(쓰러짐·사고 의심·신고 카운트다운)이 떠 있는 동안은 숨긴다.
          //   긴급 화면 위에 겹쳐 보이면 신고 버튼 등을 가리기 때문이다.
          //   (표시 시간 타이머는 계속 돌아서, 긴급 화면이 먼저 닫히면 남은 시간 동안 다시 보인다)
          if (_showRouteBar &&
              _restAreas.lastNearest != null &&
              _emergencyReason == null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 112,
              child: Material(
                color: Colors.black.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  onTap: _openRestAreaRoute,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                    child: Row(
                      children: [
                        const Icon(Icons.local_parking,
                            color: Colors.lightBlueAccent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_restAreas.lastNearest!.road} '
                                '${_restAreas.lastNearest!.name} 졸음쉼터 '
                                '· ${(_restAreas.lastNearestMeters / 1000).toStringAsFixed(1)}km',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                '눌러서 지도 앱으로 길 안내',
                                style: TextStyle(
                                    color: Colors.white60, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _hideRouteBar,
                          icon: const Icon(Icons.close,
                              color: Colors.white54, size: 20),
                          tooltip: '닫기',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // ── 하단 큰 상태 라벨 ──────────────────────────────────
          //   긴급 창이 떠 있는 동안은 그리지 않는다. 이 라벨은 Stack 에서 긴급 창보다
          //   나중에 그려져 창 위에 겹쳐 보이고, 창 아래쪽(끄기 버튼 등)을 가리기 때문이다.
          //   (이 순서와 무관하게 안 보이도록 조건으로 뺀다)
          if (_emergencyReason == null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                // 정차 중이고 별일 없으면 주황 "정차 중"으로 보여 준다.
                // (졸음 감지가 꺼져 있다는 사실이 큰 라벨에서도 보이도록)
                color: (_stopped && _state == DriverState.normal
                        ? Colors.orange
                        : _stateColor(_state))
                    .withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _stopped && _state == DriverState.normal
                    ? '⏸ 정차 중 · 졸음 경고 꺼짐'
                    : _stateText(_state),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
