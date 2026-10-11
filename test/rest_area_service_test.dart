import 'package:flutter_test/flutter_test.dart';

import 'package:codefair_project/services/rest_area_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('졸음쉼터 CSV 를 읽는다', () async {
    final service = RestAreaService();
    await service.load();
    expect(service.isLoaded, isTrue);
  });

  test('오창 졸음쉼터 좌표에서 가장 가까운 곳은 오창', () async {
    final service = RestAreaService();
    await service.load();
    final found = service.nearest(36.734646, 127.456615);
    expect(found, isNotNull);
    final (area, meters) = found!;
    expect(area.name, '오창');
    expect(meters, lessThan(10));
  });
}
