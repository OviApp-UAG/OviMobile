/// «Sanidad» (MOB-025): acceso a la captura individual y por lote, y
/// capturas del rancho activo que esta cuenta confirmó y siguen sin
/// resultado o terminaron sin aplicarse.
///
/// Se abre desde «Animales», dentro del navegador que protege la puerta de
/// sesión de MOB-006: queda bajo el bloqueo local de 5 minutos (ADR-004) y
/// se cierra con cualquier cambio de sesión.
///
/// Cada registro lleva al frente su estado con las etiquetas de las reglas
/// 4.4: En dispositivo, Enviando, Confirmado, En revisión, Conflicto y
/// Rechazado.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import 'health_capture_page.dart';
import 'health_grants.dart';
import 'health_models.dart';
import 'health_service.dart';
import 'pending_health_captures.dart';

/// Texto del acceso a «Sanidad».
const String healthEntryLabel = 'Registrar sanidad';

/// Texto del acceso cuando la cuenta ya no puede capturar, pero conserva
/// capturas sin resolver en este rancho.
const String healthPendingEntryLabel = 'Ver capturas de sanidad pendientes';

/// Acceso a «Sanidad» para colocar en otra pantalla.
///
/// Se dibuja si el vínculo activo tiene la concesión de captura sanitaria,
/// sea cual sea su perfil, o si esta cuenta conserva en este rancho capturas
/// sin resolver: perder la concesión no las esconde (reglas 4.4).
class HealthEntryButton extends StatelessWidget {
  const HealthEntryButton({super.key, this.animal});

  final AnimalRecord? animal;

  @override
  Widget build(BuildContext context) {
    final captures = PendingHealthCapturesScope.maybeOf(context);
    if (captures == null && HealthServiceScope.maybeOf(context) == null) {
      return const SizedBox.shrink();
    }
    final session = SessionScope.of(context).state;
    if (session is! ActiveSession) return const SizedBox.shrink();
    final membership = session.activeMembership;
    if (membership == null) return const SizedBox.shrink();
    final canCapture = membership.permissions.contains(healthCapturePermission);
    final canRead = membership.permissions.contains(healthReadPermission);
    final unresolved =
        captures != null &&
        (captures
                .pendingFor(session.account.id, membership.ranch.id)
                .isNotEmpty ||
            captures
                .closedFor(session.account.id, membership.ranch.id)
                .isNotEmpty);
    if (!canCapture && !unresolved && (animal == null || !canRead)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => HealthPage(
              initialAnimal: animal == null
                  ? null
                  : CaptureAnimal(id: animal!.id, folio: animal!.folio),
            ),
          ),
        ),
        icon: const Icon(Icons.vaccines_outlined),
        label: Text(
          canCapture
              ? healthEntryLabel
              : unresolved
              ? healthPendingEntryLabel
              : 'Ver historial sanitario',
        ),
      ),
    );
  }
}

class HealthPage extends StatelessWidget {
  const HealthPage({super.key, this.today, this.initialAnimal});

  /// Reloj para las pruebas; por omisión, el del teléfono.
  final DateTime Function()? today;
  final CaptureAnimal? initialAnimal;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    Widget info(String title, String message) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        StatusPanel(kind: StatusKind.info, title: title, message: message),
      ],
    );
    final Widget body;
    switch (session) {
      case NoSession():
        body = info(
          'Todavía no hay una sesión iniciada.',
          'Inicia sesión y elige un rancho para capturar sanidad.',
        );
      case ActiveSession(activeMembership: null):
        body = info(
          'No hay un rancho activo.',
          'Elige el rancho con el que vas a trabajar en «Cuenta y rancho».',
        );
      case ActiveSession(:final account, activeMembership: final membership?):
        final service = HealthServiceScope.maybeOf(context);
        final animals = AnimalServiceScope.maybeOf(context);
        final captures = PendingHealthCapturesScope.maybeOf(context);
        if (service == null || animals == null || captures == null) {
          body = info(
            'Esta versión no tiene configurado el servidor de OviApp.',
            'La captura de sanidad necesita el servidor para elegir los '
                'animales y el producto. Pide a quien te entregó la '
                'aplicación que la configure.',
          );
        } else {
          body = _HealthView(
            key: ValueKey('${account.id}\u0000${membership.ranch.id}'),
            account: account,
            membership: membership,
            service: service,
            animals: animals,
            captures: captures,
            today: today,
            initialAnimal: initialAnimal,
          );
        }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Sanidad')),
      body: SafeArea(child: body),
    );
  }
}

