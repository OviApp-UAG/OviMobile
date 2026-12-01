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

http.Response response(
  int status,
  DateTime now, {
  String id = lease,
}) => http.Response(
  jsonEncode({
    'success': status < 300,
    if (status < 300)
      'data': {
        'id': id,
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
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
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
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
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
        unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
        await tester.pump();
        expect(reservation.status, state);
      }
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      reservation.stop(release: false);
      pending.complete(response(201, now));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.idle);
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.held);
      reservation.stop(release: false);
    },
  );
  testWidgets('late acquire after normal stop releases exactly once', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 25);
    final pending = Completer<http.Response>();
    final calls = <String>[];
    final reservation = MotherReservation(
      client((request) {
        calls.add(request.method);
        if (request.method == 'DELETE') {
          return Future.value(http.Response('', 204));
        }
        return pending.future;
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    await reservation.stop(release: true);
    pending.complete(response(201, now));
    await tester.pump();
    expect(calls, ['POST', 'DELETE']);
    await tester.pump(const Duration(seconds: 30));
    expect(calls, ['POST', 'DELETE']);
  });

  testWidgets('a pending heartbeat does not shift the next 10 second tick', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 25);
    final beats = <Completer<http.Response>>[];
    final reservation = MotherReservation(
      client((request) async {
        if (!request.url.path.endsWith('heartbeat/')) return response(201, now);
        final pending = Completer<http.Response>();
        beats.add(pending);
        return pending.future;
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    for (var tick = 0; tick < 2; tick++) {
      now = now.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
    }
    expect(beats, hasLength(2));
    beats[1].complete(response(200, now));
    await tester.pump();
    beats[0].complete(response(409, now));
    await tester.pump();
    expect(reservation.status, MotherReservationStatus.held);
    await reservation.stop(release: false);
  });
  for (final change in ['account', 'authorization', 'ranch']) {
    testWidgets('late acquire is not released after changing $change', (
      tester,
    ) async {
      final now = DateTime.utc(2026, 11, 25);
      final pending = Completer<http.Response>();
      final calls = <String>[];
      var account = 'original';
      var activeRanch = ranch;
      var authorized = true;
      final reservation = MotherReservation(
        client((request) {
          calls.add(request.method);
          return pending.future;
        }),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      unawaited(
        reservation.acquire(
          ranch,
          mother,
          isAuthorized: () =>
              account == 'original' && activeRanch == ranch && authorized,
        ),
      );
      await tester.pump();
      await reservation.stop(release: true);
      switch (change) {
        case 'account':
          account = 'another';
        case 'authorization':
          authorized = false;
        case 'ranch':
          activeRanch = 'another';
      }
      pending.complete(response(201, now));
      await tester.pump();
      expect(calls, ['POST']);
      expect(reservation.status, MotherReservationStatus.idle);
    });
  }

  testWidgets('a new acquisition of the same lease owns it before cleanup', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 25);
    final pending = Completer<http.Response>();
    final calls = <String>[];
    final reservation = MotherReservation(
      client((request) async {
        calls.add(request.method);
        return calls.length == 1 ? pending.future : response(201, now);
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    await reservation.stop(release: true);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    expect(calls, ['POST']);
    pending.complete(response(201, now));
    await tester.pump();
    expect(calls, ['POST', 'POST']);
    expect(reservation.status, MotherReservationStatus.held);
    await reservation.stop(release: false);
  });

  testWidgets('scope is checked again after awaiting the DELETE token', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 25);
    final newToken = Completer<String?>();
    var authorized = true;
    var tokenCalls = 0;
    final calls = <String>[];
    final reservation = MotherReservation(
      ApiClient(
        config: ApiConfig.parse('https://example.test') as ApiConfigured,
        httpClient: MockClient((request) async {
          calls.add(request.method);
          return response(201, now);
        }),
        accessTokenProvider: () =>
            ++tokenCalls == 1 ? 'old-token' : newToken.future,
      ),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(
      reservation.acquire(ranch, mother, isAuthorized: () => authorized),
    );
    await tester.pump();
    unawaited(reservation.stop(release: true));
    await tester.pump();
    expect(tokenCalls, 2);
    authorized = false;
    newToken.complete('new-token');
    await tester.pump();
    expect(calls, ['POST']);
  });

  testWidgets('a failed late DELETE is attempted only once', (tester) async {
    final now = DateTime.utc(2026, 11, 25);
    final pending = Completer<http.Response>();
    var deletions = 0;
    final reservation = MotherReservation(
      client((request) async {
        if (request.method == 'DELETE') {
          deletions++;
          throw http.ClientException('offline');
        }
        return pending.future;
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    await reservation.stop(release: true);
    pending.complete(response(201, now));
    await tester.pump();
    await reservation.stop(release: true);
    await tester.pump(const Duration(seconds: 30));
    expect(deletions, 1);
    expect(reservation.status, MotherReservationStatus.idle);
  });

  testWidgets(
    'initial response after 14s uses confirmed expiry and ticks immediately',
    (tester) async {
      final start = DateTime.utc(2026, 11, 25);
      var now = start;
      final acquire = Completer<http.Response>();
      final beat = Completer<http.Response>();
      var beats = 0;
      final reservation = MotherReservation(
        client((request) async {
          if (request.url.path.endsWith('heartbeat/')) {
            beats++;
            return beat.future;
          }
          return acquire.future;
        }),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      now = start.add(const Duration(seconds: 14));
      await tester.pump(const Duration(seconds: 14));
      acquire.complete(response(201, start));
      await tester.pump();
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.held);
      expect(beats, 1);
      await reservation.stop(release: false);
      beat.complete(response(200, now));
      await tester.pump();
    },
  );

  testWidgets(
    'pending response at expiry must confirm before the lease is usable',
    (tester) async {
      final start = DateTime.utc(2026, 11, 25);
      var now = start;
      final second = Completer<http.Response>();
      var beats = 0;
      final reservation = MotherReservation(
        client((request) async {
          if (!request.url.path.endsWith('heartbeat/')) {
            return response(201, start);
          }
          // First reply repeats the initial expiry, to place the second in flight at t30.
          return ++beats == 1 ? response(200, start) : second.future;
        }),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      for (var tick = 1; tick <= 3; tick++) {
        now = start.add(Duration(seconds: 10 * tick));
        await tester.pump(const Duration(seconds: 10));
      }
      expect(reservation.status, MotherReservationStatus.revalidating);
      expect(beats, 2);
      second.complete(response(200, start.add(const Duration(seconds: 21))));
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.held);
      await reservation.stop(release: false);
    },
  );

  for (final serverExpired in [false, true]) {
    testWidgets(
      'pending heartbeat ignores invalidated context (serverExpired=$serverExpired)',
      (tester) async {
        var now = DateTime.utc(2026, 11, 25);
        final beat = Completer<http.Response>();
        final calls = <String>[];
        var authorized = true;
        final reservation = MotherReservation(
          client((request) async {
            calls.add(request.method);
            return request.url.path.endsWith('heartbeat/')
                ? beat.future
                : response(201, now);
          }),
          now: () => now,
        );
        addTearDown(reservation.dispose);
        unawaited(
          reservation.acquire(ranch, mother, isAuthorized: () => authorized),
        );
        await tester.pump();
        now = now.add(const Duration(seconds: 10));
        await tester.pump(const Duration(seconds: 10));
        if (!serverExpired) {
          authorized = false;
          await reservation.stop(release: false);
        }
        beat.complete(response(serverExpired ? 409 : 200, now));
        await tester.pump();
        await tester.pump(const Duration(seconds: 40));
        expect(
          reservation.status,
          serverExpired
              ? MotherReservationStatus.expired
              : MotherReservationStatus.idle,
        );
        expect(calls, ['POST', 'POST']);
      },
    );
  }
  testWidgets('14 second heartbeat replies sustain ticks without piling up', (
    tester,
  ) async {
    final start = DateTime.utc(2026, 11, 25);
    var now = start;
    var pending = 0;
    var peak = 0;
    final ticks = <int>[];
    final reservation = MotherReservation(
      client((request) async {
        if (!request.url.path.endsWith('heartbeat/')) return response(201, now);
        final sentAt = now;
        ticks.add(now.difference(start).inSeconds);
        pending++;
        if (pending > peak) peak = pending;
        await Future<void>.delayed(const Duration(seconds: 14));
        pending--;
        return response(200, sentAt);
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    for (var second = 1; second <= 40; second++) {
      now = start.add(Duration(seconds: second));
      await tester.pump(const Duration(seconds: 1));
      expect(reservation.status, MotherReservationStatus.held);
    }
    expect(ticks, [10, 20, 30, 40]);
    expect(peak, 2);
    await reservation.stop(release: false);
    await tester.pump(const Duration(seconds: 15));
    expect(ticks, [10, 20, 30, 40]);
    expect(reservation.status, MotherReservationStatus.idle);
  });

  testWidgets('a lease with an uncertain DELETE is not reused', (tester) async {
    var now = DateTime.utc(2026, 11, 25);
    late DateTime expires;
    var posts = 0;
    const fresh = '00000000-0000-4000-8000-000000000004';
    final reservation = MotherReservation(
      client((request) async {
        if (request.method == 'DELETE') throw http.ClientException('offline');
        final id = posts++ == 0 || now.isBefore(expires) ? lease : fresh;
        expires = now.add(const Duration(seconds: 30));
        return response(201, now, id: id);
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    unawaited(reservation.stop(release: true));
    await tester.pump();
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    expect(posts, 1);
    expect(reservation.status, MotherReservationStatus.unavailable);
    now = now.add(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 30));
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    expect(posts, 2);
    expect(reservation.status, MotherReservationStatus.held);
    await reservation.stop(release: false);
  });

  testWidgets('normal exit releases once while a heartbeat reply is pending', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 11, 25);
    final beat = Completer<http.Response>();
    final calls = <String>[];
    final reservation = MotherReservation(
      client((request) async {
        calls.add(request.method);
        if (request.method == 'DELETE') return http.Response('', 204);
        return request.url.path.endsWith('heartbeat/')
            ? beat.future
            : response(201, now);
      }),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    now = now.add(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    unawaited(reservation.stop(release: true));
    await tester.pump();
    beat.complete(response(200, now));
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(calls, ['POST', 'POST', 'DELETE']);
    expect(reservation.status, MotherReservationStatus.idle);
  });

  for (final oldReplyFirst in [true, false]) {
    testWidgets(
      'two adapters preserve a reused ID (old reply first=$oldReplyFirst)',
      (tester) async {
        final now = DateTime.utc(2026, 11, 25);
        final replies = <Completer<http.Response>>[];
        String? serverLease;
        var deletes = 0;
        Future<http.Response> handle(http.Request request) async {
          if (request.method == 'DELETE') {
            deletes++;
            serverLease = null;
            return http.Response('', 204);
          }
          serverLease ??= lease;
          final reply = Completer<http.Response>();
          replies.add(reply);
          return reply.future;
        }

        final first = MotherReservation(client(handle), now: () => now);
        final second = MotherReservation(client(handle), now: () => now);
        addTearDown(second.dispose);
        unawaited(first.acquire(ranch, mother, isAuthorized: () => true));
        await tester.pump();
        await first.stop(release: true);
        first.dispose();
        unawaited(second.acquire(ranch, mother, isAuthorized: () => true));
        await tester.pump();
        expect(replies, hasLength(2));
        final sharedResponse = response(201, now, id: serverLease!);
        for (final index in oldReplyFirst ? [0, 1] : [1, 0]) {
          replies[index].complete(sharedResponse);
          await tester.pump();
        }
        expect(deletes, 0);
        expect(serverLease, lease);
        expect(second.status, MotherReservationStatus.held);
        unawaited(second.stop(release: true));
        await tester.pump();
        expect(deletes, 1);
      },
    );
  }

  for (final loseAccess in [false, true]) {
    testWidgets(
      'another adapter waits while DELETE is pending (lose access=$loseAccess)',
      (tester) async {
        final now = DateTime.utc(2026, 11, 25);
        final deleting = Completer<void>();
        var authorized = true;
        const nextLease = '00000000-0000-4000-8000-000000000004';
        String? serverLease;
        final calls = <String>[];
        Future<http.Response> handle(http.Request request) async {
          calls.add(request.method);
          if (request.method == 'DELETE') {
            await deleting.future;
            serverLease = null;
            return http.Response('', 204);
          }
          serverLease ??= calls.length == 1 ? lease : nextLease;
          return response(201, now, id: serverLease!);
        }

        final first = MotherReservation(client(handle), now: () => now);
        final second = MotherReservation(client(handle), now: () => now);
        addTearDown(first.dispose);
        addTearDown(second.dispose);
        unawaited(first.acquire(ranch, mother, isAuthorized: () => true));
        await tester.pump();
        unawaited(first.stop(release: true));
        await tester.pump();
        unawaited(
          second.acquire(ranch, mother, isAuthorized: () => authorized),
        );
        await tester.pump();
        expect(calls, ['POST', 'DELETE']);
        if (loseAccess) authorized = false;
        deleting.complete();
        await tester.pump();
        expect(calls, ['POST', 'DELETE', if (!loseAccess) 'POST']);
        expect(serverLease, loseAccess ? null : nextLease);
        expect(
          second.status,
          loseAccess
              ? MotherReservationStatus.unavailable
              : MotherReservationStatus.held,
        );
        await second.stop(release: false);
      },
    );
  }

  for (final renewal in [false, true]) {
    for (final backwards in [false, true]) {
      testWidgets(
        'clock adjustment does not extend a pending confirmation ($renewal, $backwards)',
        (tester) async {
          final start = DateTime.utc(2026, 11, 25);
          var elapsed = Duration.zero;
          var adjustment = Duration.zero;
          final pending = Completer<http.Response>();
          final other = Completer<http.Response>();
          var heartbeats = 0;
          final reservation = MotherReservation(
            client((request) async {
              if (!request.url.path.endsWith('heartbeat/')) {
                return renewal ? response(201, start) : pending.future;
              }
              return renewal && ++heartbeats == 1
                  ? pending.future
                  : other.future;
            }),
            now: () => start.add(elapsed + adjustment),
            elapsed: () => elapsed,
          );
          addTearDown(reservation.dispose);
          Future<void> advance(int seconds) async {
            elapsed += Duration(seconds: seconds);
            await tester.pump(Duration(seconds: seconds));
          }

          unawaited(
            reservation.acquire(ranch, mother, isAuthorized: () => true),
          );
          await tester.pump();
          if (renewal) await advance(10);
          await advance(14);
          adjustment = Duration(hours: backwards ? -1 : 1);
          final processedAt = start.add(Duration(seconds: renewal ? 10 : 0));
          pending.complete(response(renewal ? 200 : 201, processedAt));
          await tester.pump();
          if (backwards) {
            expect(reservation.status, MotherReservationStatus.held);
            await advance(16);
          }
          expect(reservation.status, isNot(MotherReservationStatus.held));
          await reservation.stop(release: false);
          other.complete(response(200, start));
          await tester.pump();
        },
      );
    }
  }

  testWidgets(
    'reversed server processing and reply order never extend a discarded heartbeat',
    (tester) async {
      final start = DateTime.utc(2026, 11, 25);
      var elapsed = Duration.zero;
      final replies = <Completer<http.Response>>[];
      final reservation = MotherReservation(
        client((request) async {
          if (!request.url.path.endsWith('heartbeat/')) {
            return response(201, start);
          }
          final reply = Completer<http.Response>();
          replies.add(reply);
          return reply.future;
        }),
        now: () => start.add(elapsed),
        elapsed: () => elapsed,
      );
      addTearDown(reservation.dispose);
      Future<void> advance(int seconds) async {
        elapsed += Duration(seconds: seconds);
        await tester.pump(Duration(seconds: seconds));
      }

      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      await advance(10);
      await advance(10);
      expect(replies, hasLength(2));
      // Requests were sent at t10 and t20. Server applies #2 first (t21)
      // and #1 next (t22). Deliver #2 before #1, despite #1 having a later expiry.
      await advance(2);
      replies[1].complete(
        response(200, start.add(const Duration(seconds: 21))),
      );
      await tester.pump();
      replies[0].complete(
        response(200, start.add(const Duration(seconds: 22))),
      );
      await tester.pump();
      expect(reservation.status, MotherReservationStatus.held);
      await advance(8);
      await advance(10);
      await advance(10);
      expect(reservation.status, isNot(MotherReservationStatus.held));
      await reservation.stop(release: false);
      for (final reply in replies.where((reply) => !reply.isCompleted)) {
        reply.complete(response(200, start));
      }
      await tester.pump();
    },
  );

  testWidgets(
    'a session-bound token provider denies mismatched credentials before UI updates',
    (tester) async {
      final now = DateTime.utc(2026, 11, 25);
      var credentialSession = 'original';
      final pendingToken = Completer<void>();
      final calls = <String>[];
      final reservation = MotherReservation(
        ApiClient(
          config: ApiConfig.parse('https://example.test') as ApiConfigured,
          httpClient: MockClient((request) async {
            calls.add(request.method);
            return response(201, now);
          }),
          accessTokenProvider: () async {
            if (calls.isNotEmpty) await pendingToken.future;
            return credentialSession == 'original' ? 'original-token' : null;
          },
        ),
        now: () => now,
      );
      addTearDown(reservation.dispose);
      unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
      await tester.pump();
      unawaited(reservation.stop(release: true));
      await tester.pump();
      credentialSession = 'replacement';
      pendingToken.complete();
      await tester.pump();
      expect(calls, ['POST']);
      await tester.pump(const Duration(seconds: 30));
    },
  );

  testWidgets('a stalled token does not retain the acquisition queue', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 11, 25);
    final pendingToken = Completer<String?>();
    var tokenCalls = 0;
    var posts = 0;
    final reservation = MotherReservation(
      ApiClient(
        config: ApiConfig.parse('https://example.test') as ApiConfigured,
        httpClient: MockClient((request) async {
          posts++;
          return response(201, now);
        }),
        accessTokenProvider: () =>
            ++tokenCalls == 1 ? pendingToken.future : 'session-token',
      ),
      now: () => now,
    );
    addTearDown(reservation.dispose);
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    unawaited(reservation.acquire(ranch, mother, isAuthorized: () => true));
    await tester.pump();
    expect(posts, 0);
    await tester.pump(const Duration(seconds: 15));
    expect(posts, 1);
    expect(reservation.status, MotherReservationStatus.held);
    pendingToken.complete('obsolete-token');
    await tester.pump();
    expect(posts, 1);
    await reservation.stop(release: false);
  });
}
