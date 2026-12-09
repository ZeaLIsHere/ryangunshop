import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ryangunshop/core/config/server_clock.dart';

void main() {
  tearDown(ServerClock.resetForTesting);

  test('parseHttpDate mengurai format header HTTP Date dengan tepat', () {
    final parsed = ServerClock.parseHttpDate('Thu, 10 Dec 2026 07:15:30 GMT');
    expect(parsed, DateTime.utc(2026, 12, 10, 7, 15, 30));
    expect(ServerClock.parseHttpDate('invalid'), isNull);
  });

  test('syncFromHttp menyelaraskan waktu server dan menandai isSynced', () async {
    expect(ServerClock.isSynced, isFalse);
    final client = MockClient(
      (_) async => http.Response(
        '',
        204,
        headers: {'date': 'Thu, 10 Dec 2026 10:00:00 GMT'},
      ),
    );
    final synced = await ServerClock.syncFromHttp(client: client);
    expect(ServerClock.isSynced, isTrue);
    expect(synced, isNotNull);
    final nowUtc = ServerClock.now().toUtc();
    expect(nowUtc.year, 2026);
    expect(nowUtc.month, 12);
    expect(nowUtc.day, 10);
    expect(nowUtc.hour, 10);
  });

  test('setForTesting menimpa waktu server untuk pengujian deterministik', () {
    final fixed = DateTime(2026, 12, 10, 12, 30);
    ServerClock.setForTesting(fixed);
    expect(ServerClock.isSynced, isTrue);
    expect(ServerClock.now(), fixed);
  });
}
