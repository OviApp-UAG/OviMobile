import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../api/user_messages.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_display.dart';
import '../animals/animal_models.dart';
import '../animals/animal_record_page.dart';
import '../animals/animal_service.dart';
import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'attach_evidence_page.dart';
import 'duplicate_review_page.dart';
import 'pending_review_messages.dart';
import 'pending_review_models.dart';
import 'pending_review_operations.dart';
import 'pending_review_service.dart';

/// «Pendientes del rancho» (MOB-018; RF-06, RF-16, RF-19; A-11 y A-12).
///
/// Una sola lista que distingue tres cosas y no las mezcla:
///
/// - **Fichas provisionales**: animales reales del inventario a los que les
///   falta un dato (REGLAS 3.1).
/// - **Fotografía pendiente**: animales reales del inventario cuya evidencia
///   no se ha completado (REGLAS 3.5).
/// - **Posibles duplicados de parto**: capturas que coinciden con un envío
///   anterior. Sus crías **no** están en el inventario y nunca se suman a las
///   fichas (RF-16: «No deberá sumar borradores o posibles duplicados como
///   altas»).
///
/// La interfaz solo oculta o explica según las concesiones del vínculo
/// activo; la autoridad es el servidor.
class PendingReviewsPage extends StatefulWidget {
  const PendingReviewsPage({
    super.key,
    required this.account,
    required this.membership,
    required this.service,
    required this.operations,
    this.evidenceSource,
    this.imageProcessor = const FlutterEvidenceImageProcessor(),
    this.animalService,
  });

  final Account account;
  final RanchMembership membership;
  final PendingReviewService service;
  final PendingReviewOperations operations;

  /// `null` si la aplicación no puede tomar ni elegir fotografías.
  final EvidenceSource? evidenceSource;
  final EvidenceImageProcessor imageProcessor;

  /// Para abrir la ficha de un animal; sin él, los renglones no navegan.
  final AnimalService? animalService;

  @override
  State<PendingReviewsPage> createState() => _PendingReviewsPageState();
}

/// Una sección de la lista con su propia carga, error y paginación.
class _Section<T> {
  bool loading = false;
  bool loadingMore = false;
  bool loaded = false;
  bool withheld = false;
  List<T> items = const [];
  int total = 0;
  bool hasNext = false;
  int page = 0;
  UserMessage? failure;
  String? supportReference;

  /// Cambia con cada consulta nueva: una respuesta anterior se descarta.
  int generation = 0;
}

class _PendingReviewsPageState extends State<PendingReviewsPage> {
  final _provisional = _Section<AnimalRecord>();
  final _awaitingPhoto = _Section<AnimalRecord>();
  final _duplicates = _Section<DuplicateReview>();

  /// `true` afiliado, `false` independiente, `null` sin saberlo.
  bool? _institutional;
  final List<OutcomeNotice> _notices = [];

  /// Hay una página abierta desde esta: un segundo toque no abre otra.
  bool _routeOpen = false;
  bool _returnCheckScheduled = false;
  final _scroll = ScrollController();

  String get _accountId => widget.account.id;
  String get _ranchId => widget.membership.ranch.id;
  Set<String> get _permissions => widget.membership.permissions;

  bool get _canViewRecords => _permissions.contains(recordsViewPermission);
  bool get _canReviewDuplicates =>
      _permissions.contains(duplicateReviewPermission);

  @override
  void initState() {
    super.initState();
    widget.operations.addListener(_operationsChanged);
    // Fuera de la construcción: la lectura notifica.
    Future<void>.microtask(() async {
      await widget.operations.restore(_accountId);
      // Si ya se había leído, no hay notificación que lo dispare.
      _scheduleReturnCheck();
    });
    unawaited(_reloadAll());
    unawaited(_loadAffiliation());
  }

