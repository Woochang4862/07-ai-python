import 'package:flutter/material.dart';
import '../services/storage.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<DrowsyEvent> _events = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final events = await Storage.loadHistory();
    if (!mounted) return;
    setState(() {
      _events = events;
      _loading = false;
    });
  }

  Future<void> _confirmAndClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('기록 전체 삭제'),
        content: const Text('모든 감지 기록을 지울까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await Storage.clearHistory();
      _load();
    }
  }

  String _formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  // 기록 종류별 아이콘·색
  //   경고 화면(쓰러짐·119)은 실제로 사람을 불러야 했던 상황이라
  //   졸음 기록과 한눈에 구분되도록 색을 다르게 한다.
  (IconData, Color) _kindStyle(EventKind kind) {
    switch (kind) {
      case EventKind.drowsy:
        return (Icons.warning_amber, Colors.amber.shade800);
      case EventKind.collapsed:
        return (Icons.airline_seat_flat, Colors.red);
      case EventKind.impact:
        return (Icons.crisis_alert, Colors.deepOrange);
      case EventKind.alertCollapsed:
        return (Icons.campaign, Colors.red.shade900);
      case EventKind.alertAccident:
        return (Icons.emergency, Colors.red.shade900);
    }
  }

  // 종류에 맞는 두 번째 줄.
  //   충격  : 가속도 크기 (테스트 버튼으로 만든 것이면 표시)
  //   그 외 : 눈 뜸 정도
  String _detailLine(DrowsyEvent e) {
    if (e.kind == EventKind.impact) {
      final mag = e.magnitude == null
          ? '가속도 값 없음'
          : '가속도 ${e.magnitude!.toStringAsFixed(1)} m/s²';
      return e.memo == null ? mag : '$mag · ${e.memo}';
    }
    return '왼쪽 눈 ${(e.leftEyeOpen * 100).toInt()}% / '
        '오른쪽 눈 ${(e.rightEyeOpen * 100).toInt()}%';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('감지 기록'),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        actions: [
          if (_events.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '전체 삭제',
              onPressed: _confirmAndClear,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _events.isEmpty
              ? const Center(
                  child: Text(
                    '기록이 없습니다',
                    style: TextStyle(color: Colors.grey, fontSize: 16),
                  ),
                )
              : ListView.separated(
                  itemCount: _events.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final e = _events[i];
                    final (icon, color) = _kindStyle(e.kind);
                    final isAlert = e.kind == EventKind.alertCollapsed ||
                        e.kind == EventKind.alertAccident;
                    return ListTile(
                      leading: Icon(icon, color: color),
                      title: Text(
                        e.kind.label,
                        style: TextStyle(
                          color: color,
                          fontWeight:
                              isAlert ? FontWeight.bold : FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        '${_formatTime(e.time)}\n${_detailLine(e)}',
                      ),
                      isThreeLine: true,
                    );
                  },
                ),
    );
  }
}
