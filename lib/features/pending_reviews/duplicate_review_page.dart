import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/operation_id.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_display.dart';
import '../animals/animal_models.dart';
import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'attach_evidence_page.dart';
import 'pending_review_messages.dart';
import 'pending_review_models.dart';
import 'pending_review_operations.dart';
import 'pending_review_service.dart';

/// Textos de las dos decisiones (REGLAS 3.5).
const String linkDuplicateOption =
    'Es el mismo parto: enlazar la segunda captura como duplicado';
const String admitDistinctOption =
    'Son partos distintos: admitir la segunda captura';

/// Etiqueta del botón que envía la decisión.
const String resolveDuplicateAction = 'Registrar la decisión';

/// Revisión de un posible duplicado de parto (RF-19, REGLAS 3.5, A-11).
///
/// Muestra lo que RF-19 pide ver —propuesta, original, evidencia y tiempos—
/// y permite a quien tiene la facultad decidir con motivo: enlazar los dos
/// envíos como el mismo parto o admitir el segundo como un hecho distinto.
/// El primer envío nunca se borra ni se modifica.
///
/// La decisión es una escritura en línea con `operation_id`: se registra en
/// [PendingReviewOperations] antes de enviarse y, si queda en duda, solo se
/// retoma consultando su acuse (ADR-005).
class DuplicateReviewPage extends StatefulWidget {
  const DuplicateReviewPage({
    super.key,
    required this.account,
    required this.membership,
    required this.review,
    required this.service,
    required this.operations,
    this.evidenceSource,
    this.imageProcessor = const FlutterEvidenceImageProcessor(),
  });

  final Account account;
  final RanchMembership membership;
  final DuplicateReview review;
  final PendingReviewService service;
  final PendingReviewOperations operations;
  final EvidenceSource? evidenceSource;
  final EvidenceImageProcessor imageProcessor;

  @override
  State<DuplicateReviewPage> createState() => _DuplicateReviewPageState();
}

class _DuplicateReviewPageState extends State<DuplicateReviewPage> {
  final _reason = TextEditingController();
  final _reasonFocus = FocusNode();
  final _scroll = ScrollController();
  DuplicateDecision? _decision;
  String? _decisionError;
  String? _reasonError;

  /// Resultado del último envío o consulta.
  OutcomeNotice? _notice;

  /// Revisión ya resuelta que devolvió el servidor.
  DuplicateReview? _resolved;

  /// La decisión terminó: ya no se ofrece decidir en esta pantalla.
  bool _closed = false;

  String get _accountId => widget.account.id;
  String get _ranchId => widget.membership.ranch.id;
  String get _targetKey => duplicateTargetKey(_ranchId, widget.review.id);

  bool get _canResolve =>
      widget.membership.permissions.contains(duplicateReviewPermission);

  @override
  void initState() {
    super.initState();
    widget.operations.addListener(_changed);
  }