  @override
  void dispose() {
    widget.operations.removeListener(_operationsChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _operationsChanged() {
    if (!mounted) return;
    setState(() {});
    _scheduleReturnCheck();
  }

  /// Al volver con escrituras en duda guardadas en el teléfono, consulta su
  /// acuse una vez sin que la persona lo pida (ADR-005). No envía nada.
  void _scheduleReturnCheck() {
    final operations = widget.operations;
    if (!mounted ||
        _returnCheckScheduled ||
        operations.restoreStateFor(_accountId) !=
            PendingReviewRestoreState.ready ||
        !operations.awaitsReturnCheck(_accountId, ranchId: _ranchId)) {
      return;
    }
    _returnCheckScheduled = true;
    Future<void>.microtask(() async {
      final settled = await operations.checkOnReturn(
        widget.service,
        accountId: _accountId,
        ranchId: _ranchId,
      );
      _returnCheckScheduled = false;
      if (!mounted || settled.isEmpty) return;
      setState(() {
        for (final item in settled) {
          _notices.add(describeReviewOutcome(item.write, item.result));
        }
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      unawaited(_reloadAll());
    });
  }

  Future<void> _loadAffiliation() async {
    final result = await widget.service.loadAffiliation(ranchId: _ranchId);
    if (!mounted) return;
    setState(() {
      _institutional = switch (result) {
        RanchAffiliationLoaded(:final institutional) => institutional,
        RanchAffiliationUnknown() => null,
      };
    });
  }

  Future<void> _reloadAll() => Future.wait([
    if (_canViewRecords) ...[
      _loadRecords(_provisional, RecordQuality.provisional),
      _loadRecords(_awaitingPhoto, RecordQuality.evidencePending),
    ],
    if (_canReviewDuplicates) _loadDuplicates(),
  ]);

  Future<void> _loadRecords(
    _Section<AnimalRecord> section,
    RecordQuality quality, {
    bool more = false,
  }) async {
    final generation = _begin(section, more: more);
    final result = await widget.service.listRecords(
      ranchId: _ranchId,
      quality: quality,
      page: more ? section.page + 1 : 1,
    );
    if (!mounted || generation != section.generation) return;
    setState(() {
      section.loading = false;
      section.loadingMore = false;
      switch (result) {
        case PendingRecordsLoaded(:final records, :final pagination):
          _fill(section, records, pagination, more: more, idOf: (r) => r.id);
        case PendingRecordsFailed(:final message, :final supportReference):
          section.failure = message;
          section.supportReference = supportReference;
      }
    });
  }

  Future<void> _loadDuplicates({bool more = false}) async {
    final section = _duplicates;
    final generation = _begin(section, more: more);
    final result = await widget.service.listDuplicateReviews(
      ranchId: _ranchId,
      status: DuplicateReviewStatus.underReview,
      page: more ? section.page + 1 : 1,
    );
    if (!mounted || generation != section.generation) return;
    setState(() {
      section.loading = false;
      section.loadingMore = false;
      switch (result) {
        case DuplicateReviewsLoaded(:final reviews, :final pagination):
          _fill(section, reviews, pagination, more: more, idOf: (r) => r.id);
        case DuplicateReviewsWithheld():
          section.withheld = true;
          section.loaded = false;
          section.items = const [];
        case DuplicateReviewsFailed(:final message, :final supportReference):
          section.failure = message;
          section.supportReference = supportReference;
      }
    });
  }

  int _begin<T>(_Section<T> section, {required bool more}) {
    final generation = ++section.generation;
    setState(() {
      section.failure = null;
      section.supportReference = null;
      section.withheld = false;
      if (more) {
        section.loadingMore = true;
      } else {
        section.loading = true;
      }
    });
    return generation;
  }

  /// Guarda una página. Un registro que ya estaba a la vista no se agrega
  /// otra vez: la misma identidad nunca aparece dos veces (RF-16).
  static void _fill<T>(
    _Section<T> section,
    List<T> page,
    AnimalPagination pagination, {
    required bool more,
    required String Function(T) idOf,
  }) {
    final seen = <String>{if (more) ...section.items.map(idOf)};
    section.items = [
      if (more) ...section.items,
      for (final item in page)
        if (seen.add(idOf(item))) item,
    ];
    section.total = pagination.totalItems;
    section.hasNext = pagination.hasNext;
    section.page = pagination.page;
    section.loaded = true;
  }

  Future<void> _open(Widget Function(BuildContext) builder) async {
    if (_routeOpen) return;
    _routeOpen = true;
    try {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute<void>(builder: builder));
    } finally {
      _routeOpen = false;
    }
    // Lo que se hizo en la otra página pudo cambiar la lista.
    if (mounted) unawaited(_reloadAll());
  }

  void _openRecord(AnimalRecord animal) {
    final service = widget.animalService;
    if (service == null) return;
    unawaited(
      _open(
        (_) => AnimalRecordPage(
          service: service,
          ranchId: _ranchId,
          animalId: animal.id,
          initial: animal,
        ),
      ),
    );
  }

  void _attach(EvidenceTarget target) {
    final source = widget.evidenceSource;
    if (source == null) return;
    unawaited(
      _open(
        (_) => AttachEvidencePage(
          account: widget.account,
          target: target,
          service: widget.service,
          operations: widget.operations,
          source: source,
          processor: widget.imageProcessor,
        ),
      ),
    );
  }

  void _review(DuplicateReview review) => unawaited(
    _open(
      (_) => DuplicateReviewPage(
        account: widget.account,
        membership: widget.membership,
        review: review,
        service: widget.service,
        operations: widget.operations,
        evidenceSource: widget.evidenceSource,
        imageProcessor: widget.imageProcessor,
      ),
    ),
  );

  Future<void> _resume(PendingReviewOperation pending) async {
    final write = pending.write;
    final result = await widget.operations.resolve(
      widget.service,
      accountId: _accountId,
      targetKey: write.targetKey,
    );
    if (!mounted) return;
    final stillInDoubt =
        widget.operations.pendingOn(_accountId, write.targetKey)?.inDoubt ??
        false;
    setState(
      () => _notices.add(
        describeReviewOutcome(write, result, stillInDoubt: stillInDoubt),
      ),
    );
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_reloadAll());
  }

  @override
  Widget build(BuildContext context) {
    final operations = widget.operations;
    final restore = operations.restoreStateFor(_accountId);
    final pending = operations.pendingFor(_accountId, ranchId: _ranchId);
    final busy = operations.isBusy(_accountId);
    return Scaffold(
      appBar: AppBar(title: const Text(pendingReviewsTitle)),
      body: RefreshIndicator(
        onRefresh: _reloadAll,
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            SectionHeading(widget.membership.ranch.name, large: true),
            const SizedBox(height: 12),
            if (restore == PendingReviewRestoreState.failed) ...[
              StatusPanel(
                kind: StatusKind.warning,
                title:
                    'No se pudo revisar si hay envíos sin resultado en este '
                    'teléfono',
                message:
                    'Para no repetir una decisión o una fotografía, esas '
                    'acciones no están disponibles hasta poder revisarlo. '
                    'Nada se borró.',
                actionLabel: 'Revisar de nuevo',
                actionIcon: Icons.refresh,
                onAction: () => operations.restore(_accountId),
              ),
              const SizedBox(height: 16),
            ],
            for (final (index, notice) in _notices.indexed) ...[
              StatusPanel(
                kind: notice.kind,
                title: notice.title,
                message: notice.message,
                supportReference: notice.supportReference,
                liveRegion: true,
                actionLabel: 'Entendido',
                onAction: () => setState(() => _notices.removeAt(index)),
              ),
              const SizedBox(height: 16),
            ],
            for (final item in pending) ...[
              _PendingOperationPanel(
                pending: item,
                hasImage: operations.hasImage(item.write.operationId),
                working:
                    operations.inFlightTarget(_accountId) ==
                    item.write.targetKey,
                onResume: busy ? null : () => _resume(item),
              ),
              const SizedBox(height: 16),
            ],
            _summary(),
            const SizedBox(height: 24),
            ..._recordsSection(
              title: 'Fichas provisionales',
              explanation:
                  'Animales del inventario a los que les falta un dato. '
                  'Cuentan como animales reales del rancho.',
              empty: 'No hay fichas provisionales.',
              section: _provisional,
              quality: RecordQuality.provisional,
            ),
            const SizedBox(height: 24),
            ..._recordsSection(
              title: 'Fotografía pendiente',
              explanation:
                  'Animales del inventario cuya fotografía de evidencia no '
                  'se ha completado. Sus datos se conservan.',
              empty: 'No hay fichas con fotografía pendiente.',
              section: _awaitingPhoto,
              quality: RecordQuality.evidencePending,
            ),
            const SizedBox(height: 24),
            ..._duplicatesSection(),
            const SizedBox(height: 24),
            const SectionHeading('Fichas guardadas por error'),
            const SizedBox(height: 8),
            const StatusPanel(
              kind: StatusKind.info,
              title:
                  'Anular o consolidar una ficha todavía no está disponible '
                  'en esta versión.',
              message:
                  'Una cría guardada por error o dos fichas del mismo animal '
                  'se corrigen con una solicitud de corrección autorizada, '
                  'que conserva el historial. Esta versión todavía no puede '
                  'enviarla: no borres ni captures de nuevo al animal.',
            ),
          ],
        ),
      ),
    );
  }

