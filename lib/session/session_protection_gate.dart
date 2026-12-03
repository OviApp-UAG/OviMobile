import 'dart:async';

import 'package:flutter/services.dart' show KeyDownEvent;
import 'package:material_ui/material_ui.dart';

import '../pages/session_locked_page.dart';
import '../ui/status_views.dart';
import 'offline_access_policy.dart';
import 'session_protection_controller.dart';
import 'session_protection_ports.dart';

/// Guards platform back on every modal route, including dialogs, without
/// pushing a route that would change the protected navigation history.
class ProtectedBackGuard extends NavigatorObserver {
  final _entry = _ProtectedPopEntry();
  final _routes = <ModalRoute<dynamic>>{};

  void setBlocked(bool blocked) => _entry.canPopNotifier.value = !blocked;

  void _register(Route<dynamic>? route) {
    if (route is ModalRoute<dynamic> && _routes.add(route)) {
      route.registerPopEntry(_entry);
      unawaited(route.completed.then((_) => _unregister(route)));
    }
  }

  void _unregister(Route<dynamic>? route) {
    if (route is ModalRoute<dynamic> && _routes.remove(route)) {
      route.unregisterPopEntry(_entry);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _register(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _unregister(oldRoute);
    _register(newRoute);
  }
}

class _ProtectedPopEntry extends PopEntry<Object?> {
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier<bool>(true);
}

/// Mounts business content only after admission. A local lock retains it
/// offstage. Loss of offline authorization discards it.
class SessionProtectionGate extends StatefulWidget {
  const SessionProtectionGate({
    super.key,
    required this.controller,
    required this.policy,
    required this.identity,
    required OfflinePermission this.permission,
    required this.metadata,
    required this.contentBuilder,
    this.backGuard,
    this.onReconnect,
    this.onRecoverAccount,
    this.onSupport,
  }) : verifyOnline = null,
       serverUnavailable = false;

  const SessionProtectionGate.online({
    super.key,
    required this.controller,
    required this.policy,
    required this.identity,
    required Future<bool> Function() this.verifyOnline,
    required this.serverUnavailable,
    required this.contentBuilder,
    this.backGuard,
    this.onReconnect,
  }) : permission = null,
       metadata = null,
       onRecoverAccount = null,
       onSupport = null;

  final SessionProtectionController controller;
  final OfflineAccessPolicy policy;
  final OfflineIdentity identity;
  final OfflinePermission? permission;
  final Future<bool> Function()? verifyOnline;
  final bool serverUnavailable;
  final OfflineAuthorizationMetadata? metadata;
  final WidgetBuilder contentBuilder;
  final ProtectedBackGuard? backGuard;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;

  @override
  State<SessionProtectionGate> createState() => _SessionProtectionGateState();
}

class _SessionProtectionGateState extends State<SessionProtectionGate>
    with WidgetsBindingObserver {
  Timer? _expiry;
  Timer? _renewOnline;
  MonotonicReading? _onlineVerifiedAt;
  int _onlineRequest = 0;
  bool _checkingOnline = false;
  bool _retainingUntilRecheck = false;
  bool _obscured = false;
  Widget? _admittedContent;
  final _activePointers = <int>{};
  int _accessGeneration = 0;
  OfflineAccessStatus? _previousOfflineStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A newly mounted gate cannot inherit a previous gate's local unlock.
    if (!widget.controller.isLocked || widget.controller.isUnlocking) {
      widget.controller.lock();
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _obscured = lifecycle != null && lifecycle != AppLifecycleState.resumed;
    widget.controller.addListener(_updateProtection);
    _updateProtection();
    if (lifecycle != null && _isBackground(lifecycle)) {
      widget.controller.suspend();
    } else {
      _scheduleExpiry();
      if (widget.verifyOnline != null) unawaited(_verifyOnline());
    }
  }

  @override
  void didUpdateWidget(SessionProtectionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = widget.controller != oldWidget.controller;
    final identityChanged = widget.identity != oldWidget.identity;
    if (widget.verifyOnline != null &&
        (identityChanged ||
            widget.serverUnavailable != oldWidget.serverUnavailable)) {
      _clearOnline();
      if (!widget.serverUnavailable) unawaited(_verifyOnline());
    }
    if (controllerChanged) {
      oldWidget.controller.removeListener(_updateProtection);
      widget.controller.addListener(_updateProtection);
    }
    if (identityChanged ||
        controllerChanged ||
        widget.permission != oldWidget.permission) {
      _admittedContent = null;
      widget.controller.lock();
    }
    if (identityChanged ||
        controllerChanged ||
        widget.permission != oldWidget.permission ||
        widget.metadata != oldWidget.metadata ||
        widget.policy.clock != oldWidget.policy.clock) {
      _accessGeneration++;
    }
    if (controllerChanged) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && _isBackground(lifecycle)) {
        widget.controller.suspend();
      }
    }
    _scheduleExpiry();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _obscured = state != AppLifecycleState.resumed);
    _updateProtection();
    if (_isBackground(state)) {
      _expiry?.cancel();
      // The native screen credential dialog temporarily covers Flutter.
      // Its pending unlock still checks the same session and proof deadline.
      if (widget.verifyOnline != null && !widget.controller.isUnlocking) {
        _clearOnline(keepHiddenContent: true);
        widget.controller.lock();
      }
      widget.controller.suspend();
    } else if (state == AppLifecycleState.resumed) {
      widget.controller.resume();
      _refresh();
      if (widget.verifyOnline != null) unawaited(_verifyOnline());
    }
  }

  bool _isBackground(AppLifecycleState state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  ({OfflineAccessStatus status, Duration? remaining}) _evaluate() {
    final permission = widget.permission;
    if (permission != null) {
      final decision = widget.policy.evaluate(
        metadata: widget.metadata,
        identity: widget.identity,
        permission: permission,
      );
      return (status: decision.status, remaining: decision.remaining);
    }
    final checked = _onlineVerifiedAt;
    final elapsed = checked == null
        ? null
        : widget.policy.clock.read()?.since(checked);
    const lifetime = Duration(minutes: 2);
    if (widget.serverUnavailable || elapsed == null || elapsed >= lifetime) {
      return (status: OfflineAccessStatus.unverifiable, remaining: null);
    }
    return (status: OfflineAccessStatus.valid, remaining: lifetime - elapsed);
  }

  void _clearOnline({bool keepHiddenContent = false}) {
    _onlineRequest++;
    _renewOnline?.cancel();
    _onlineVerifiedAt = null;
    _checkingOnline = false;
    _retainingUntilRecheck = keepHiddenContent && _admittedContent != null;
    if (!_retainingUntilRecheck) _admittedContent = null;
  }

  Future<void> _verifyOnline() async {
    final verify = widget.verifyOnline;
    if (verify == null ||
        widget.serverUnavailable ||
        _obscured ||
        _checkingOnline) {
      return;
    }
    final sequence = ++_onlineRequest;
    final started = widget.policy.clock.read();
    _checkingOnline = true;
    var verified = false;
    try {
      verified = started != null && await verify();
    } on Exception {
      verified = false;
    }
    if (!mounted || sequence != _onlineRequest) return;
    _checkingOnline = false;
    _retainingUntilRecheck = false;
    _onlineVerifiedAt = verified ? started : null;
    _renewOnline?.cancel();
    if (_evaluate().status == OfflineAccessStatus.valid) {
      _renewOnline = Timer(const Duration(minutes: 1), _verifyOnline);
    }
    _refresh();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final decision = _evaluate();
    final previous = _previousOfflineStatus;
    _previousOfflineStatus = decision.status;
    final controller = widget.controller;
    if ((previous != null && previous != decision.status) ||
        (decision.status != OfflineAccessStatus.valid &&
            !controller.isLocked)) {
      controller.lock();
    }
    final remaining = decision.remaining;
    _updateProtection();
    if (remaining != null) _expiry = Timer(remaining, _refresh);
  }

  void _updateProtection() {
    final blocked =
        _obscured ||
        widget.controller.isLocked ||
        _evaluate().status != OfflineAccessStatus.valid;
    widget.backGuard?.setBlocked(blocked);
    if (blocked) _cancelProtectedPointers();
  }

  void _cancelProtectedPointers() {
    for (final pointer in _activePointers) {
      WidgetsBinding.instance.cancelPointer(pointer);
    }
    _activePointers.clear();
  }

  void _refresh() {
    if (!mounted) return;
    _scheduleExpiry();
    setState(() {});
  }

  void _recordInteraction() {
    if (_evaluate().status == OfflineAccessStatus.valid) {
      widget.controller.recordUserInteraction();
    } else {
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_updateProtection);
    _expiry?.cancel();
    _renewOnline?.cancel();
    _cancelProtectedPointers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final status = _evaluate().status;
      final lacksProof = status != OfflineAccessStatus.valid;
      if (lacksProof && !_retainingUntilRecheck) _admittedContent = null;
      if (lacksProof && widget.verifyOnline == null) {
        return OfflineAccessBlockedPage(
          status: status,
          onReconnect: widget.onReconnect,
          onRecoverAccount: widget.onRecoverAccount,
          onSupport: widget.onSupport,
        );
      }
      final controller = widget.controller;
      final lockGeneration = controller.lockGeneration;
      final accessGeneration = _accessGeneration;
      bool isCurrent() =>
          mounted &&
          lockGeneration == controller.lockGeneration &&
          accessGeneration == _accessGeneration &&
          _evaluate().status == OfflineAccessStatus.valid;
      void recordCurrentInteraction() {
        if (mounted &&
            !_obscured &&
            lockGeneration == controller.lockGeneration &&
            accessGeneration == _accessGeneration) {
          _recordInteraction();
        }
      }

      final blocked = lacksProof || _obscured || controller.isLocked;
      if (!blocked) _admittedContent = widget.contentBuilder(context);
      return Stack(
        fit: StackFit.expand,
        children: [
          if (_admittedContent case final content?)
            Offstage(
              offstage: blocked,
              child: ExcludeFocus(
                excluding: blocked,
                child: ExcludeSemantics(
                  excluding: blocked,
                  child: AbsorbPointer(
                    absorbing: blocked,
                    child: TickerMode(
                      enabled: !blocked,
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (event) {
                          _activePointers.add(event.pointer);
                          recordCurrentInteraction();
                        },
                        onPointerUp: (event) =>
                            _activePointers.remove(event.pointer),
                        onPointerCancel: (event) =>
                            _activePointers.remove(event.pointer),
                        onPointerSignal: (_) => recordCurrentInteraction(),
                        child: Focus(
                          canRequestFocus: false,
                          onKeyEvent: (_, event) {
                            if (event is KeyDownEvent && !event.synthesized) {
                              recordCurrentInteraction();
                            }
                            return KeyEventResult.ignored;
                          },
                          child: content,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (lacksProof)
            Scaffold(
              appBar: AppBar(
                title: const Text('OviApp'),
                automaticallyImplyLeading: false,
              ),
              body: SafeArea(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
                      children: [
                        const SectionHeading('Conéctate para continuar', large: true),
                        const SizedBox(height: 16),
                        if (_checkingOnline)
                          const LoadingView(label: 'Comprobando tu acceso al rancho…')
                        else ...[
                          const Text('Este perfil necesita conexión para abrir el rancho.'),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () {
                              widget.onReconnect?.call();
                              unawaited(_verifyOnline());
                              setState(() {});
                            },
                            icon: const Icon(Icons.wifi),
                            label: const Text('Reconectar'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            )
          else if (blocked)
            SessionLockedPage(
              unlocking: controller.isUnlocking,
              unlockResult: controller.lastUnlockResult,
              onUnlock: !_obscured && controller.canUnlock
                  ? () {
                      if (!_obscured && isCurrent()) {
                        controller.unlock(isCurrent: isCurrent);
                      }
                    }
                  : null,
              onReconnect: widget.onReconnect,
              onRecoverAccount: widget.onRecoverAccount,
              onSupport: widget.onSupport,
            ),
        ],
      );
    },
  );
}
