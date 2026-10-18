import 'package:flutter/material.dart';
import '../services/storage.dart';
import 'calibration_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  double _threshold = 0.3;
  bool _soundOn = true;
  bool _sunglassesMode = false;
  bool _devMode = false; // 개발자 옵션
  bool _debugInfo = false; // 개발자 옵션: 감지 화면 디버그 정보창
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await Storage.loadThreshold();
    final s = await Storage.loadSoundOn();
    final sg = await Storage.loadSunglassesMode();
    final d = await Storage.loadDevMode();
    final di = await Storage.loadDebugInfo();
    if (!mounted) return;
    setState(() {
      _threshold = t;
      _soundOn = s;
      _sunglassesMode = sg;
      _devMode = d;
      _debugInfo = di;
      _loading = false;
    });
  }

  // 자동 보정 화면을 열고, 돌아오면 새 임계값을 다시 읽어 슬라이더에 반영
  Future<void> _openCalibration() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CalibrationScreen()),
    );
    final t = await Storage.loadThreshold();
    if (!mounted) return;
    setState(() => _threshold = t);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('설정'),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text(
              '졸음 판정 민감도',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'EAR(눈 종횡비) 값이 ${_threshold.toStringAsFixed(2)} 미만이면 눈을 감은 것으로 봅니다.\n'
              '값이 높을수록 더 쉽게 감았다고 판정합니다.\n'
              '권장값: 0.25 (파이썬 EAR_THRESHOLD 와 동일)',
              style: TextStyle(color: Colors.grey[700], fontSize: 13),
            ),
          ),
          Slider(
            value: _threshold,
            min: 0.10,
            max: 0.40,
            divisions: 30,
            label: _threshold.toStringAsFixed(2),
            onChanged: (v) => setState(() => _threshold = v),
            onChangeEnd: (v) => Storage.saveThreshold(v),
          ),
          // 실험 기능: 카메라로 직접 측정해 내 눈에 맞는 민감도 찾기
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _openCalibration,
                icon: const Icon(Icons.face_retouching_natural),
                label: const Text('민감도 자동 보정 (실험)'),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '카메라로 내 눈을 측정해 가장 알맞은 민감도를 자동으로 찾아줍니다.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('경고음'),
            subtitle: const Text('졸음 감지 시 소리로 알립니다'),
            value: _soundOn,
            onChanged: (v) async {
              setState(() => _soundOn = v);
              await Storage.saveSoundOn(v);
            },
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('😎 선글라스 모드'),
            subtitle: const Text('눈 깜빡임(EAR)을 무시하고 고개 움직임만으로 감지합니다.'),
            value: _sunglassesMode,
            onChanged: (v) async {
              setState(() => _sunglassesMode = v);
              await Storage.saveSunglassesMode(v);
            },
          ),
          const Divider(),
          // ── 개발자 옵션 ────────────────────────────────────────
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              '개발자 옵션',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.analytics_outlined),
            title: const Text('디버그 정보창'),
            subtitle: const Text(
              '감지 화면 위쪽에 얼굴·EAR·윤곽·기울기·크기 값을 표시합니다',
            ),
            value: _debugInfo,
            onChanged: (v) async {
              setState(() => _debugInfo = v);
              await Storage.saveDebugInfo(v);
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.bolt),
            title: const Text('충격 테스트'),
            subtitle: const Text(
              '감지 화면에 충격 테스트 버튼과 가속도 값을 표시합니다',
            ),
            value: _devMode,
            onChanged: (v) async {
              setState(() => _devMode = v);
              await Storage.saveDevMode(v);
            },
          ),
          if (_devMode)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                '감지 화면 오른쪽 위에 버튼이 생깁니다.\n'
                '· 짧게 누르기: 충격이 발생한 것으로 처리 '
                '(5초 안에 졸음·쓰러짐이 잡히면 사고로 판정)\n'
                '· 길게 누르기: 신고 카운트다운 화면을 바로 확인\n'
                '버튼 위 숫자는 현재 가속도와 최대값(m/s²)입니다.',
                style: TextStyle(color: Colors.grey[700], fontSize: 13),
              ),
            ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text(
              '앱 정보',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Sleepless'),
            subtitle: Text('버전 1.0.0 · 한국코드페어 출품작'),
          ),
        ],
      ),
    );
  }
}