  /// Totales del rancho. Cada ficha se cuenta una vez y las crías de una
  /// captura en revisión no se suman: todavía no existen en el inventario.
  Widget _summary() {
    final lines = <String>[];
    if (!_canViewRecords) {
      lines.add('Tu vínculo con este rancho no incluye consultar animales.');
    } else if (_provisional.loaded && _awaitingPhoto.loaded) {
      final total = _provisional.total + _awaitingPhoto.total;
      lines.add(
        'Fichas del inventario con pendientes: $total '
        '(${_provisional.total} provisionales y ${_awaitingPhoto.total} con '
        'fotografía pendiente). Cada ficha se cuenta una sola vez.',
      );
    }
    if (_canReviewDuplicates && _duplicates.loaded) {
      final declared = _duplicates.items.fold<int>(
        0,
        (sum, review) => sum + review.capture.offspring.length,
      );
      lines.add(
        _duplicates.total == 0
            ? 'Capturas de parto en revisión por posible duplicado: 0.'
            : 'Capturas de parto en revisión por posible duplicado: '
                  '${_duplicates.total}. Las crías declaradas en las capturas '
                  'a la vista ($declared) no están en el inventario y no se '
                  'suman a las fichas.',
      );
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeading('Resumen', large: true),
          const SizedBox(height: 8),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(line, style: Theme.of(context).textTheme.bodyLarge),
            ),
        ],
      ),
    );
  }

  List<Widget> _recordsSection({
    required String title,
    required String explanation,
    required String empty,
    required _Section<AnimalRecord> section,
    required RecordQuality quality,
  }) {
    final canAttach = _permissions.contains(fichaEvidencePermission);
    final anyAwaiting = section.items.any((record) => record.evidencePending);
    return [
      SectionHeading(
        section.loaded ? '$title (${section.total})' : title,
        large: true,
      ),
      const SizedBox(height: 4),
      Text(explanation),
      const SizedBox(height: 12),
      if (!_canViewRecords)
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Tu vínculo con este rancho no incluye consultar animales.',
          message:
              'Si lo necesitas, pide al dueño del rancho que te conceda ese '
              'permiso.',
        )
      else if (section.loading)
        LoadingView(label: 'Consultando $title…')
      else if (section.failure case final failure?)
        StatusPanel(
          kind: StatusKind.error,
          title: failure.title,
          message: failure.action,
          supportReference: section.supportReference,
          actionLabel: 'Reintentar',
          actionIcon: Icons.refresh,
          onAction: () => _loadRecords(section, quality),
        )
      else if (section.items.isEmpty)
        StatusPanel(
          kind: StatusKind.empty,
          title: empty,
          message: 'Desliza hacia abajo para actualizar la lista.',
        )
      else ...[
        if (anyAwaiting && canAttach && widget.evidenceSource == null) ...[
          const StatusPanel(
            kind: StatusKind.info,
            title: noPhotoSourceTitle,
            message: noPhotoSourceMessage,
          ),
          const SizedBox(height: 8),
        ],
        for (final record in section.items)
          _RecordTile(
            record: record,
            onOpen: widget.animalService == null
                ? null
                : () => _openRecord(record),
            attach: _attachStateFor(record, canAttach: canAttach),
            onAttach: () => _attach(
              EvidenceTarget.record(ranchId: _ranchId, animal: record),
            ),
          ),
        if (section.hasNext)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              onPressed: section.loadingMore
                  ? null
                  : () => _loadRecords(section, quality, more: true),
              child: Text(section.loadingMore ? 'Cargando…' : 'Cargar más'),
            ),
          ),
      ],
    ];
  }

  _AttachState _attachStateFor(AnimalRecord record, {required bool canAttach}) {
    if (!record.evidencePending || !canAttach) return _AttachState.hidden;
    final target = EvidenceTarget.record(ranchId: _ranchId, animal: record);
    if (widget.operations.pendingOn(_accountId, evidenceTargetKey(target)) !=
        null) {
      return _AttachState.awaitingResult;
    }
    if (widget.evidenceSource == null) return _AttachState.hidden;
    return widget.operations.restoreStateFor(_accountId) ==
            PendingReviewRestoreState.ready
        ? _AttachState.offered
        : _AttachState.hidden;
  }

  List<Widget> _duplicatesSection() {
    final section = _duplicates;
    final who = whoReviewsDuplicates(_institutional);
    return [
      SectionHeading(
        section.loaded
            ? 'Posibles duplicados de parto (${section.total})'
            : 'Posibles duplicados de parto',
        large: true,
      ),
      const SizedBox(height: 4),
      const Text(
        'Capturas de un parto que coinciden con otra ya recibida. La primera '
        'se conserva; la segunda espera una decisión y sus crías no están en '
        'el inventario.',
      ),
      const SizedBox(height: 12),
      if (!_canReviewDuplicates || section.withheld)
        StatusPanel(
          kind: StatusKind.info,
          title: who.title,
          message: who.message,
        )
      else if (section.loading)
        const LoadingView(label: 'Consultando posibles duplicados…')
      else if (section.failure case final failure?)
        StatusPanel(
          kind: StatusKind.error,
          title: failure.title,
          message: failure.action,
          supportReference: section.supportReference,
          actionLabel: 'Reintentar',
          actionIcon: Icons.refresh,
          onAction: _loadDuplicates,
        )
      else if (section.items.isEmpty)
        const StatusPanel(
          kind: StatusKind.empty,
          title: 'No hay posibles duplicados por revisar.',
          message: 'Desliza hacia abajo para actualizar la lista.',
        )
      else ...[
        for (final review in section.items)
          _DuplicateTile(review: review, onReview: () => _review(review)),
        if (section.hasNext)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              onPressed: section.loadingMore
                  ? null
                  : () => _loadDuplicates(more: true),
              child: Text(section.loadingMore ? 'Cargando…' : 'Cargar más'),
            ),
          ),
      ],
    ];
  }
}

