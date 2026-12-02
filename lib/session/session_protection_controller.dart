import 'dart:async';

import 'package:flutter/foundation.dart';

import 'session_protection_ports.dart';

/// Controls local visibility only. Offline permissions and server
/// reauthentication are evaluated independently.
final class SessionProtectionController extends ChangeNotifier {
  SessionProtectionController({required this._clock, this._unlockProvider});

  static const inactivityLimit = Duration(minutes: 5);

  final MonotonicClock _clock;
  final LocalUnlockProvider? _unlockProvider;
  MonotonicReading? _lastInteraction;
  Timer? _timer;
  bool _background = false;
  bool _unlocking = false;
  bool _disposed = false;
  int _generation = 0;
  LocalUnlockResult? _lastUnlockResult;

  bool get isLocked => _disposed || _background || _lastInteraction == null;
  bool get isUnlocking => _unlocking;
  int get lockGeneration => _generation;
  bool get canUnlock {
    if (_disposed || _background) return false;
    try {
      return _unlockProvider?.isAvailable ?? false;
    } on Exception {
      return false;
    }
  }

  LocalUnlockResult? get lastUnlockResult => _lastUnlockResult;

  /// Call from user input, never from network or synchronization callbacks.
  void recordUserInteraction() {
    final last = _lastInteraction;
    if (_disposed || _background || last == null) return;
    final now = _clock.read();
    if (_elapsedBeforeLock(now, last) != null) {
      _lastInteraction = now;
      _schedule(inactivityLimit);
    }
  }

  void suspend() {
    if (_disposed || _background) return;
    _background = true;
    // Keep this attempt bound to the same lock while Android's own credential
    // activity covers Flutter. Other providers and account changes invalidate it.
    if (!_unlocking || _unlockProvider is! SystemActivityUnlockProvider) {
      _generation++;
    }
    _timer?.cancel();
    notifyListeners();
  }

  void resume() {
    if (_disposed) return;
    final wasBackground = _background;
    _background = false;
    _checkInactivity();
    if (wasBackground) notifyListeners();
  }

  /// Also invalidates an unlock attempt when the active account changes.
  void lock() {
    if (_disposed) return;
    _generation++;
    _timer?.cancel();
    _lastInteraction = null;
    _lastUnlockResult = null;
    notifyListeners();
  }

  /// The UI can additionally bind the request to its current access context.
  Future<void> unlock({bool Function()? isCurrent}) async {
    bool contextIsCurrent() {
      try {
        return isCurrent?.call() ?? true;
      } on Exception {
        return false;
      }
    }

    final provider = _unlockProvider;
    if (_disposed ||
        !isLocked ||
        _unlocking ||
        !canUnlock ||
        provider == null ||
        !contextIsCurrent()) {
      return;
    }
    final generation = _generation;
    _unlocking = true;
    _lastUnlockResult = null;
    notifyListeners();
    try {
      if (_disposed || generation != _generation || !contextIsCurrent()) {
        return;
      }
      final result = await provider.unlock();
      if (_disposed || generation != _generation || !contextIsCurrent()) {
        return;
      }
      _lastUnlockResult = result;
      if (result == LocalUnlockResult.unlocked) {
        final now = _clock.read();
        if (now == null || now.since(now) == null) {
          _lastUnlockResult = LocalUnlockResult.unavailable;
          return;
        }
        _lastInteraction = now;
        _schedule(inactivityLimit);
      }
    } on Exception {
      if (!_disposed && generation == _generation && contextIsCurrent()) {
        _lastUnlockResult = LocalUnlockResult.unavailable;
      }
    } finally {
      if (!_disposed) {
        _unlocking = false;
        notifyListeners();
      }
    }
  }

  Duration? _elapsedBeforeLock(MonotonicReading? now, MonotonicReading last) {
    final elapsed = now?.since(last);
    if (elapsed == null || elapsed >= inactivityLimit) {
      lock();
      return null;
    }
    return elapsed;
  }

  void _checkInactivity() {
    final last = _lastInteraction;
    if (_disposed || _background || last == null) return;
    final elapsed = _elapsedBeforeLock(_clock.read(), last);
    if (elapsed != null) _schedule(inactivityLimit - elapsed);
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, _checkInactivity);
  }

  @override
  void dispose() {
    _disposed = true;
    _unlocking = false;
    _timer?.cancel();
    super.dispose();
  }
}
