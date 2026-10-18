import 'package:flutter/material.dart';

// 긴급 창의 카운트다운 줄 ("10초 뒤 119 통화 화면이 열립니다").
//
// 남은 초가 줄어들어도 박스의 높이·폭이 변하지 않게 만든다.
//   · 한 줄로만 그린다. '10초'(두 자리)가 '9초'(한 자리)보다 길어서 좁은 화면에서
//     줄바꿈되면 박스가 두 줄 높이로 커졌다가 줄어드는 문제가 있었다.
//     → 한 줄 고정 + 길면 글자 크기를 줄여(FittedBox) 항상 같은 높이를 쓴다.
//   · 숫자 폭을 같게(tabularFigures) 해서 숫자가 바뀔 때 글자가 흔들리지 않게 한다.
//   · 높이를 고정한다.
class EmergencyCountdownBanner extends StatelessWidget {
  final String text;
  const EmergencyCountdownBanner({super.key, required this.text});

  // 박스 높이 (글자 크기가 줄어도 이 높이를 유지한다)
  static const double height = 60;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.bold,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}