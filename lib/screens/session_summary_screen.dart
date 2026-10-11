import 'package:flutter/material.dart';

import '../services/session_summary.dart';

// 감지를 끝낸 뒤 보여 주는 '이번 운행 요약' 화면.
// 감지 화면에서 뒤로 가면 이 화면이 대신 열리고, 여기서 뒤로 가면 홈으로 돌아간다.
class SessionSummaryScreen extends StatelessWidget {
  final SessionStats stats;
  const SessionSummaryScreen({super.key, required this.stats});

  String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  // 한 줄 총평 — 가장 위험한 것을 먼저 말한다
  (String, Color, IconData) _verdict() {
    if (stats.passengerAlertCount > 0 || stats.collapsedCount > 0) {
      return ('위험 상황이 있었습니다', Colors.red, Icons.warning_amber_rounded);
    }
    if (stats.drowsyCount > 0) {
      return ('졸음이 감지되었습니다', Colors.orange, Icons.bedtime);
    }
    if (stats.impactCount > 0) {
      return ('충격이 감지되었습니다', Colors.orange, Icons.bolt);
    }
    return ('이상 없이 운행했습니다', Colors.green, Icons.check_circle);
  }

  @override
  Widget build(BuildContext context) {
    final (title, color, icon) = _verdict();
    final events = stats.events;

    return Scaffold(
      appBar: AppBar(
        title: const Text('운행 요약'),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ── 총평 ────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              border: Border.all(color: color.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(icon, color: color, size: 40),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: color)),
                      const SizedBox(height: 4),
                      Text(
                        '${_clock(stats.startedAt)} ~ '
                        '${_clock(stats.endedAt ?? DateTime.now())}',
                        style: TextStyle(color: Colors.grey[700]),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ── 시간 ────────────────────────────────────────────
          const _SectionTitle('시간'),
          _Row('총 감지 시간', formatDuration(stats.totalDuration)),
          _Row('정차 시간', formatDuration(stats.stoppedDuration),
              note: '졸음 경고를 꺼 둔 시간'),
          _Row('졸음 감지 동작 시간', formatDuration(stats.activeDuration)),
          const Divider(height: 28),

          // ── 졸음 ────────────────────────────────────────────
          const _SectionTitle('졸음'),
          _Row('횟수', '${stats.drowsyCount}회'),
          _Row('총 졸음 시간', formatDuration(stats.drowsyTotal),
              note: '경보가 울린 시간'),
          _Row('가장 길었던 졸음', formatDuration(stats.drowsyLongest)),
          const Divider(height: 28),

          // ── 위험 ────────────────────────────────────────────
          const _SectionTitle('위험 상황'),
          _Row('쓰러짐', '${stats.collapsedCount}회 · '
              '${formatDuration(stats.collapsedTotal)}'),
          _Row('충격', stats.impactCount == 0
              ? '0회'
              : '${stats.impactCount}회 · 최대 '
                  '${stats.peakImpact.toStringAsFixed(1)} m/s²'),
          _Row('승객 알림', '${stats.passengerAlertCount}회'),
          const Divider(height: 28),

          // ── 사건 목록 ───────────────────────────────────────
          const _SectionTitle('사건 목록'),
          if (events.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text('기록된 사건이 없습니다',
                  style: TextStyle(color: Colors.grey[600])),
            )
          else
            for (final e in events)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Text(_clock(e.start),
                    style: const TextStyle(fontFamily: 'monospace')),
                title: Text(e.kind.label +
                    (e.simulated ? ' (테스트)' : '')),
                trailing: Text(_trailing(e),
                    style: TextStyle(color: Colors.grey[700])),
              ),
        ],
      ),
      // 홈 버튼은 화면 아래에 고정한다. SafeArea 로 안드로이드 내비게이션 바
      // (3버튼/제스처 바)와 겹치지 않게 하고, 목록이 길어도 항상 보인다.
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('홈으로'),
            ),
          ),
        ),
      ),
    );
  }

  // 사건 오른쪽 값: 지속 시간 또는 가속도
  String _trailing(SessionEvent e) {
    if (e.kind == SessionEventKind.impact) {
      return e.magnitude == null
          ? ''
          : '${e.magnitude!.toStringAsFixed(1)} m/s²';
    }
    if (e.duration == Duration.zero &&
        (e.kind == SessionEventKind.alertCollapsed ||
            e.kind == SessionEventKind.alertAccident)) {
      return '';
    }
    return formatDuration(e.duration);
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      );
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  final String? note;
  const _Row(this.label, this.value, {this.note});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label),
                  if (note != null)
                    Text(note!,
                        style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                ],
              ),
            ),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );
}
