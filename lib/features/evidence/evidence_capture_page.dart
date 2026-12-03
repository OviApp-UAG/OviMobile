import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';
import 'evidence_models.dart';
import 'evidence_source.dart';
import 'image_processor.dart';

/// Standalone local workflow. The host provides an authorized resource scope
/// and a source adapter. No upload, disk storage or server state is performed.
class EvidenceCapturePage extends StatefulWidget {
  const EvidenceCapturePage({
    super.key,
    required this.session,
    required this.scope,
    required this.source,
    this.processor = const FlutterEvidenceImageProcessor(),
  });

  final SessionController session;
  final EvidenceScope scope;
  final EvidenceSource source;
  final EvidenceImageProcessor processor;

  @override
  State<EvidenceCapturePage> createState() => _EvidenceCapturePageState();
}

class _EvidenceCapturePageState extends State<EvidenceCapturePage> {
  int _generation = 0;
  // Invalidation drops the result, but cannot cancel a picker or codec.
  bool _workInFlight = false;
  LocalEvidenceStage _stage = LocalEvidenceStage.empty;
  LocalEvidenceIdentity? _identity;
  ProcessedEvidenceImage? _processed;
  ui.Image? _preview;
  EvidenceProblem? _problem;

  bool get _hasScope {
    final state = widget.session.state;
    return state is ActiveSession &&
        state.account.id == widget.scope.accountId &&
        state.activeRanch?.id == widget.scope.ranchId &&
        widget.scope.resourceId.isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_sessionChanged);
  }

  @override
  void didUpdateWidget(covariant EvidenceCapturePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_sessionChanged);
      widget.session.addListener(_sessionChanged);
    }
    if (oldWidget.scope != widget.scope ||
        oldWidget.session != widget.session) {
      _clear();
    }
  }

  void _sessionChanged() => setState(_clear);

  void _clear() {
    _generation++;
    _preview?.dispose();
    _preview = null;
    _identity = null;
    _processed = null;
    _problem = null;
    _stage = LocalEvidenceStage.empty;
  }

  @override
  void dispose() {
    widget.session.removeListener(_sessionChanged);
    _clear();
    super.dispose();
  }

  bool _isCurrent(LocalEvidenceIdentity identity) =>
      mounted &&
      _hasScope &&
      _identity == identity &&
      widget.scope == identity.scope &&
      _generation == identity.selectionId;

  Future<void> _select() async {
    if (!_hasScope || _workInFlight) return;
    setState(() {
      _workInFlight = true;
      _clear();
      _identity = LocalEvidenceIdentity(
        scope: widget.scope,
        selectionId: _generation,
      );
      _stage = LocalEvidenceStage.selecting;
    });
    final identity = _identity!;
    try {
      final source = await widget.source.select(identity.scope);
      if (!_isCurrent(identity)) return;
      if (source == null) {
        setState(_clear);
        return;
      }
      setState(() => _stage = LocalEvidenceStage.processing);
      final processed = await widget.processor.process(source);
      if (!_isCurrent(identity)) return;

      // Decode exactly the output that was measured and hashed. RawImage avoids
      // registering private bytes with Flutter's shared ImageProvider cache.
      final codec = await ui.instantiateImageCodec(processed.bytes);
      final ui.Image preview;
      try {
        preview = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      if (!_isCurrent(identity)) {
        preview.dispose();
        return;
      }
      setState(() {
        _processed = processed;
        _preview = preview;
        _stage = LocalEvidenceStage.ready;
      });
    } on EvidenceProblem catch (problem) {
      _fail(identity, problem);
    } catch (_) {
      _fail(
        identity,
        _stage == LocalEvidenceStage.selecting
            ? EvidenceProblem.selection
            : EvidenceProblem.processing,
      );
    } finally {
      _workInFlight = false;
      if (mounted) setState(() {});
    }
  }

  void _fail(LocalEvidenceIdentity identity, EvidenceProblem problem) {
    if (!_isCurrent(identity)) return;
    setState(() {
      _problem = problem;
      _stage = LocalEvidenceStage.failed;
    });
  }

  String _message(EvidenceProblem problem) => switch (problem) {
    EvidenceProblem.unsupportedFormat =>
      'Selecciona una imagen JPEG, PNG o WebP.',
    EvidenceProblem.damaged => 'La imagen está dañada o no se puede leer.',
    EvidenceProblem.sourceTooLarge =>
      'La imagen original es demasiado grande para procesarla.',
    EvidenceProblem.dimensionsTooLarge =>
      'Las dimensiones son demasiado grandes para procesar la imagen.',
    EvidenceProblem.animated => 'Selecciona una imagen fija.',
    EvidenceProblem.outputTooLarge => 'La imagen no cabe en 5 MB sin reducir demasiado el detalle. Toma o selecciona otra fotografía.',
    EvidenceProblem.selection => 'No se pudo seleccionar la imagen.',
    EvidenceProblem.processing => 'No se pudo procesar la imagen.',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Fotografía de evidencia')),
      bottomNavigationBar: _hasScope
          ? FieldActionBar(
              child: FilledButton.icon(
                onPressed: _workInFlight ? null : _select,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(
                  _stage == LocalEvidenceStage.empty
                      ? 'Seleccionar imagen'
                      : 'Seleccionar otra imagen',
                ),
              ),
            )
          : null,
      body: !_hasScope
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: StatusPanel(
                kind: StatusKind.warning,
                title: 'No se puede abrir esta fotografía',
                message: 'Vuelve a la ficha para seleccionar la evidencia.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const SectionHeading('Vista previa', large: true),
                const SizedBox(height: 12),
                if (_workInFlight)
                  const LoadingView(label: 'Preparando la fotografía…'),
                if (_problem case final problem?)
                  StatusPanel(
                    kind: StatusKind.error,
                    title: 'Revisa la imagen',
                    message: _message(problem),
                    liveRegion: true,
                  ),
                if (_preview case final preview?)
                  Semantics(
                    label: 'Vista previa de la fotografía',
                    image: true,
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.surface,
                      child: RawImage(
                        image: preview,
                        height: 260,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                if (_preview == null && !_workInFlight && _problem == null)
                  const StatusPanel(
                    kind: StatusKind.empty,
                    title: 'Aún no hay fotografía',
                    message: 'Selecciona la imagen que quieres revisar.',
                  ),
                if (_processed != null && !_workInFlight) ...[
                  const SizedBox(height: 10),
                  const StatusPanel(
                    kind: StatusKind.info,
                    title: 'Fotografía lista para revisar',
                    message: 'Solo está disponible en este teléfono.',
                  ),
                ],
              ],
            ),
    );
  }
}