final class _Notice {
  const _Notice(this.kind, this.title, this.message, {this.supportReference});

  final StatusKind kind;
  final String title;
  final String message;
  final String? supportReference;
}

class _HealthView extends StatefulWidget {
  const _HealthView({
    super.key,
    required this.account,
    required this.membership,
    required this.service,
    required this.animals,
    required this.captures,
    required this.today,
    required this.initialAnimal,
  });

  final Account account;
  final RanchMembership membership;
  final HealthService service;
  final AnimalService animals;
  final PendingHealthCaptures captures;
  final DateTime Function()? today;
  final CaptureAnimal? initialAnimal;

  @override
  State<_HealthView> createState() => _HealthViewState();
}

class _HealthViewState extends State<_HealthView> {
  _Notice? _notice;
  late final bool _canReadAnimalHistory = widget.membership.permissions
      .contains(healthReadPermission);
  late bool _loadingHistory =
      widget.initialAnimal != null && _canReadAnimalHistory;
  HealthTreatmentsResult? _history;

  @override
  void initState() {
    super.initState();
    if (_loadingHistory) unawaited(_loadAnimalHistory());
  }

  String get _ranchId => widget.membership.ranch.id;

  Future<void> _loadAnimalHistory() async {
    final animal = widget.initialAnimal;
    if (animal == null || !_canReadAnimalHistory) return;
    setState(() => _loadingHistory = true);
    final result = await widget.service.listTreatments(
      ranchId: _ranchId,
      animalId: animal.id,
    );
    if (!mounted) return;
    setState(() {
      _loadingHistory = false;
      _history = result;
    });
  }

  Future<void> _openCapture(HealthCaptureKind kind) async {
    final outcome = await Navigator.of(context).push<HealthCaptureOutcome>(
      MaterialPageRoute<HealthCaptureOutcome>(
        builder: (_) => HealthCapturePage(
          kind: kind,
          account: widget.account,
          membership: widget.membership,
          service: widget.service,
          animals: widget.animals,
          captures: widget.captures,
          today: widget.today,
          initialAnimal: kind == HealthCaptureKind.individual
              ? widget.initialAnimal
              : null,
        ),
      ),
    );
    if (outcome != null && mounted) {
      setState(() => _notice = _describe(outcome.capture, outcome.result));
      final initial = widget.initialAnimal;
      final captured = outcome.capture.animal;
      if (outcome.result is HealthCaptureAccepted &&
          initial != null &&
          captured?.id.toLowerCase() == initial.id.toLowerCase()) {
        unawaited(_loadAnimalHistory());
      }
    }
  }

  Future<void> _retry(PendingHealthCapture pending) async {
    // Un segundo toque antes de que la lista se redibuje no empieza otro
    // envío ni otra consulta.
    if (widget.captures.isBusy(pending.operationId)) return;
    setState(() => _notice = null);
    final result = await widget.captures.retry(
      widget.service,
      accountId: widget.account.id,
      ranchId: _ranchId,
      operationId: pending.operationId,
    );
    if (!mounted) return;
    // Un rechazo o conflicto queda en la lista hasta que se descarta; aquí
    // solo se avisa de lo que no deja registro propio.
    final leavesRecord = switch (result) {
      HealthCaptureAccepted() || HealthCaptureUnderReview() => false,
      _ => true,
    };
    setState(
      () => _notice = leavesRecord ? null : _describe(pending.capture, result),
    );
  }

