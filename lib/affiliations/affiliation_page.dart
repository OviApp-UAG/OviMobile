/// Afiliación del rancho activo: estado, fechas, datos compartidos e
/// historial, con las acciones de solicitar la afiliación y la baja (RF-02,
/// RF-03 y RF-07; REGLAS_DE_NEGOCIO 2.4 y 7.1; A-02 y A-15).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/user_messages.dart';
import '../navigation/context_bar.dart';
import '../session/session_controller.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'affiliation_models.dart';
import 'affiliation_scope.dart';
import 'affiliation_service.dart';
import 'affiliation_texts.dart';
import 'pending_affiliation_writes.dart';
import 'request_affiliation_page.dart';
import 'withdraw_affiliation_page.dart';

/// Tamaño de página y tope de páginas al leer el historial completo.
const int affiliationHistoryPageSize = 50;
const int affiliationHistoryMaxPages = 5;

/// Pantalla de afiliación del rancho [ranch] para la cuenta [accountId].
///
/// Vive dentro del área operativa (tras la puerta de protección de sesión).
/// Solo se abre para el rancho activo: las acciones se habilitan con las
/// concesiones del vínculo activo, nunca con el perfil.
class AffiliationPage extends StatefulWidget {
  const AffiliationPage({
    super.key,
    required this.service,
    required this.writes,
    required this.termsVersion,
    required this.accountId,
    required this.ranch,
  });

  final AffiliationService service;
  final PendingAffiliationWrites writes;

  /// Versión vigente de las condiciones de afiliación, o `null`.
  final String? termsVersion;

  final String accountId;
  final Ranch ranch;

  @override
  State<AffiliationPage> createState() => _AffiliationPageState();
}

sealed class _View {
  const _View();
}

final class _Loading extends _View {
  const _Loading();
}

final class _Loaded extends _View {
  const _Loaded({required this.affiliations, required this.truncated});

  final List<AffiliationRecord> affiliations;

  /// Hay más afiliaciones de las que se leyeron.
  final bool truncated;
}

final class _Failed extends _View {
  const _Failed(this.failure);

  final AffiliationListFailed failure;
}

final class _Notice {
  const _Notice({
    required this.kind,
    required this.title,
    required this.message,
    this.supportReference,
  });

  final StatusKind kind;
  final String title;
  final String message;
  final String? supportReference;
}

class _AffiliationPageState extends State<AffiliationPage> {
  _View _view = const _Loading();
  _Notice? _notice;

  /// Nombres del directorio institucional, por identificador de asociación.
  Map<String, String> _associationNames = const {};

  int _loadToken = 0;

  /// Acciones de esta pantalla que esperan el resultado de una escritura
  /// (un formulario abierto, «Consultar resultado» o la consulta al volver)
  /// y lo mostrarán ellas mismas.
  int _awaitingResults = 0;

  /// Había una escritura sin resultado o un envío en curso la última vez
  /// que cambió el registro.
  bool _hadWork = false;
  final ScrollController _scroll = ScrollController();
  SessionController? _session;
  bool _closing = false;

  String get _accountId => widget.accountId;
  String get _ranchId => widget.ranch.id;

