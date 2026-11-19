import 'dart:async';

import 'package:flutter/services.dart' show KeyDownEvent;
import 'package:material_ui/material_ui.dart';

import '../pages/session_locked_page.dart';
import 'offline_access_policy.dart';
import 'session_protection_controller.dart';
import 'session_protection_ports.dart';

/// Mounts offline business content only when both local checks allow it.
/// The integration will need to enforce the same checks on data operations.
class SessionProtectionGate extends StatefulWidget {
  const SessionProtectionGate({
    super.key,
    required this.controller,
    required this.policy,
    required this.identity,
    required this.permission,
    required this.metadata,
    required this.contentBuilder,
    this.onReconnect,
    this.onRecoverAccount,
    this.onSupport,
  });

  final SessionProtectionController controller;
  final OfflineAccessPolicy policy;
  final OfflineIdentity identity;
  final OfflinePermission permission;
  final OfflineAuthorizationMetadata? metadata;
  final WidgetBuilder contentBuilder;
  final VoidCallback? onReconnect;
  final VoidCallback? onRecoverAccount;
  final VoidCallback? onSupport;

  @override
  State<SessionProtectionGate> createState() => _SessionProtectionGateState();
}

class _SessionProtectionGateState extends State<SessionProtectionGate>
    with WidgetsBindingObserver {
  Timer? _expiry;
  bool _obscured = false;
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
    if (lifecycle != null && _isBackground(lifecycle)) {
      widget.controller.suspend();
    } else {
      _scheduleExpiry();
    }
  }

  @override
  void didUpdateWidget(SessionProtectionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = widget.controller != oldWidget.controller;
    final identityChanged = widget.identity != oldWidget.identity;
    if (identityChanged || controllerChanged) {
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
    if (_isBackground(state)) {
      _expiry?.cancel();
      widget.controller.suspend();
    } else if (state == AppLifecycleState.resumed) {
      widget.controller.resume();
      _refresh();
    }
  }

  bool _isBackground(AppLifecycleState state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  OfflineAccessDecision _evaluate() => widget.policy.evaluate(
    metadata: widget.metadata,
    identity: widget.identity,
    permission: widget.permission,
  );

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
    if (remaining != null) _expiry = Timer(remaining, _refresh);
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
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final status = _evaluate().status;
      if (status != OfflineAccessStatus.valid) {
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

      if (_obscured || controller.isLocked) {
        return SessionLockedPage(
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
        );
      }
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => recordCurrentInteraction(),
        onPointerSignal: (_) => recordCurrentInteraction(),
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && !event.synthesized) {
              recordCurrentInteraction();
            }
            return KeyEventResult.ignored;
          },
          child: Builder(
            key: ValueKey((widget.identity, widget.permission)),
            builder: widget.contentBuilder,
          ),
        ),
      );
    },
  );
}
