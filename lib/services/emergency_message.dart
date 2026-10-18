// 긴급 창(승객 신고 창)의 문구
// ─────────────────────────────────────────────────────────
// 쓰러짐 경고와 충격(사고 의심) 경고는 '같은 창'을 쓴다.
// 창의 구성(제목 · 상세 · [카운트다운] · 안내 · 119 버튼 · 위치 · 끄기 버튼)은
// 항상 같고, 상황에 따라 문장만 달라진다. 그 문장을 여기 한 곳에 모아 둔다.
//
//   상황                          reason      counting
//   ──────────────────────────────────────────────────────────
//   기사가 3초 넘게 쓰러짐         collapsed   true  (10초 카운트다운 중)
//   충격 직후 기사가 반응 없음      accident    true  (10초 카운트다운 중)
//   카운트다운이 끝남(신고 안내)    둘 다       false
//
// 쓰러짐과 충격은 같은 흐름이다: 창이 열리면 먼저 카운트다운(취소할 수 있음) →
// 끝나면 119 통화 화면이 열리고 창은 '신고 안내' 문구로 바뀐다.
//
// 화면 위젯과 음성(TTS)이 모두 이 함수의 결과를 쓰므로,
// 화면에 보이는 말과 승객에게 들리는 말이 어긋나지 않는다.

// 긴급 창이 뜬 이유
enum EmergencyReason { collapsed, accident }

class EmergencyMessage {
  // 화면 제목 (상황)
  final String title;
  // 제목 아래 한 줄 설명 (왜 떴는지)
  final String detail;
  // 카운트다운 중일 때만 있는 안내 (아니면 null)
  final String? countdown;
  // 승객이 무엇을 하면 되는지
  final String instruction;
  // 119 버튼 글자 (항상 있다)
  final String callLabel;
  // 창을 끄는 버튼 글자 (항상 있다. 카운트다운 중에는 '취소')
  final String dismissLabel;
  // 승객에게 들려주는 음성 안내
  final String speech;

  const EmergencyMessage({
    required this.title,
    required this.detail,
    required this.instruction,
    required this.callLabel,
    required this.dismissLabel,
    required this.speech,
    this.countdown,
  });
}

// 카운트다운 시간(초). 화면·음성이 같은 값을 쓰도록 여기서 정한다.
const int emergencyCountdownSeconds = 10;

EmergencyMessage emergencyMessage(
  EmergencyReason reason, {
  bool counting = false,
  int secondsLeft = emergencyCountdownSeconds,
}) {
  // 상황별로 달라지는 부분은 이 두 가지뿐이다.
  final isAccident = reason == EmergencyReason.accident;
  final title = isAccident ? '사고가 발생했을 수 있습니다' : '기사님이 쓰러졌습니다';
  final detail = isAccident
      ? '충격이 감지되었고, 기사님이 반응하지 않습니다'
      : '기사님이 3초 넘게 쓰러져 있습니다';

  if (counting) {
    // 카운트다운 단계 — 쓰러짐/사고 의심 모두 같은 문장 틀을 쓴다.
    return EmergencyMessage(
      title: title,
      detail: detail,
      countdown: '$secondsLeft초 뒤 119 통화 화면이 열립니다',
      instruction: '지금 바로 신고하려면 119 버튼을, 신고가 필요 없으면 취소를 눌러 주세요',
      callLabel: _callLabel,
      dismissLabel: '취소 (괜찮습니다)',
      speech: isAccident
          ? '사고가 의심됩니다. 신고가 필요없으면 화면의 취소를 눌러 주세요.'
          : '기사님이 쓰러졌습니다. 신고가 필요없으면 화면의 취소를 눌러 주세요.',
    );
  }

  // 신고 안내 단계 — 카운트다운이 끝났거나, 취소했지만 아직 쓰러져 있을 때
  return EmergencyMessage(
    title: title,
    detail: detail,
    instruction: '승객 여러분, 아래 버튼을 눌러 119에 신고해 주세요',
    callLabel: _callLabel,
    dismissLabel: '괜찮습니다 (알림 끄기)',
    speech: isAccident
        ? '사고가 발생했을 수 있습니다. 승객 여러분, 화면의 119 신고 버튼을 눌러 주세요.'
        : '기사님이 쓰러졌습니다. 승객 여러분, 화면의 119 신고 버튼을 눌러 주세요.',
  );
}

const String _callLabel = '119 신고하기';