  @override
  void initState() {
    super.initState();
    widget.writes.addListener(_writesChanged);
    _hadWork = _hasWork;
    if (widget.writes.restoreStateFor(_accountId, _ranchId) !=
        AffiliationRestoreState.ready) {
      // Fuera de la construcción: la lectura notifica.
      Future<void>.microtask(() => widget.writes.restore(_accountId, _ranchId));
    }
    _scheduleReturnCheck();
    unawaited(_reload());
    unawaited(_loadAssociationNames());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _session = SessionScope.of(context);
    if (!_sessionMatches && !_closing) {
      // La pantalla es del rancho activo de una cuenta: si eso cambia, se
      // cierra sin enviar nada.
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context).maybePop();
        }
      });
    }
  }

  @override
  void dispose() {
    widget.writes.removeListener(_writesChanged);
    _scroll.dispose();
    super.dispose();
  }

  /// La sesión sigue siendo de la misma cuenta y con este rancho activo.
  bool get _sessionMatches {
    final state = _session?.state;
    return state is ActiveSession &&
        state.account.id == _accountId &&
        state.activeRanch?.id == _ranchId;
  }

  /// Concesiones del vínculo activo. Vacío si la sesión ya no corresponde.
  Set<String> get _grants {
    final state = _session?.state;
    return state is ActiveSession && _sessionMatches
        ? state.effectivePermissions
        : const <String>{};
  }

  /// Hay una escritura sin resultado o un envío en curso en este rancho.
  bool get _hasWork =>
      widget.writes.pendingFor(_accountId, _ranchId) != null ||
      widget.writes.inFlightFor(_accountId, _ranchId) != null;

  void _writesChanged() {
    if (!mounted) {
      return;
    }
    final hadWork = _hadWork;
    _hadWork = _hasWork;
    setState(() {});
    if (hadWork && !_hadWork && _awaitingResults == 0) {
      // Una escritura terminó sin que esta pantalla esperara su resultado
      // (la inició otra instancia, de la que la persona ya salió): lo que se
      // muestra pudo quedar viejo, así que se vuelve a leer del servidor.
      setState(
        () => _notice = const _Notice(
          kind: StatusKind.info,
          title: pendingSettledElsewhereTitle,
          message: pendingSettledElsewhereMessage,
        ),
      );
      unawaited(_reload());
    }
    _scheduleReturnCheck();
  }

  /// Al volver con una escritura en duda guardada en el teléfono, consulta
  /// su acuse una vez sin que la persona lo pida (ADR-005). No envía nada.
  void _scheduleReturnCheck() {
    if (!widget.writes.awaitsReturnCheck(_accountId, _ranchId)) {
      return;
    }
    Future<void>.microtask(() async {
      final done = await _awaiting(
        () => widget.writes.checkOnReturn(
          widget.service,
          accountId: _accountId,
          ranchId: _ranchId,
        ),
      );
      if (done != null && mounted) {
        _showResult(done);
      }
    });
  }

  /// Lee el historial completo, página por página, hasta el tope.
  Future<void> _reload() async {
    final token = ++_loadToken;
    setState(() => _view = const _Loading());
    final all = <AffiliationRecord>[];
    var truncated = false;
    for (var page = 1; ; page++) {
      final AffiliationListResult result;
      try {
        result = await widget.service.listAffiliations(
          _ranchId,
          page: page,
          pageSize: affiliationHistoryPageSize,
        );
      } on Exception {
        if (!mounted || token != _loadToken) return;
        setState(
          () => _view = const _Failed(
            AffiliationListFailed(
              message: UserMessage(
                title: 'Ocurrió un problema al consultar la afiliación.',
                action: 'Intenta de nuevo.',
              ),
            ),
          ),
        );
        return;
      }
      if (!mounted || token != _loadToken) {
        return;
      }
      switch (result) {
        case final AffiliationListFailed failure:
          setState(() => _view = _Failed(failure));
          return;
        case AffiliationListLoaded(:final affiliations, :final hasNext):
          all.addAll(affiliations);
          if (!hasNext) {
            break;
          }
          if (page >= affiliationHistoryMaxPages) {
            truncated = true;
            break;
          }
          continue;
      }
      break;
    }
    setState(
      () => _view = _Loaded(
        affiliations: List.unmodifiable(all),
        truncated: truncated,
      ),
    );
  }

  /// Busca los nombres de las asociaciones en el directorio. Es un apoyo:
  /// si falla, la afiliación se muestra igual, sin el nombre.
  Future<void> _loadAssociationNames() async {
    final names = <String, String>{};
    try {
      for (var page = 1; page <= 3; page++) {
        final result = await widget.service.listAssociations(
          page: page,
          pageSize: 100,
        );
        if (result is! AssociationListLoaded) {
          break;
        }
        for (final association in result.associations) {
          names[association.id] = association.name;
        }
        if (!result.hasNext) {
          break;
        }
      }
    } on Exception {
      // Sin nombres.
    }
    if (mounted && names.isNotEmpty) {
      setState(() => _associationNames = Map.unmodifiable(names));
    }
  }

  String _associationName(String associationId) =>
      _associationNames[associationId] ?? unknownAssociationName;

  /// Corre [action], que mostrará por sí misma el resultado de la escritura
  /// que inicie (ver [_awaitingResults]).
  Future<T> _awaiting<T>(Future<T> Function() action) async {
    _awaitingResults++;
    try {
      return await action();
    } finally {
      _awaitingResults--;
    }
  }

  Future<void> _openRequest(List<AffiliationRecord> affiliations) async {
    final result = await _awaiting(
      () => Navigator.of(context).push<AffiliationWriteResult>(
        MaterialPageRoute<AffiliationWriteResult>(
          builder: (_) => RequestAffiliationPage(
            service: widget.service,
            writes: widget.writes,
            termsVersion: widget.termsVersion,
            accountId: _accountId,
            ranch: widget.ranch,
            pendingAssociationIds: {
              for (final affiliation in affiliations)
                if (affiliation.status == AffiliationStatus.pending)
                  affiliation.associationId,
            },
          ),
        ),
      ),
    );
    if (result != null && mounted) {
      _showResult(result);
    }
  }

  Future<void> _openWithdrawal(AffiliationRecord affiliation) async {
    final result = await _awaiting(
      () => Navigator.of(context).push<AffiliationWriteResult>(
        MaterialPageRoute<AffiliationWriteResult>(
          builder: (_) => WithdrawAffiliationPage(
            service: widget.service,
            writes: widget.writes,
            accountId: _accountId,
            ranch: widget.ranch,
            affiliation: affiliation,
            associationName: _associationName(affiliation.associationId),
          ),
        ),
      ),
    );
    if (result != null && mounted) {
      _showResult(result);
    }
  }

  /// Retoma la escritura sin resultado: consulta su acuse y solo reenvía si
  /// el servidor confirma que no existe (lo decide
  /// [PendingAffiliationWrites.retry]).
  Future<void> _retry() async {
    if (!_sessionMatches ||
        widget.writes.pendingFor(_accountId, _ranchId) == null ||
        widget.writes.inFlightFor(_accountId, _ranchId) != null) {
      return;
    }
    setState(() => _notice = null);
    final result = await _awaiting(
      () => widget.writes.retry(
        widget.service,
        accountId: _accountId,
        ranchId: _ranchId,
      ),
    );
    if (mounted) {
      _showResult(result);
    }
  }

  /// Muestra el resultado de una escritura y, si pudo cambiar algo en el
  /// servidor o lo que la pantalla creía, vuelve a leer el historial.
  void _showResult(AffiliationWriteResult result) {
    final (_Notice notice, bool reload) = switch (result) {
      AffiliationWriteDone(:final outcome) => (
        switch (outcome) {
          AffiliationWriteOutcome.requestRegistered => const _Notice(
            kind: StatusKind.success,
            title: 'Solicitud de afiliación registrada.',
            message:
                'La asociación la revisará. Cuando responda, el estado '
                'cambiará aquí. $affiliationDoesNotBlockText',
          ),
          AffiliationWriteOutcome.withdrawalRegistered => const _Notice(
            kind: StatusKind.success,
            title: 'Solicitud de baja registrada.',
            message:
                'La afiliación sigue vigente hasta que la salida surta '
                'efecto: cuando la asociación la confirme o, a más tardar, '
                'en la fecha límite que aparece abajo.',
          ),
          AffiliationWriteOutcome.withdrawalEffective => const _Notice(
            kind: StatusKind.success,
            title: 'La baja ya surtió efecto.',
            message: 'La afiliación terminó. $archiveAfterLeavingText',
          ),
        },
        true,
      ),
      AffiliationWriteRejected() => (
        _Notice(
          kind: StatusKind.error,
          title: 'El servidor rechazó la solicitud.',
          message: '${result.summary} No se registró nada.',
        ),
        true,
      ),
      AffiliationWriteConflict(:final message, :final supportReference) => (
        _Notice(
          kind: StatusKind.warning,
          title: message.title,
          message: message.action,
          supportReference: supportReference,
        ),
        true,
      ),
      AffiliationWriteFailed(
        :final message,
        :final kind,
        :final supportReference,
      ) =>
        (
          _Notice(
            kind: kind == AffiliationFailureKind.knownRejection
                ? StatusKind.error
                : StatusKind.warning,
            title: message.title,
            message: message.action,
            supportReference: supportReference,
          ),
          kind == AffiliationFailureKind.knownRejection,
        ),
    };
    setState(() => _notice = notice);
    // El resultado se muestra arriba: la vista vuelve ahí para que no pase
    // inadvertido si la persona había bajado hasta el botón.
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    if (reload) {
      unawaited(_reload());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final writes = widget.writes;
    final pending = writes.pendingFor(_accountId, _ranchId);
    final busy = writes.inFlightFor(_accountId, _ranchId) != null;
    final restore = writes.restoreStateFor(_accountId, _ranchId);
    final notice = _notice;
    final view = _view;
    // Sin saber si hay una escritura guardada, o con una sin resultado, no
    // se ofrece empezar otra.
    final canStart =
        restore == AffiliationRestoreState.ready &&
        pending == null &&
        !busy &&
        _sessionMatches;

    return Scaffold(
      appBar: AppBar(title: const Text(affiliationPageTitle)),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ContextBar(),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    children: [
                      const SectionHeading('Tu asociación', large: true),
                      const SizedBox(height: 12),
                      if (restore == AffiliationRestoreState.failed) ...[
                        StatusPanel(
                          kind: StatusKind.warning,
                          title:
                              'No se pudo revisar si hay una solicitud '
                              'pendiente en este teléfono',
                          message:
                              'Para no enviar dos veces la misma solicitud, '
                              'no se pueden iniciar otras hasta poder '
                              'revisarlo. Nada se borró.',
                          actionLabel: 'Revisar de nuevo',
                          actionIcon: Icons.refresh,
                          onAction: () => writes.restore(_accountId, _ranchId),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (pending != null) ...[
                        _PendingWritePanel(
                          pending: pending,
                          busy: busy,
                          onRetry: _sessionMatches ? _retry : null,
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (notice != null) ...[
                        StatusPanel(
                          kind: notice.kind,
                          title: notice.title,
                          message: notice.message,
                          supportReference: notice.supportReference,
                          liveRegion: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                      ...switch (view) {
                        _Loading() => const [
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: LoadingView(
                              label: 'Consultando la afiliación del rancho',
                            ),
                          ),
                        ],
                        _Failed(:final failure) => [
                          StatusPanel(
                            kind:
                                failure.problem ==
                                    AffiliationReadProblem.permissionDenied
                                ? StatusKind.info
                                : StatusKind.error,
                            title: failure.message.title,
                            message: failure.message.action,
                            supportReference: failure.supportReference,
                            actionLabel: 'Reintentar',
                            actionIcon: Icons.refresh,
                            onAction: _reload,
                            liveRegion: true,
                          ),
                        ],
                        _Loaded() => _loadedChildren(
                          theme,
                          view,
                          canStart: canStart,
                        ),
                      },
                      const SizedBox(height: 24),
                      const _AffiliationRules(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _loadedChildren(
    ThemeData theme,
    _Loaded view, {
    required bool canStart,
  }) {
    final affiliations = view.affiliations;
    final live = [
      for (final affiliation in affiliations)
        if (affiliation.status.isLive) affiliation,
    ];
    // Un estado que esta versión no reconoce no se trata como vigente, pero
    // tampoco se manda al historial: podría no ser cosa del pasado.
    final requests = [
      for (final affiliation in affiliations)
        if (affiliation.status == AffiliationStatus.pending ||
            affiliation.status == AffiliationStatus.unrecognized)
          affiliation,
    ];
    final history = [
      for (final affiliation in affiliations)
        if (affiliation.status == AffiliationStatus.rejected ||
            affiliation.status == AffiliationStatus.ended)
          affiliation,
    ];
    final grants = _grants;
    final mayRequest = grants.contains(affiliationRequestGrant);
    final mayWithdraw = grants.contains(affiliationWithdrawalGrant);

    Widget card(AffiliationRecord affiliation) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _AffiliationCard(
        affiliation: affiliation,
        associationName: _associationName(affiliation.associationId),
        footer: affiliation.status == AffiliationStatus.active
            ? (mayWithdraw
                  ? OutlinedButton.icon(
                      onPressed: canStart
                          ? () => _openWithdrawal(affiliation)
                          : null,
                      icon: const Icon(Icons.logout),
                      label: const Text(requestWithdrawalAction),
                    )
                  : Text(
                      missingWithdrawalGrantText,
                      style: theme.textTheme.bodyMedium,
                    ))
            : null,
      ),
    );

    return [
      if (live.isNotEmpty || requests.isNotEmpty) ...[
        const SectionHeading('Estado actual'),
        const SizedBox(height: 8),
      ],
      if (live.isEmpty && requests.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: StatusPanel(
            kind: StatusKind.empty,
            title: 'Este rancho no está afiliado a ninguna asociación.',
            message: affiliationDoesNotBlockText,
          ),
        ),
      for (final affiliation in live) card(affiliation),
      for (final affiliation in requests) card(affiliation),
      if (live.isNotEmpty)
        Text(singleAffiliationText, style: theme.textTheme.bodyMedium)
      else if (mayRequest)
        FilledButton.icon(
          onPressed: canStart ? () => _openRequest(affiliations) : null,
          icon: const Icon(Icons.handshake_outlined),
          label: const Text(requestAffiliationAction),
        )
      else
        Text(missingRequestGrantText, style: theme.textTheme.bodyMedium),
      if (history.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 12),
        const SectionHeading('Historial'),
        const SizedBox(height: 12),
        for (final affiliation in history) card(affiliation),
      ],
      if (view.truncated)
        Text(
          'Solo se muestran las afiliaciones más recientes de este rancho.',
          style: theme.textTheme.bodyMedium,
        ),
      const SizedBox(height: 8),
      Text(
        affiliationTimeZoneNote,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }
}

/// Aviso persistente de una escritura sin resultado conocido.
class _PendingWritePanel extends StatelessWidget {
  const _PendingWritePanel({
    required this.pending,
    required this.busy,
    required this.onRetry,
  });

  final PendingAffiliationWrite pending;
  final bool busy;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final draft = pending.draft;
    final what = switch (draft) {
      AffiliationRequestDraft() =>
        'la solicitud de afiliación a ${draft.associationName}',
      WithdrawalDraft() => 'la solicitud de baja de ${draft.associationName}',
    };
    if (busy) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: LoadingView(
          label: pending.inDoubt
              ? 'Consultando con el servidor el resultado de $what'
              : 'Enviando $what',
        ),
      );
    }
    return StatusPanel(
      kind: StatusKind.warning,
      title: pending.inDoubt
          ? pendingAffiliationInDoubtTitle
          : pendingAffiliationNotProcessedTitle,
      message: pending.inDoubt
          ? 'No sabemos si el servidor registró $what. Toca '
                '«$checkResultAction»: no tienes que capturarla otra vez y, '
                'si ya se había registrado, no se registrará otra.'
          : 'El servidor todavía no procesó $what. Reintenta el mismo envío '
                'cuando puedas: no tienes que capturarla otra vez.',
      actionLabel: onRetry == null
          ? null
          : (pending.inDoubt ? checkResultAction : resendAction),
      actionIcon: Icons.refresh,
      onAction: onRetry,
    );
  }
}

/// Título del aviso de una escritura de afiliación en duda.
const String pendingAffiliationInDoubtTitle =
    'Hay una solicitud sin resultado conocido';

/// Título del aviso de una escritura que el servidor no procesó (401 o 429).
const String pendingAffiliationNotProcessedTitle =
    'Hay una solicitud pendiente de reenviar';

/// Tarjeta con el estado, las fechas y los datos compartidos de una
/// afiliación. El estado se dice con texto e icono, nunca solo con color.
class _AffiliationCard extends StatelessWidget {
  const _AffiliationCard({
    required this.affiliation,
    required this.associationName,
    this.footer,
  });

  final AffiliationRecord affiliation;
  final String associationName;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = affiliation.status;
    final icon = switch (status) {
      AffiliationStatus.pending => Icons.hourglass_empty,
      AffiliationStatus.active => Icons.verified_outlined,
      AffiliationStatus.rejected => Icons.block,
      AffiliationStatus.withdrawalPending => Icons.logout,
      AffiliationStatus.ended => Icons.history,
      AffiliationStatus.unrecognized => Icons.help_outline,
    };
    final dueAt = affiliation.withdrawalDueAt;
    final activeFrom = affiliation.activeFrom;
    final endedAt = affiliation.endedAt;
    final explanation = switch (status) {
      AffiliationStatus.pending =>
        'La asociación todavía no responde. El expediente se comparte solo '
            'si la acepta. $affiliationDoesNotBlockText',
      AffiliationStatus.active =>
        '$sharedRecordText $birthsWhileAffiliatedText',
      AffiliationStatus.rejected =>
        'La asociación no aceptó esta solicitud o el sistema la canceló. No '
            'se compartió ningún dato. $affiliationDoesNotBlockText',
      AffiliationStatus.withdrawalPending =>
        'Ya se pidió la baja. La salida surte efecto cuando la asociación la '
            'confirme${dueAt == null ? '' : ' o, a más tardar, el '
                      '${formatAffiliationInstant(dueAt)}'}. Hasta entonces '
            'la afiliación sigue vigente: la asociación consulta el '
            'expediente institucional y los nacimientos registrados durante '
            'ella se corrigen con una solicitud. La compartición opcional '
            '(consulta clínica y finanzas) ya se detuvo.',
      AffiliationStatus.ended =>
        '$archiveAfterLeavingText $birthsAfterLeavingText',
      AffiliationStatus.unrecognized =>
        'Esta versión de la aplicación no reconoce el estado que informó el '
            'servidor, así que no lo trata como afiliación vigente. '
            'Actualiza la aplicación para verlo.',
    };
    final sectionsTitle = switch (status) {
      AffiliationStatus.pending =>
        'Datos que se compartirán si la asociación acepta',
      AffiliationStatus.rejected => 'Datos que se ofreció compartir',
      AffiliationStatus.ended => 'Datos que se compartieron',
      _ => 'Datos que se comparten',
    };

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  associationName,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      icon,
                      size: 20,
                      color: switch (status) {
                        AffiliationStatus.active => colors.primary,
                        AffiliationStatus.pending ||
                        AffiliationStatus.withdrawalPending => colors.tertiary,
                        AffiliationStatus.rejected => colors.error,
                        _ => colors.onSurfaceVariant,
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Estado: ${status.label}',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _dated(theme, 'Solicitada el', affiliation.requestedAt),
              if (activeFrom != null)
                _dated(theme, 'Activa desde el', activeFrom),
              if (affiliation.withdrawalRequestedAt case final requested?)
                _dated(theme, 'Baja solicitada el', requested),
              if (status == AffiliationStatus.withdrawalPending &&
                  dueAt != null)
                _dated(theme, 'La salida surte efecto a más tardar el', dueAt),
              if (endedAt != null) _dated(theme, 'Terminó el', endedAt),
              const SizedBox(height: 8),
              Text(explanation, style: theme.textTheme.bodyMedium),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(sectionsTitle),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (affiliation.sharedSections.isEmpty)
                    const Text('No se informaron datos compartidos.')
                  else
                    for (final code in affiliation.sharedSections)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text('• ${sharedSectionLabel(code)}'),
                      ),
                ],
              ),
              if (footer case final footer?) ...[
                const SizedBox(height: 16),
                footer,
              ],
            ],
          ),
        ),
      ),
    );
  }

  static Widget _dated(ThemeData theme, String label, DateTime instant) =>
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          '$label ${formatAffiliationInstant(instant)}',
          style: theme.textTheme.bodyMedium,
        ),
      );
}

/// Ayuda consultable sobre la afiliación y la salida.
class _AffiliationRules extends StatelessWidget {
  const _AffiliationRules();

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    Widget rule(String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, style: style),
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Cómo funciona la afiliación'),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        rule(affiliationDoesNotBlockText),
        rule(sharedRecordText),
        rule(noAutomaticVetAccessText),
        rule(birthsWhileAffiliatedText),
        const SizedBox(height: 16),
        const SectionHeading('Qué cambia al salir'),
        rule(withdrawalProcessText),
        rule(archiveAfterLeavingText),
        rule(birthsAfterLeavingText),
      ],
    );
  }
}
