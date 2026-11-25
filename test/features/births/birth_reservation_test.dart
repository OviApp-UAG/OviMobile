import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/births/birth_reservation.dart';

const ranch = '00000000-0000-4000-8000-000000000001';
const mother = '00000000-0000-4000-8000-000000000002';
const lease = '00000000-0000-4000-8000-000000000003';
const path = '/api/v1/ranches/$ranch/animals/$mother/birth-reservations/';

ApiClient client(MockClientHandler handler) => ApiClient(
  config: ApiConfig.parse('https://example.test') as ApiConfigured,
  httpClient: MockClient(handler),
  accessTokenProvider: () => 'test-token',
);

http.Response response(int status, DateTime now) => http.Response(
  jsonEncode({
    'success': status < 300,
    if (status < 300)
      'data': {
        'id': lease,
        'expires_at': now.add(const Duration(seconds: 30)).toIso8601String(),
        'heartbeat_seconds': 10,
      }
    else
      'error': {'code': 'STATE_CONFLICT', 'message': 'fixture', 'details': []},
    'meta': {'request_id': 'fixture'},
  }),
  status,
  headers: {'x-request-id': 'fixture'},
);

void main() {
  testWidgets('renews at 10 seconds and releases with DELETE', (tester) async {
    var now = DateTime.utc(2026, 11, 25);
    final calls = <(String, String)>[];
    final reservation = MotherReservation(
      client((request) async {
        calls.add((request.method, request.url.path));
        if (request.method == 'DELETE') return http.Response('', 204);
        return response(
          request.url.path.endsWith('heartbeat/') ? 200 : 201,
          now,
        );
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother));
    await tester.pump();
    expect(reservation.status, MotherReservationStatus.held);
    now = now.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    expect(calls, [('POST', path), ('POST', '$path$lease/heartbeat/')]);
    reservation.stop(release: true);
    await tester.pump();
    expect(calls.last, ('DELETE', '$path$lease/'));
    await tester.pump(const Duration(seconds: 30));
    expect(calls.length, 3);
  });

  testWidgets(
    'expiry invalidates a pending heartbeat and ignores its late result',
    (tester) async {
      var now = DateTime.utc(2026, 11, 25);
      final pending = Completer<http.Response>();
      final reservation = MotherReservation(
        client(
          (request) async => request.url.path.endsWith('heartbeat/')
              ? pending.future
              : response(201, now),
        ),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      unawaited(reservation.acquire(ranch, mother));
      await tester.pump();
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      pending.complete(response(200, now));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.expired);
    },
  );

  testWidgets(
    'connection loss and conflict never count as a lease; retry can acquire',
    (tester) async {
      final now = DateTime.utc(2026, 11, 25);
      var attempts = 0;
      final pending = Completer<http.Response>();
      final reservation = MotherReservation(
        client((_) async {
          switch (++attempts) {
            case 1:
              throw http.ClientException('offline');
            case 2:
              return response(409, now);
            case 3:
              return pending.future;
            default:
              return response(201, now);
          }
        }),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      for (final state in [
        MotherReservationStatus.offline,
        MotherReservationStatus.conflict,
      ]) {
        unawaited(reservation.acquire(ranch, mother));
        await tester.pump();
        expect(reservation.status, state);
      }
      unawaited(reservation.acquire(ranch, mother));
      await tester.pump();
      reservation.stop(release: false);
      pending.complete(response(201, now));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.idle);
      unawaited(reservation.acquire(ranch, mother));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.held);
      reservation.stop(release: false);
    },
  );
}
