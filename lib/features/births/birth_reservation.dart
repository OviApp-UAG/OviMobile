import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';

enum MotherReservationStatus {
  idle,
  checking,
  held,
  revalidating,
  conflict,
  offline,
  unavailable,
  expired,
}

final class _ReservationAttempt {
  _ReservationAttempt(this.path, this.coordination, this.isAuthorized);

  final String path;
  final _ReservationCoordination coordination;
  final claim = Object();
  final bool Function() isAuthorized;
  bool releaseOnExit = false;
  String? id;
  int nextHeartbeat = 0;
  int lastResponse = 0;
  int pendingHeartbeats = 0;
}

// API-023 can reuse an ID across sessions of the same account and device.
/// Share only arbitration by server and route, never credentials or access.
final class _ReservationCoordination {
  _ReservationCoordination(this.key);

  static final _entries = <Uri, _ReservationCoordination>{};
  static _ReservationCoordination forRoute(Uri key) =>
      _entries.putIfAbsent(key, () => _ReservationCoordination(key));

  final Uri key;
  final claims = <Object>{};
  final released = <String>{};
  int acquisitions = 0;
  Future<void>? deletion;
  Timer? cooldown;

  void prune() {
    // Only outstanding acquisition replies can still report a released ID.
    if (acquisitions == 0) released.clear();
    if (claims.isEmpty &&
        acquisitions == 0 &&
        deletion == null &&
        cooldown == null &&
        identical(_entries[key], this)) {
      _entries.remove(key);
    }
  }

  void waitForExpiry(Duration duration) {
    cooldown?.cancel();
    cooldown = Timer(duration, () {
      cooldown = null;
      prune();
    });
  }
}

/// DOC-002 adapter for a client bound to one authenticated session.
final class MotherReservation extends ChangeNotifier {
  MotherReservation(
    this._client, {
    DateTime Function()? now,
    Duration Function()? elapsed,
  }) : _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _monotonicClock();

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final ApiClient _client;
  final DateTime Function() _now;
  static const heartbeat = Duration(seconds: 10);
  static const lifetime = Duration(seconds: 30);
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  final Duration Function() _elapsed;
  final _acquisitions = <String, Future<void>>{};
  _ReservationAttempt? _attempt;
  Timer? _heartbeat;
  Timer? _expiry;
  Duration? _deadline;
  DateTime? _serverExpiry;
  int _generation = 0;
  bool _disposed = false;
  MotherReservationStatus _status = MotherReservationStatus.idle;

  MotherReservationStatus get status {
    if (_status != MotherReservationStatus.held || _leaseCurrent) {
      return _status;
    }
    return _attempt!.pendingHeartbeats > 0
        ? MotherReservationStatus.revalidating
        : MotherReservationStatus.expired;
  }

  bool get _leaseCurrent =>
      _attempt?.isAuthorized() == true &&
      _deadline != null &&
      _elapsed() < _deadline! &&
      _serverExpiry!.isAfter(_now().toUtc());

  void _update(MotherReservationStatus status) {
    if (_disposed) return;
    _status = status;
    notifyListeners();
  }

  Future<void> acquire(
    String ranchId,
    String motherId, {
    required bool Function() isAuthorized,
  }) async {
    if (_disposed) return;
    if (!_uuid.hasMatch(ranchId) || !_uuid.hasMatch(motherId)) {
      unawaited(stop(release: true));
      _update(MotherReservationStatus.unavailable);
      return;
    }
    final path = 'ranches/$ranchId/animals/$motherId/birth-reservations/';
    unawaited(stop(release: _attempt?.path != path));
    final shared = _ReservationCoordination.forRoute(
      _client.config.resolve(path),
    );
    final attempt = _ReservationAttempt(path, shared, isAuthorized);
    shared.claims.add(attempt.claim);
    shared.acquisitions++;
    _attempt = attempt;
    final generation = _generation;
    final previous = _acquisitions[path];
    final work = _acquire(attempt, generation, previous);
    _acquisitions[path] = work;
    _update(MotherReservationStatus.checking);
    try {
      await work;
    } finally {
      if (identical(_acquisitions[path], work)) _acquisitions.remove(path);
      shared.acquisitions--;
      shared.prune();
    }
  }

