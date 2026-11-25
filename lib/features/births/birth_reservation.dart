import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/api_client.dart';
import '../../api/api_result.dart';

enum MotherReservationStatus {
  idle,
  checking,
  held,
  conflict,
  offline,
  unavailable,
  expired,
}

/// Provisional DOC-002 adapter. Supply a client bound to one authenticated
/// session. A sandbox health response is not evidence of reservation support.
final class MotherReservation extends ChangeNotifier {
  MotherReservation(this._client, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final ApiClient _client;
  final DateTime Function() _now;
  static const heartbeat = Duration(seconds: 10);
  static const lifetime = Duration(seconds: 30);
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );
  Timer? _heartbeat;
  Timer? _expiry;
  final _clock = Stopwatch()..start();
  Duration? _deadline;
  DateTime? _serverExpiry;
  int _generation = 0;
  String? _path;
  String? _id;
  MotherReservationStatus _status = MotherReservationStatus.idle;
  MotherReservationStatus get status =>
      _status == MotherReservationStatus.held && !_leaseCurrent
      ? MotherReservationStatus.expired
      : _status;

  bool get _leaseCurrent =>
      _deadline != null &&
      _clock.elapsed < _deadline! &&
      _serverExpiry!.isAfter(_now().toUtc());

  void _update(MotherReservationStatus status) {
    _status = status;
    notifyListeners();
  }

  Future<void> acquire(String ranchId, String motherId) async {
    if (!_uuid.hasMatch(ranchId) || !_uuid.hasMatch(motherId)) {
      unawaited(stop(release: true));
      _update(MotherReservationStatus.unavailable);
      return;
    }
    final path = 'ranches/$ranchId/animals/$motherId/birth-reservations/';
    // A retry for the same mother must not race a DELETE of the same lease.
    final release = stop(release: _path != path);
    final generation = _generation;
    _update(MotherReservationStatus.checking);
    await release;
    if (_generation != generation) return;
    await _request(path, generation);
  }

  Future<void> _request(String path, int generation, {String? id}) async {
    final elapsed = Stopwatch()..start();
    final result = await _client.post(
      id == null ? path : '$path$id/heartbeat/',
      body: const {},
    );
    if (_generation != generation) return;
    if (id != null && !_leaseCurrent) {
      _fail(MotherReservationStatus.expired);
      return;
    }
    final data = result is ApiSuccess ? result.data : null;
    if (result is ApiSuccess &&
        result.statusCode == (id == null ? 201 : 200) &&
        data is Map &&
        data['id'] is String &&
        _uuid.hasMatch(data['id'] as String) &&
        (id == null || data['id'] == id) &&
        data['heartbeat_seconds'] == 10 &&
        data['expires_at'] is String) {
      final end = DateTime.tryParse(data['expires_at'] as String);
      if (end != null && end.isUtc) {
        final serverRemaining = end.difference(_now().toUtc());
        final localRemaining = lifetime - elapsed.elapsed;
        final remaining = serverRemaining < localRemaining
            ? serverRemaining
            : localRemaining;
        if (remaining > Duration.zero) {
          _path = path;
          _id = data['id'] as String;
          _deadline = _clock.elapsed + remaining;
          _serverExpiry = end;
          _expiry?.cancel();
          _expiry = Timer(
            remaining,
            () => _fail(MotherReservationStatus.expired),
          );
          _heartbeat = Timer(heartbeat, () {
            if (_generation == generation) {
              if (_leaseCurrent) {
                unawaited(_request(path, generation, id: _id));
              } else {
                _fail(MotherReservationStatus.expired);
              }
            }
          });
          _update(MotherReservationStatus.held);
          return;
        }
        _fail(MotherReservationStatus.expired);
        return;
      }
    }
    _fail(switch (result) {
      ApiNormalizedError(statusCode: 409, code: 'STATE_CONFLICT') =>
        id == null
            ? MotherReservationStatus.conflict
            : MotherReservationStatus.expired,
      ApiTransportError() => MotherReservationStatus.offline,
      _ => MotherReservationStatus.unavailable,
    });
  }

  void _fail(MotherReservationStatus status) {
    _generation++;
    _heartbeat?.cancel();
    if (status != MotherReservationStatus.offline) _expiry?.cancel();
    _update(status);
  }

  /// Do not reuse credentials after a scope change. The server lease then
  /// expires without further heartbeats.
  Future<void> stop({required bool release}) async {
    _generation++;
    _heartbeat?.cancel();
    _expiry?.cancel();
    final path = _path;
    final id = _id;
    _path = null;
    _id = null;
    _deadline = null;
    _serverExpiry = null;
    _status = MotherReservationStatus.idle;
    if (release && path != null && id != null) {
      await _client.delete('$path$id/');
    }
  }

  @override
  void dispose() {
    unawaited(stop(release: false));
    super.dispose();
  }
}