  /// Aviso del resultado. `null` si la captura sigue pendiente: entonces la
  /// describe su propio aviso en la lista.
  static _Notice? _describe(HealthCapture capture, HealthSubmitResult result) {
    final subject = capture.subject;
    final excluded = capture.excluded.length;
    switch (result) {
      case HealthCaptureAccepted(:final membersDiffer, :final supportReference):
        if (membersDiffer) {
          return _Notice(
            StatusKind.warning,
            'Confirmado con diferencias. El servidor registró la captura '
                '($subject) con animales distintos de los que confirmaste.',
            'No la captures de nuevo. Avisa a soporte para revisarla.',
            supportReference: supportReference,
          );
        }
        return _Notice(
          StatusKind.success,
          'Confirmado. El servidor registró la aplicación ($subject).',
          [
            if (capture.kind == HealthCaptureKind.batch)
              excluded == 0
                  ? 'No hubo animales excluidos.'
                  : excluded == 1
                  ? 'Al animal excluido no se le registró nada.'
                  : 'A los $excluded animales excluidos no se les registró '
                        'nada.',
            'Es una captura: no queda validada por un profesional.',
          ].join(' '),
          supportReference: supportReference,
        );
      case HealthCaptureUnderReview(:final supportReference):
        return _Notice(
          StatusKind.info,
          'En revisión. El servidor recibió la captura ($subject).',
          'Todavía no la aplicó. No la captures de nuevo.',
          supportReference: supportReference,
        );
      case HealthCaptureRejected(:final generalMessages, :final fieldMessages):
        return _Notice(
          StatusKind.error,
          'Rechazado. El servidor no registró la captura ($subject).',
          [
            ...generalMessages,
            ...fieldMessages.values,
            'No se registró nada a ningún animal. Revisa los datos y '
                'captúrala de nuevo.',
          ].join(' '),
        );
      case HealthCaptureConflict(:final message, :final supportReference):
        return _Notice(
          StatusKind.warning,
          'Conflicto. ${message.title}',
          '${message.action} No se sabe si la captura ($subject) se aplicó: '
              'revisa la cartilla antes de capturarla de nuevo.',
          supportReference: supportReference,
        );
      case HealthCaptureFailed(
        kind: HealthFailureKind.knownRejection,
        :final message,
        :final supportReference,
      ):
        return _Notice(
          StatusKind.error,
          'Rechazado. ${message.title}',
          message.action,
          supportReference: supportReference,
        );
      case HealthCaptureFailed():
        return null;
    }
  }