  Future<void> _acquire(
    _ReservationAttempt attempt,
    int generation,
    Future<void>? previous,
  ) async {
    await previous;
    final shared = attempt.coordination;
    await shared.deletion;
    if (_generation != generation) return;
    if (shared.cooldown != null) {
      _fail(MotherReservationStatus.unavailable);
      return;
    }
    final sentAt = _elapsed();
    final result = await _client.post(
      attempt.path,
      body: const {},
      canSend: () => _generation == generation && attempt.isAuthorized(),
    );
    final lease = _readLease(result, 201);
    if (_generation != generation) {
      if (lease != null && attempt.releaseOnExit) {
        await _release(attempt, lease.$1);
      }
      return;
    }
    if (!attempt.isAuthorized() || lease == null) {
      _fail(
        attempt.isAuthorized()
            ? _failure(result, acquiring: true)
            : MotherReservationStatus.unavailable,
      );
      return;
    }
    attempt.id = lease.$1;
    if (!_confirm(attempt, generation, lease.$2, sentAt)) return;
    // Use the earlier of the server estimate and the monotonic send time.
    final serverTick =
        lease.$2.difference(_now().toUtc()) - (lifetime - heartbeat);
    final monotonicTick = sentAt + heartbeat - _elapsed();
    final untilFirstTick = serverTick < monotonicTick
        ? serverTick
        : monotonicTick;
    final delay = untilFirstTick < Duration.zero
        ? Duration.zero
        : untilFirstTick > heartbeat
        ? heartbeat
        : untilFirstTick;
    void startCadence() {
      if (_generation != generation) return;
      _heartbeat = Timer.periodic(heartbeat, (_) => _tick(attempt, generation));
      _tick(attempt, generation);
    }

    if (delay == Duration.zero) {
      startCadence();
    } else {
      _heartbeat = Timer(delay, startCadence);
    }
    _update(MotherReservationStatus.held);
  }

  void _tick(_ReservationAttempt attempt, int generation) {
    if (_generation != generation) return;
    if (!_leaseCurrent) {
      _expire(attempt);
    } else if (attempt.pendingHeartbeats < 2) {
      unawaited(_renew(attempt, generation));
    }
  }

  Future<void> _renew(_ReservationAttempt attempt, int generation) async {
    final sequence = ++attempt.nextHeartbeat;
    attempt.pendingHeartbeats++;
    final id = attempt.id!;
    final sentAt = _elapsed();
    final result = await _client.post(
      '${attempt.path}$id/heartbeat/',
      body: const {},
      canSend: () => _generation == generation && _leaseCurrent,
    );
    attempt.pendingHeartbeats--;
    if (_generation != generation) return;
    if (!attempt.isAuthorized()) {
      _fail(MotherReservationStatus.unavailable);
      return;
    }
    if (sequence > attempt.lastResponse) {
      attempt.lastResponse = sequence;
      final lease = _readLease(result, 200, expectedId: id);
      if (lease != null) {
        if ((_serverExpiry == null || !lease.$2.isBefore(_serverExpiry!)) &&
            _confirm(attempt, generation, lease.$2, sentAt)) {
          _update(MotherReservationStatus.held);
        }
      } else if (result is! ApiTransportError ||
          attempt.pendingHeartbeats == 0) {
        _fail(_failure(result, acquiring: false));
        return;
      }
    }
    if (_generation == generation && !_leaseCurrent) _expire(attempt);
  }