enum _AttachState { hidden, offered, awaitingResult }

/// Aviso persistente de una escritura sin resultado.
class _PendingOperationPanel extends StatelessWidget {
  const _PendingOperationPanel({
    required this.pending,
    required this.hasImage,
    required this.working,
    required this.onResume,
  });

  final PendingReviewOperation pending;
  final bool hasImage;
  final bool working;
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final write = pending.write;
    final isUpload = write is EvidenceUpload;
    final String title;
    final String message;
    if (pending.inDoubt) {
      title = isUpload
          ? 'No sabemos si la fotografía de ${write.label} llegó al servidor'
          : 'No sabemos si tu decisión sobre ${write.label} quedó registrada';
      message = isUpload
          ? 'El registro es el mismo y conserva sus datos. Toca '
                '«$consultResultAction» para preguntarle al servidor antes '
                'de adjuntarla otra vez.'
                '${hasImage ? '' : ' Si el servidor no la tiene, habrá que '
                          'elegir la fotografía de nuevo.'}'
          : 'No decidas otra vez. Toca «$consultResultAction» para '
                'preguntarle al servidor: si ya se había registrado, no se '
                'aplicará dos veces.';
    } else if (isUpload) {
      title = 'La fotografía de ${write.label} todavía no se envió';
      message = hasImage
          ? 'El servidor no procesó el envío. La fotografía se conserva en '
                'el teléfono para repetirlo.'
          : 'El servidor no procesó el envío y el teléfono ya no conserva la '
                'imagen: habrá que elegirla de nuevo.';
    } else {
      title = 'El servidor todavía no procesó tu decisión sobre ${write.label}';
      message =
          'Tu decisión y su motivo se conservan en el teléfono. Toca '
          '«$retrySendAction» para repetir el mismo envío.';
    }
    final action = pending.inDoubt ? consultResultAction : retrySendAction;
    return StatusPanel(
      kind: StatusKind.warning,
      title: title,
      message: message,
      actionLabel: working
          ? 'Consultando…'
          : (onResume == null ? null : action),
      actionIcon: Icons.refresh,
      onAction: working ? () {} : onResume,
    );
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({
    required this.record,
    required this.onOpen,
    required this.attach,
    required this.onAttach,
  });

  final AnimalRecord record;
  final VoidCallback? onOpen;
  final _AttachState attach;
  final VoidCallback onAttach;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // La fotografía se informa aparte: no es un dato de la ficha.
    final missing = {
      for (final item in record.pendingMissing)
        if (item.field != 'evidence_ids') missingFieldLabel(item.field),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              minTileHeight: 56,
              onTap: onOpen,
              title: Text(
                'Folio ${record.folio}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(record.sex.label),
                  const SizedBox(height: 4),
                  RecordQualityLabel(code: record.qualityCode),
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('Falta: ${missing.join(', ')}'),
                  ],
                  if (record.evidencePending &&
                      record.quality != RecordQuality.evidencePending) ...[
                    const SizedBox(height: 4),
                    const Text('También falta la fotografía.'),
                  ],
                ],
              ),
              trailing: onOpen == null
                  ? null
                  : const ExcludeSemantics(child: Icon(Icons.chevron_right)),
            ),
            if (attach == _AttachState.offered)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: OutlinedButton.icon(
                  onPressed: onAttach,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: Text('$attachPhotoAction al folio ${record.folio}'),
                ),
              )
            else if (attach == _AttachState.awaitingResult)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Hay un envío de fotografía sin resultado para esta ficha '
                  '(ver el aviso de arriba).',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DuplicateTile extends StatelessWidget {
  const _DuplicateTile({required this.review, required this.onReview});

  final DuplicateReview review;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final capture = review.capture;
    final date = capture.effectiveDate;
    final count = capture.offspring.length;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              date == null
                  ? 'Captura de parto sin fecha declarada'
                  : 'Captura del parto del ${formatCalendarDate(date)}',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text('Recibida el ${formatInstantDate(capture.receivedAt)}.'),
            const SizedBox(height: 4),
            Text(
              count == 1
                  ? '1 cría declarada. No está en el inventario.'
                  : '$count crías declaradas. No están en el inventario.',
            ),
            const SizedBox(height: 4),
            Text(matchBasisText(review.basisCode)),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: onReview,
              icon: const Icon(Icons.rule_outlined),
              label: Text(
                date == null
                    ? 'Revisar la captura'
                    : 'Revisar la captura del ${formatCalendarDate(date)}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
