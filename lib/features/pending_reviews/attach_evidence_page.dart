import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../api/operation_id.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../evidence/evidence_models.dart';
import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'pending_review_messages.dart';
import 'pending_review_models.dart';
import 'pending_review_operations.dart';
import 'pending_review_service.dart';

/// Etiqueta del botón que elige la fotografía.
const String choosePhotoAction = 'Elegir fotografía';

/// Etiqueta del botón que la envía.
const String sendPhotoAction = 'Adjuntar esta fotografía';

/// Adjunta una fotografía a un registro que ya existe (REGLAS 3.5 y 6.2,
/// ADR-006, A-12).
///
/// «Se retoma el mismo registro»: la fotografía viaja con el identificador
/// del animal o del parto ya guardado y nunca crea otro. Si el envío falla,
/// el registro sigue igual, pendiente de evidencia, y la carga se conserva
/// con su `file_id` para retomarla; en duda, solo consultando su acuse
/// (ADR-005).
///
/// La imagen se convierte y comprime con el procesador de MOB-014 (sin
/// metadatos de ubicación, hasta 5 MB) y se muestra antes de enviarla.
class AttachEvidencePage extends StatefulWidget {
  const AttachEvidencePage({
    super.key,
    required this.account,
    required this.target,
    required this.service,
    required this.operations,
    required this.source,
    this.processor = const FlutterEvidenceImageProcessor(),
  });

  final Account account;
  final EvidenceTarget target;
  final PendingReviewService service;
  final PendingReviewOperations operations;
  final EvidenceSource source;
  final EvidenceImageProcessor processor;

  @override
  State<AttachEvidencePage> createState() => _AttachEvidencePageState();
}

class _AttachEvidencePageState extends State<AttachEvidencePage> {
  ProcessedEvidenceImage? _image;
  ui.Image? _preview;
  bool _choosing = false;
  String? _problem;
  OutcomeNotice? _notice;

  /// La fotografía quedó guardada: no se ofrece adjuntar otra aquí.
  bool _stored = false;

  /// Cómo quedó la ficha según el servidor, después de guardar la
  /// fotografía.
  String? _recordAfter;

  String get _accountId => widget.account.id;
  String get _targetKey => evidenceTargetKey(widget.target);

  @override
  void initState() {
    super.initState();
    widget.operations.addListener(_changed);
  }

  @override
  void dispose() {
    widget.operations.removeListener(_changed);
    _preview?.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _choose() async {
    if (_choosing) return;
    setState(() {
      _choosing = true;
      _problem = null;
      _notice = null;
    });
    try {
      final target = widget.target;
      final bytes = await widget.source.select((
        accountId: _accountId,
        ranchId: target.ranchId,
        resourceId: target.resourceId,
      ));
      if (!mounted || bytes == null) return;
      final processed = await widget.processor.process(bytes);
      // Se muestra exactamente lo que se medirá, se firmará y se enviará.
      final codec = await ui.instantiateImageCodec(processed.bytes);
      final ui.Image preview;
      try {
        preview = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      if (!mounted) {
        preview.dispose();
        return;
      }
      setState(() {
        _preview?.dispose();
        _preview = preview;
        _image = processed;
      });
    } on EvidenceProblem catch (problem) {
      if (mounted) setState(() => _problem = _describe(problem));
    } on Exception {
      if (mounted) {
        setState(() => _problem = 'No se pudo preparar la fotografía.');
      }
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _send() async {
    final image = _image;
    if (image == null || !widget.operations.canStart(_accountId, _targetKey)) {
      return;
    }
    final target = widget.target;
    final write = EvidenceUpload(
      // Identidades nuevas para esta fotografía. Un reintento del mismo
      // contenido las conserva; otros bytes son otra carga (ADR-006).
      operationId: newOperationId(),
      fileId: newOperationId(),
      ranchId: target.ranchId,
      label: target.label,
      resourceId: target.resourceId,
      purpose: target.purpose,
      sha256: image.hash,
    );
    final result = await widget.operations.submit(
      widget.service,
      accountId: _accountId,
      write: write,
      image: image,
    );
    if (mounted) _show(write, result);
  }

  bool get _stillInDoubt =>
      widget.operations.pendingOn(_accountId, _targetKey)?.inDoubt ?? false;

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
        stillInDoubt: _stillInDoubt,
      );
      if (result is EvidenceStored) {
        _stored = true;
        _preview?.dispose();
        _preview = null;
        _image = null;
      }
    });
    if (result is EvidenceStored &&
        widget.target.purpose == EvidencePurpose.animal) {
      unawaited(_readRecordAfter());
    }
  }