  @override
  void dispose() {
    widget.operations.removeListener(_changed);
    _reason.dispose();
    _reasonFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _submit() async {
    final decision = _decision;
    final reason = _reason.text.trim();
    final reasonError = validateReason(reason);
    setState(() {
      _decisionError = decision == null
          ? 'Elige una de las dos decisiones.'
          : null;
      _reasonError = reasonError;
      _notice = null;
    });
    if (decision == null) return;
    if (reasonError != null) {
      _reasonFocus.requestFocus();
      return;
    }
    if (!await _confirm(decision) || !mounted) return;
    if (!widget.operations.canStart(_accountId, _targetKey)) return;

    final review = widget.review;
    final write = DuplicateResolution(
      operationId: newOperationId(),
      ranchId: _ranchId,
      label: captureLabel(review),
      reviewId: review.id,
      // Las versiones que la persona vio: si algo cambió, el servidor
      // responde conflicto y nada se aplica (RF-19).
      baseVersion: review.version,
      firstResourceVersion: review.first.version,
      decision: decision,
      reason: reason,
    );
    final result = await widget.operations.submit(
      widget.service,
      accountId: _accountId,
      write: write,
    );
    if (mounted) _show(write, result);
  }

  Future<void> _resume() async {
    final pending = widget.operations.pendingOn(_accountId, _targetKey);
    if (pending == null || widget.operations.isBusy(_accountId)) return;
    final result = await widget.operations.resolve(
      widget.service,
      accountId: _accountId,
      targetKey: _targetKey,
    );
    if (mounted) _show(pending.write, result);
  }

  void _show(ReviewWrite write, ReviewWriteResult result) {
    setState(() {
      _notice = describeReviewOutcome(
        write,
        result,
        stillInDoubt:
            widget.operations.pendingOn(_accountId, _targetKey)?.inDoubt ??
            false,
      );
      switch (result) {
        case ResolutionApplied(:final review):
          _resolved = review;
          _closed = true;
        case ReviewWriteRejected(:final fieldErrors):
          _reasonError = fieldErrors['motivo'];
          _decisionError = fieldErrors['decision'];
        case ReviewWriteFailed(:final kind, :final code):
          // La revisión ya no está como se vio: decidir aquí otra vez daría
          // el mismo conflicto. Se vuelve a la lista para ver la actual.
          _closed =
              kind == ReviewFailureKind.settledByReceipt ||
              (kind == ReviewFailureKind.rejected &&
                  (code == 'VERSION_CONFLICT' ||
                      code == 'STATE_CONFLICT' ||
                      code == 'IDEMPOTENCY_CONFLICT' ||
                      code == 'NOT_FOUND'));
        case EvidenceStored():
          break;
      }
    });
    // El resultado se muestra arriba: se lleva a la vista.
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<bool> _confirm(DuplicateDecision decision) async {
    final link = decision == DuplicateDecision.linkDuplicate;
    final count = widget.review.capture.offspring.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // Con texto grande en una pantalla angosta el contenido se desplaza
        // y las dos acciones siguen a la vista.
        scrollable: true,
        title: Text(
          link ? '¿Enlazar como duplicado?' : '¿Admitir como parto distinto?',
        ),
        content: Text(
          link
              ? 'La segunda captura quedará enlazada al primer parto y no se '
                    'admitirá. No se crea ni se borra ninguna cría. La '
                    'decisión no se puede reabrir.'
              : widget.review.needsInstitutionalReview
              ? 'Tu decisión quedará registrada, pero la captura todavía '
                    'necesita la revisión de la asociación: hasta entonces '
                    'no se guarda el parto y sus crías no entran al '
                    'inventario. El primer parto no cambia. La decisión no '
                    'se puede reabrir.'
              : 'Se guardará un segundo parto con ${count == 1 ? 'su cría' : 'sus $count crías'}, '
                    'que entrarán al inventario. El primer parto no cambia. '
                    'La decisión no se puede reabrir.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Volver a revisar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(link ? 'Sí, enlazar' : 'Sí, admitir'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  void _attachBirthPhoto(DuplicateReview resolved) {
    final source = widget.evidenceSource;
    final birthId = resolved.admittedBirthId;
    if (source == null || birthId == null) return;
    final date = resolved.capture.effectiveDate;
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AttachEvidencePage(
            account: widget.account,
            target: EvidenceTarget.birth(
              ranchId: _ranchId,
              birthId: birthId,
              label: date == null
                  ? 'el parto admitido'
                  : 'el parto del ${formatCalendarDate(date)}',
            ),
            service: widget.service,
            operations: widget.operations,
            source: source,
            processor: widget.imageProcessor,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final review = widget.review;
    final operations = widget.operations;
    final pending = operations.pendingOn(_accountId, _targetKey);
    final busy = operations.isBusy(_accountId);
    final working = operations.inFlightTarget(_accountId) == _targetKey;
    final restore = operations.restoreStateFor(_accountId);
    final notice = _notice;
    final resolved = _resolved;
    // Una decisión sin resultado congela la pantalla: su contenido no cambia
    // y no se inicia otra sobre la misma revisión.
    final frozen = pending != null;
    final canDecide =
        _canResolve &&
        review.isOpen &&
        !_closed &&
        !frozen &&
        restore == PendingReviewRestoreState.ready;

    return Scaffold(
      appBar: AppBar(title: const Text('Posible duplicado de parto')),
      body: ListView(
        controller: _scroll,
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
            const SizedBox(height: 16),
          ],
          if (resolved != null &&
              resolved.admittedAwaitingEvidence &&
              widget.membership.permissions.contains(
                birthEvidencePermission,
              )) ...[
            if (widget.evidenceSource == null)
              const StatusPanel(
                kind: StatusKind.info,
                title: noPhotoSourceTitle,
                message: noPhotoSourceMessage,
              )
            else
              OutlinedButton.icon(
                onPressed: () => _attachBirthPhoto(resolved),
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Adjuntar la fotografía del parto'),
              ),
            const SizedBox(height: 16),
          ],
          if (frozen && notice == null) ...[
            StatusPanel(
              kind: StatusKind.warning,
              title: pending.inDoubt
                  ? 'No sabemos si tu decisión sobre esta captura quedó '
                        'registrada'
                  : 'El servidor todavía no procesó tu decisión sobre esta '
                        'captura',
              message: pending.inDoubt
                  ? 'No decidas otra vez. Toca «$consultResultAction» para '
                        'preguntarle al servidor: si ya se había registrado, '
                        'no se aplicará dos veces.'
                  : 'Tu decisión y su motivo se conservan en el teléfono. '
                        'Toca «$retrySendAction» para repetir el mismo envío.',
            ),
            const SizedBox(height: 16),
          ],
          if (frozen) ...[
            FilledButton.icon(
              onPressed: busy ? null : _resume,
              icon: const Icon(Icons.refresh),
              label: Text(
                working
                    ? (pending.inDoubt ? 'Consultando…' : 'Enviando…')
                    : (pending.inDoubt ? consultResultAction : retrySendAction),
              ),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            matchBasisText(review.basisCode),
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 8),
          const Text(
            'Folios, horas y fotografías ayudan a comparar, pero una '
            'coincidencia de fechas no demuestra por sí sola que sea el mismo '
            'parto.',
          ),
          const SizedBox(height: 20),
          _SubmissionCard(
            title: 'Primer envío (se conserva)',
            note: review.first.isBirth
                ? 'Parto guardado. Sus crías ya están en el inventario.'
                : 'Captura que también espera revisión. Sus crías todavía no '
                      'están en el inventario.',
            submission: review.first,
            mine: review.first.actorId == _accountId,
          ),
          const SizedBox(height: 12),
          _SubmissionCard(
            title: 'Segunda captura (en revisión)',
            note:
                'Es una propuesta: sus crías no están en el inventario y no '
                'cuentan como animales del rancho hasta que se admita.',
            submission: review.capture,
            mine: review.capture.actorId == _accountId,
          ),
          if (review.needsInstitutionalReview) ...[
            const SizedBox(height: 12),
            const StatusPanel(
              kind: StatusKind.info,
              title:
                  'Esta captura necesita además la revisión de la asociación.',
              message:
                  'Si decides que son partos distintos, tu decisión queda '
                  'registrada, pero la captura no entra al inventario hasta '
                  'que la asociación la revise.',
            ),
          ],
          const SizedBox(height: 24),
          const SectionHeading('Decisión', large: true),
          const SizedBox(height: 8),
          if (review.resolution case final resolution? when resolved == null)
            StatusPanel(
              kind: StatusKind.info,
              title: resolution.decision == DuplicateDecision.linkDuplicate
                  ? 'Ya se resolvió: se enlazó como duplicado.'
                  : 'Ya se resolvió: se admitió como parto distinto.',
              message:
                  'Resuelta el ${formatInstantDate(resolution.resolvedAt)}. '
                  'Motivo: ${resolution.reason}',
            )
          else if (!_canResolve)
            const StatusPanel(
              kind: StatusKind.info,
              title: 'Tu cuenta no puede resolver este posible duplicado.',
              message:
                  'En un rancho afiliado lo resuelve la asociación; en uno '
                  'independiente, un dueño con esa facultad.',
            )
          else if (_closed)
            StatusPanel(
              kind: StatusKind.info,
              title: 'Esta revisión ya no admite otra decisión aquí.',
              message: 'Vuelve a «$pendingReviewsTitle» para ver cómo quedó.',
              actionLabel: 'Volver a la lista',
              onAction: () => Navigator.of(context).maybePop(),
            )
          else ...[
            if (restore != PendingReviewRestoreState.ready)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Todavía no se puede decidir: se está revisando si hay un '
                  'envío sin resultado en este teléfono.',
                ),
              ),
            RadioGroup<DuplicateDecision>(
              groupValue: _decision,
              onChanged: (value) {
                if (!canDecide) return;
                setState(() {
                  _decision = value;
                  _decisionError = null;
                });
              },
              child: Column(
                children: [
                  RadioListTile<DuplicateDecision>(
                    value: DuplicateDecision.linkDuplicate,
                    enabled: canDecide,
                    title: const Text(linkDuplicateOption),
                    subtitle: const Text(
                      'No se admite la segunda captura. No se crea ni se '
                      'borra nada: los dos envíos quedan enlazados.',
                    ),
                  ),
                  RadioListTile<DuplicateDecision>(
                    value: DuplicateDecision.admitDistinct,
                    enabled: canDecide,
                    title: const Text(admitDistinctOption),
                    subtitle: const Text(
                      'Se guarda como otro parto y sus crías entran al '
                      'inventario. El primer parto no cambia.',
                    ),
                  ),
                ],
              ),
            ),
            if (_decisionError case final error?)
              Padding(
                padding: const EdgeInsets.only(left: 16, top: 4),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            TextField(
              controller: _reason,
              focusNode: _reasonFocus,
              enabled: canDecide,
              readOnly: !canDecide,
              minLines: 3,
              maxLines: 6,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Motivo de la decisión',
                helperText:
                    'De $reasonMinLength a $reasonMaxLength caracteres. '
                    'Queda en el historial.',
                helperMaxLines: 2,
                errorText: _reasonError,
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: canDecide && !busy ? _submit : null,
              child: Text(working ? 'Enviando…' : resolveDuplicateAction),
            ),
          ],
        ],
      ),
    );
  }
}

/// Un envío con lo que RF-19 pide comparar: fechas, crías y evidencia.
class _SubmissionCard extends StatelessWidget {
  const _SubmissionCard({
    required this.title,
    required this.note,
    required this.submission,
    required this.mine,
  });

  final String title;
  final String note;
  final ReviewSubmission submission;

  /// Lo capturó la cuenta en sesión.
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = submission.effectiveDate;
    final instant = submission.effectiveInstant;
    final photos = submission.evidenceCount;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 4),
            Text(note),
            const SizedBox(height: 12),
            Text(
              date == null
                  ? 'Fecha del parto: sin declarar'
                  : 'Fecha del parto: ${formatCalendarDate(date)}',
            ),
            Text(
              instant == null
                  ? 'Hora del parto: sin declarar'
                  : 'Hora del parto: ${_time(instant)}',
            ),
            Text(
              'Recibido por el servidor: '
              '${formatInstantDate(submission.receivedAt)}, '
              '${_time(submission.receivedAt)}',
            ),
            // Sin autor en la respuesta no se afirma quién lo capturó.
            if (submission.actorId != null)
              Text(
                mine
                    ? 'Lo capturó tu cuenta.'
                    : 'Lo capturó otra persona del rancho.',
              ),
            Text(
              photos == 0
                  ? 'Fotografías: ninguna'
                  : photos == 1
                  ? 'Fotografías: 1'
                  : 'Fotografías: $photos',
            ),
            const SizedBox(height: 12),
            Text(
              'Crías: ${submission.liveCount} vivas y '
              '${submission.stillbornCount} mortinatas',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final (index, child) in submission.offspring.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('${index + 1}. ${_describe(child)}'),
              ),
          ],
        ),
      ),
    );
  }

  /// Hora local del dispositivo, con minutos.
  static String _time(DateTime instant) {
    final local = instant.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  static String _describe(ReviewOffspring child) {
    final sex = AnimalSex.fromCode(child.sexCode)?.label;
    return [
      child.folio == null ? 'Sin folio' : 'Folio ${child.folio}',
      ?sex,
      switch (child.conditionCode) {
        'LIVE' => 'nacida viva',
        'STILLBORN' => 'mortinata',
        _ => 'condición sin declarar',
      },
      if (child.weightText case final weight?) '$weight kg',
    ].join(' · ');
  }
}
