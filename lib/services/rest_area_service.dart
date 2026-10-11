// 졸음쉼터 안내 서비스
// ─────────────────────────────────────────────────────────
// 졸음이 감지되면 "가장 가까운 졸음쉼터"를 찾아 길 안내에 쓴다.
//
// [데이터]
//   공공데이터포털 '전국졸음쉼터표준데이터'(한국도로공사)를
//   assets/data/rest_areas.csv 로 정리해 앱에 넣었다.
//   → 인터넷이 안 되는 곳(산길·터널 근처)에서도 작동한다.
//   CSV 형식: name,road,direction,lat,lng
//
// [동작]
//   - load()          : CSV 를 읽어 메모리에 올린다 (앱에서 1번만)
//   - nearest(위도,경도) : 가장 가까운 졸음쉼터와 거리(m)를 돌려준다
//   - currentPosition(): 현재 위치 (못 받으면 null)
//
// [한계]
//   직선거리로 가장 가까운 곳을 고른다. 도로를 따라 간 거리가 아니고,
//   이미 지나친(뒤쪽) 쉼터나 반대 방향 쉼터가 골라질 수도 있다.

import 'package:flutter/services.dart' show rootBundle;
import 'package:geolocator/geolocator.dart';

class RestArea {
  final String name;      // 졸음쉼터명
  final String road;      // 도로노선명 (예: 경부선)
  final String direction; // 도로노선방향 (예: 부산방향)
  final double lat;
  final double lng;

  const RestArea({
    required this.name,
    required this.road,
    required this.direction,
    required this.lat,
    required this.lng,
  });
}

class RestAreaService {
  List<RestArea> _areas = [];
  bool get isLoaded => _areas.isNotEmpty;

  // 가장 최근에 찾은 '가장 가까운 쉼터'와 거리(m).
  // 졸음 경보가 풀린 뒤 길 안내 버튼을 띄울 때 다시 쓴다.
  RestArea? lastNearest;
  double lastNearestMeters = 0;

  // CSV 읽기 — 첫 줄은 제목 줄이라 건너뛴다
  Future<void> load() async {
    final raw = await rootBundle.loadString('assets/data/rest_areas.csv');
    final areas = <RestArea>[];
    for (final line in raw.split('\n').skip(1)) {
      final cols = line.trim().split(',');
      if (cols.length < 5) continue;
      final lat = double.tryParse(cols[3]);
      final lng = double.tryParse(cols[4]);
      if (lat == null || lng == null) continue;
      areas.add(RestArea(
        name: cols[0],
        road: cols[1],
        direction: cols[2],
        lat: lat,
        lng: lng,
      ));
    }
    _areas = areas;
  }

  // 가장 가까운 졸음쉼터 찾기 (전부 거리를 재서 제일 작은 것)
  (RestArea, double)? nearest(double lat, double lng) {
    RestArea? best;
    double bestMeters = double.infinity;
    for (final a in _areas) {
      final m = Geolocator.distanceBetween(lat, lng, a.lat, a.lng);
      if (m < bestMeters) {
        best = a;
        bestMeters = m;
      }
    }
    return best == null ? null : (best, bestMeters);
  }

  // 현재 위치 받기
  //   1) 마지막으로 알던 위치가 있으면 바로 사용 (빠름)
  //   2) 없으면 새로 측정하되 5초까지만 기다린다
  //   권한이 없거나 실패하면 null → 위치 없이 안내한다.
  Future<Position?> currentPosition() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) return last;
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 5),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  // 119 에 불러줄 '현재 위치' 문장 만들기
  //   예) 중부선 오창 졸음쉼터 부근 (위도 36.734646, 경도 127.456615)
  //   기사가 쓰러졌을 때 승객이 화면을 그대로 읽어 신고할 수 있게 한다.
  //   주소 변환에는 인터넷이 필요하므로, 가진 데이터로 기준점을 만들어 준다.
  Future<String?> buildLocationLine() async {
    final pos = await currentPosition();
    if (pos == null) return null;
    final coords = '위도 ${pos.latitude.toStringAsFixed(6)}, '
        '경도 ${pos.longitude.toStringAsFixed(6)}';
    final found = isLoaded ? nearest(pos.latitude, pos.longitude) : null;
    if (found == null) return coords;
    final (area, meters) = found;
    final km = (meters / 1000).toStringAsFixed(1);
    return '${area.road} ${area.name} 졸음쉼터에서 ${km}km 지점\n$coords';
  }

  // 가장 가까운 졸음쉼터를 찾아 기억해 둔다.
  //   졸음 경보가 풀린 뒤 뜨는 '길 안내 바'가 이 값을 쓴다.
  //   찾았으면 true. (위치를 못 받거나 목록이 없으면 false)
  Future<bool> updateNearest() async {
    final pos = await currentPosition();
    if (pos == null || !isLoaded) return false;
    final found = nearest(pos.latitude, pos.longitude);
    if (found == null) return false;
    final (area, meters) = found;
    lastNearest = area;
    lastNearestMeters = meters;
    return true;
  }
}