  /// La calidad de la ficha la calcula el servidor: se vuelve a leer en vez
  /// de suponer que quedó completa.
  Future<void> _readRecordAfter() async {
    final target = widget.target;
    final record = await widget.service.refreshRecord(
      ranchId: target.ranchId,
      animalId: target.resourceId,
    );
    if (!mounted || record == null) return;
    final quality =
        record.quality?.label ?? 'un estado que esta versión no reconoce';
    setState(() {
      _recordAfter = record.quality == RecordQuality.evidencePending
          ? 'El servidor todavía marca la ficha como «$quality». Si el '
                'animal nació en un parto registrado en OviApp, lo que falta '
                'es la fotografía de ese parto, que esta versión todavía no '
                'puede adjuntar desde la ficha.'
          : 'El servidor marca ahora la ficha como «$quality».';
    });
  }

  static String _describe(EvidenceProblem problem) => switch (problem) {
    EvidenceProblem.unsupportedFormat => 'Elige una imagen JPEG, PNG o WebP.',
    EvidenceProblem.damaged => 'La imagen está dañada o no se puede leer.',
    EvidenceProblem.sourceTooLarge =>
      'La imagen original es demasiado grande para procesarla.',
    EvidenceProblem.dimensionsTooLarge =>
      'Las dimensiones son demasiado grandes para procesar la imagen.',
    EvidenceProblem.animated => 'Elige una imagen fija.',
    EvidenceProblem.outputTooLarge =>
      'La imagen no cabe en 5 MB sin perder demasiado detalle. Toma o elige '
          'otra fotografía.',
    EvidenceProblem.selection => 'No se pudo elegir la imagen.',
    EvidenceProblem.processing => 'No se pudo procesar la imagen.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final operations = widget.operations;
    final pending = operations.pendingOn(_accountId, _targetKey);
    final busy = operations.isBusy(_accountId);
    final working = operations.inFlightTarget(_accountId) == _targetKey;
    final restore = operations.restoreStateFor(_accountId);
    final image = _image;
    final notice = _notice;
    final label = widget.target.label;

    return Scaffold(
      appBar: AppBar(title: const Text(attachPhotoAction)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: [
          Text(
            'La fotografía se adjunta a $label.',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            widget.target.purpose == EvidencePurpose.birth
                ? 'Es el mismo parto que ya está guardado: no se crea otro. '
                      'Una fotografía del parto sirve para todas sus crías.'
                : 'Es la misma ficha que ya está guardada: no se crea otro '
                      'animal y los demás datos no cambian.',
          ),
          if (widget.target.caveat case final caveat? when !_stored) ...[
            const SizedBox(height: 8),
            Text(caveat),
          ],
          const SizedBox(height: 16),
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
          if (_stored) ...[
            if (_recordAfter case final after?)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Semantics(liveRegion: true, child: Text(after)),
              ),
            FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Volver'),
            ),
          ] else if (restore != PendingReviewRestoreState.ready)
            const StatusPanel(
              kind: StatusKind.warning,
              title:
                  'Todavía no se puede adjuntar: no se ha podido revisar si '
                  'hay un envío sin resultado en este teléfono.',
              message: 'Vuelve a «$pendingReviewsTitle» para revisarlo.',
            )
          else if (pending != null) ...[
            if (notice == null) ...[
              StatusPanel(
                kind: StatusKind.warning,
                title: pending.inDoubt
                    ? 'No sabemos si la fotografía de $label llegó al '
                          'servidor'
                    : 'La fotografía de $label todavía no se envió',
                message: pending.inDoubt
                    ? 'El registro es el mismo y conserva sus datos. '
                          'Consulta el resultado antes de adjuntarla otra '
                          'vez.'
                    : 'El servidor no procesó el envío. Se repetirá el mismo, '
                          'con la misma fotografía.',
              ),
              const SizedBox(height: 16),
            ],
            FilledButton.icon(
              onPressed: busy ? null : _resume,
              icon: const Icon(Icons.refresh),
              label: Text(
                working
                    ? (pending.inDoubt ? 'Consultando…' : 'Enviando…')
                    : (pending.inDoubt ? consultResultAction : retrySendAction),
              ),
            ),
          ] else ...[
            if (_choosing) const LinearProgressIndicator(),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    problem,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
            if (_preview case final preview?) ...[
              Semantics(
                label: 'Vista previa de la fotografía que se enviará',
                image: true,
                // RawImage no registra los bytes privados en la caché común
                // de imágenes de Flutter.
                child: RawImage(
                  image: preview,
                  height: 260,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 8),
              if (image != null)
                Text(
                  '${image.format.label} · '
                  '${(image.bytes.lengthInBytes / 1000).ceil()} kB. Revisa '
                  'que se distinga bien; si no, elige otra.',
                ),
              const SizedBox(height: 12),
            ],
            OutlinedButton.icon(
              onPressed: _choosing || busy ? null : _choose,
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(
                image == null ? choosePhotoAction : 'Elegir otra fotografía',
              ),
            ),
            if (image != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _choosing || busy ? null : _send,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: Text(working ? 'Enviando…' : sendPhotoAction),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