  /// Contenido de la captura tal como se confirmó, para identificarla y, si
  /// hace falta, capturarla de nuevo.
  static String _content(HealthCapture capture) => [
    '${capture.product.name}, ${capture.quantity.format()} ${capture.unit}, '
        'vía ${capture.route}, el ${capture.effectiveDate.toWire()}. '
        'Aplicó: ${capture.responsible.label}.',
    if (capture.kind == HealthCaptureKind.batch) ...[
      'Se aplicó a: '
          '${capture.included.map((animal) => animal.folio).join(', ')}.',
      if (capture.excluded.isEmpty)
        'Sin excluidos.'
      else
        'Excluidos: '
            '${capture.excluded.map((item) => '${item.animal.folio} '
                '(${item.reason})').join('; ')}.',
    ],
  ].join(' ');

  static String _pendingTitle(PendingHealthCapture pending) {
    final subject = pending.capture.subject;
    return pending.inDoubt
        ? 'En dispositivo. No sabemos si el servidor registró la captura '
              '($subject).'
        : 'En dispositivo. El servidor no procesó la captura ($subject).';
  }

  static String _pendingMessage(PendingHealthCapture pending) {
    final failure = pending.lastFailure;
    return [
      _content(pending.capture),
      if (failure != null) '${failure.message.title} ${failure.message.action}',
      if (pending.inDoubt)
        'Se conserva tal como la confirmaste. No la captures de nuevo: al '
            'reintentar se consulta primero si ya quedó registrada.'
      else
        'Se conserva tal como la confirmaste y se enviará la misma.',
      'Si cierras la aplicación antes de enviarla, se pierde.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final captures = widget.captures;
    final permissions = widget.membership.permissions;
    final canCapture = permissions.contains(healthCapturePermission);
    final canValidate = permissions.contains(healthValidateClinicalPermission);
    return ListenableBuilder(
      listenable: captures,
      builder: (context, _) {
        final pending = captures.pendingFor(widget.account.id, _ranchId);
        final closed = captures.closedFor(widget.account.id, _ranchId);
        final notice = _notice;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            if (notice != null) ...[
              StatusPanel(
                kind: notice.kind,
                title: notice.title,
                message: notice.message,
                supportReference: notice.supportReference,
                liveRegion: true,
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => setState(() => _notice = null),
                  child: const Text('Entendido'),
                ),
              ),
              const SizedBox(height: 8),
            ],
            for (final item in pending) ...[
              if (captures.isBusy(item.operationId))
                StatusPanel(
                  kind: StatusKind.info,
                  title: captures.isConsulting(item.operationId)
                      ? 'En dispositivo. Consultando si la captura '
                            '(${item.capture.subject}) ya quedó registrada…'
                      : 'Enviando la captura (${item.capture.subject})…',
                  message: 'No cierres la aplicación.',
                )
              else
                StatusPanel(
                  kind: StatusKind.warning,
                  title: _pendingTitle(item),
                  message: _pendingMessage(item),
                  supportReference: item.lastFailure?.supportReference,
                  actionLabel: item.inDoubt
                      ? 'Consultar y reintentar'
                      : 'Reintentar el envío',
                  actionIcon: Icons.refresh,
                  onAction: () => unawaited(_retry(item)),
                ),
              const SizedBox(height: 16),
            ],
            for (final item in closed) ...[
              if (_describe(item.pending.capture, item.result)
                  case final described?)
                StatusPanel(
                  kind: described.kind,
                  title: described.title,
                  message:
                      '${described.message} Lo que confirmaste: '
                      '${_content(item.pending.capture)}',
                  supportReference: described.supportReference,
                  liveRegion: true,
                  actionLabel: 'Descartar este aviso',
                  actionIcon: Icons.check,
                  onAction: () => captures.dismiss(item),
                ),
              const SizedBox(height: 16),
            ],
            SectionHeading(
              widget.initialAnimal == null
                  ? 'Sanidad de ${widget.membership.ranch.name}'
                  : 'Sanidad · ${widget.initialAnimal!.folio}',
              large: true,
            ),
            const SizedBox(height: 8),
            if (!canCapture)
              StatusPanel(
                kind: StatusKind.info,
                title:
                    'Tu vínculo con este rancho no incluye capturar sanidad.',
                message:
                    'Si lo necesitas, pide al dueño de '
                    '${widget.membership.ranch.name} que te conceda ese '
                    'permiso. Las capturas que ya confirmaste siguen aquí.',
              )
            else ...[
              Text(
                canValidate
                    ? 'Captura lo que se aplicó. Puedes registrar el periodo '
                          'de retiro.'
                    : 'Captura lo que se aplicó. El periodo de retiro y la '
                          'validación clínica los registra el veterinario.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _openCapture(HealthCaptureKind.individual),
                icon: const Icon(Icons.vaccines_outlined),
                label: const Text('Aplicación individual'),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _openCapture(HealthCaptureKind.batch),
                icon: const Icon(Icons.groups_outlined),
                label: const Text('Aplicación por lote'),
              ),
            ],
            if (widget.initialAnimal != null) ...[
              const SizedBox(height: 24),
              ..._animalHistory(),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _animalHistory() {
    if (!_canReadAnimalHistory) {
      return const [
        StatusPanel(
          kind: StatusKind.info,
          title: 'Historial sanitario no disponible para este vínculo.',
          message: 'Puedes capturar una aplicación si tienes ese permiso.',
        ),
      ];
    }
    if (_loadingHistory) {
      return const [LoadingView(label: 'Consultando el historial sanitario…')];
    }
    return switch (_history) {
      null => const [],
      HealthTreatmentsLoaded(:final records) when records.isEmpty => const [
        StatusPanel(
          kind: StatusKind.empty,
          title: 'Sin aplicaciones registradas.',
          message: 'Las aplicaciones de este animal aparecerán aquí.',
        ),
      ],
      HealthTreatmentsLoaded(:final records) => [
        const SectionHeading('Aplicaciones registradas'),
        const SizedBox(height: 8),
        for (final record in records)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${record.productName} · ${record.quantity} ${record.unit}',
            ),
            subtitle: Text(
              '${record.effectiveDate.toWire()} · ${record.route}\n'
              'Motivo: ${record.reason}'
              '${record.nextDate == null ? '' : '\nPróxima aplicación: ${record.nextDate!.toWire()}'}'
              '\n${_withdrawalText(record)}',
            ),
            isThreeLine: true,
          ),
      ],
      HealthTreatmentsWithheld() => const [
        StatusPanel(
          kind: StatusKind.info,
          title: 'No tienes permiso para consultar este historial.',
          message:
              'Si necesitas consultarlo, pide al dueño del rancho que revise '
              'tu acceso.',
        ),
      ],
      HealthTreatmentsFailed(:final message, :final supportReference) => [
        StatusPanel(
          kind: StatusKind.error,
          title: message.title,
          message: message.action,
          supportReference: supportReference,
          actionLabel: 'Reintentar',
          actionIcon: Icons.refresh,
          onAction: _loadAnimalHistory,
          liveRegion: true,
        ),
      ],
    };
  }

  static String _withdrawalText(HealthTreatmentRecord record) {
    if (record.withdrawalMeatDays == null &&
        record.withdrawalMilkDays == null) {
      return 'Retiro no verificado.';
    }
    return 'Retiro: carne '
        '${record.withdrawalMeatDays?.toString() ?? 'no verificado'} días; '
        'leche ${record.withdrawalMilkDays?.toString() ?? 'no verificado'} días.';
  }
}