  (String, DateTime)? _readLease(
    ApiResult result,
    int status, {
    String? expectedId,
  }) {
    if (result is! ApiSuccess || result.statusCode != status) return null;
    final data = result.data;
    if (data is! Map ||
        data['id'] is! String ||
        !_uuid.hasMatch(data['id'] as String) ||
        (expectedId != null && expectedId != data['id']) ||
        data['heartbeat_seconds'] != heartbeat.inSeconds ||
        data['expires_at'] is! String) {
      return null;
    }
    final end = DateTime.tryParse(data['expires_at'] as String);
    if (end == null || !end.isUtc) return null;
    return (data['id'] as String, end);
  }

  bool _confirm(
    _ReservationAttempt attempt,
    int generation,
    DateTime end,
    Duration sentAt,
  ) {
    final elapsed = _elapsed();
    final reported = end.difference(_now().toUtc());
    final monotonic = sentAt + lifetime - elapsed;
    final bounded = reported < monotonic ? reported : monotonic;
    if (bounded <= Duration.zero) {
      _expire(attempt);
      return false;
    }
    _deadline = elapsed + bounded;
    _serverExpiry = end;
    _expiry?.cancel();
    _expiry = Timer(bounded, () {
      if (_generation == generation) _expire(attempt);
    });
    return true;
  }

  void _expire(_ReservationAttempt attempt) {
    if (attempt.pendingHeartbeats == 0) {
      _fail(MotherReservationStatus.expired);
    } else if (_status != MotherReservationStatus.revalidating) {
      _update(MotherReservationStatus.revalidating);
    }
  }

  MotherReservationStatus _failure(
    ApiResult result, {
    required bool acquiring,
  }) => switch (result) {
    ApiNormalizedError(statusCode: 409, code: 'STATE_CONFLICT') =>
      acquiring
          ? MotherReservationStatus.conflict
          : MotherReservationStatus.expired,
    ApiTransportError() => MotherReservationStatus.offline,
    _ => MotherReservationStatus.unavailable,
  };

  void _fail(MotherReservationStatus status) {
    _generation++;
    _heartbeat?.cancel();
    _expiry?.cancel();
    final attempt = _attempt;
    if (attempt != null) {
      attempt.coordination.claims.remove(attempt.claim);
      attempt.coordination.prune();
    }
    if (status == MotherReservationStatus.offline && _serverExpiry != null) {
      final remaining = _serverExpiry!.difference(_now().toUtc());
      if (remaining <= Duration.zero) {
        _update(MotherReservationStatus.expired);
        return;
      }
      _expiry = Timer(
        remaining,
        () => _update(MotherReservationStatus.expired),
      );
    }
    _update(status);
  }

  Future<void> _release(_ReservationAttempt attempt, String id) async {
    final shared = _ReservationCoordination.forRoute(attempt.coordination.key);
    bool blocked = false;
    bool canSend() {
      final allowed = attempt.isAuthorized() && shared.claims.isEmpty;
      blocked |= !allowed;
      return allowed;
    }

    if (!canSend() ||
        shared.deletion != null ||
        shared.released.contains(id) ||
        shared.cooldown != null) {
      shared.prune();
      return;
    }
    final work = _client
        .delete('${attempt.path}$id/', canSend: canSend)
        .then<void>((result) {
          if (result case ApiSuccess(statusCode: 204)) {
            shared.released.add(id);
          } else if (!blocked) {
            // Wait for the old lease to lapse before sending another acquiring POST.
            shared.waitForExpiry(lifetime);
          }
        });
    shared.deletion = work;
    try {
      await work;
    } finally {
      shared.deletion = null;
      shared.prune();
    }
  }

  Future<void> stop({required bool release}) async {
    _generation++;
    _heartbeat?.cancel();
    _expiry?.cancel();
    final attempt = _attempt;
    final id = attempt?.id;
    _attempt = null;
    _deadline = null;
    _serverExpiry = null;
    _status = MotherReservationStatus.idle;
    if (attempt == null) return;
    attempt.coordination.claims.remove(attempt.claim);
    if (release && attempt.isAuthorized()) {
      if (id == null) {
        attempt.releaseOnExit = true;
      } else {
        await _release(attempt, id);
      }
    }
    attempt.coordination.prune();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop(release: false));
    super.dispose();
  }
}
