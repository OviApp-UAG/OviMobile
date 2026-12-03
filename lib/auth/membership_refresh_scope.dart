import 'package:flutter/widgets.dart';

import '../session/session_controller.dart';
import 'auth_services.dart';

/// Revalida en OviAPI el contexto de la cuenta después de cambiar un vínculo.
typedef MembershipRefresh = Future<bool> Function(
  String accountId,
  String ranchId,
);

class MembershipRefreshScope extends InheritedWidget {
  const MembershipRefreshScope({
    super.key,
    required this.refresh,
    this.pending,
    this.remember,
    this.selectRanch,
    this.loadContacts,
    this.refreshContacts,
    this.reauthenticate,
    required super.child,
  });

  final MembershipRefresh refresh;
  final Future<String?> Function(String accountId)? pending;
  final Future<void> Function(String accountId, String ranchId)? remember;
  final Future<bool> Function(ActiveSession session, String ranchId)?
  selectRanch;
  final Future<PendingContacts?> Function(ActiveSession session)? loadContacts;
  final Future<bool> Function(ActiveSession session)? refreshContacts;
  final Future<bool> Function(ActiveSession session, String password)?
  reauthenticate;

  static MembershipRefreshScope? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MembershipRefreshScope>();

  static MembershipRefresh? read(BuildContext context) =>
      maybeRead(context)?.refresh;

  @override
  bool updateShouldNotify(MembershipRefreshScope oldWidget) =>
      reauthenticate != oldWidget.reauthenticate ||
      loadContacts != oldWidget.loadContacts ||
      refreshContacts != oldWidget.refreshContacts ||
      refresh != oldWidget.refresh ||
      pending != oldWidget.pending ||
      remember != oldWidget.remember ||
      selectRanch != oldWidget.selectRanch;
}
