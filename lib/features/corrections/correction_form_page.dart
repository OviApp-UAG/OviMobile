import 'package:material_ui/material_ui.dart';

import '../../ui/field_action_bar.dart';
import '../../ui/status_views.dart';

import '../evidence/evidence_source.dart';
import '../evidence/image_processor.dart';
import 'api_correction_service.dart';
import 'correction_models.dart';
import 'correction_pages.dart';

/// The host must obtain and authorize the birth snapshot before opening this
/// form. There is currently no production route that supplies that snapshot.
class CorrectionFormPage extends StatefulWidget {
  const CorrectionFormPage({
    super.key,
    required this.service,
    required this.birth,
    this.source,
    this.processor = const FlutterEvidenceImageProcessor(),
  });
  final ApiCorrectionService service;
  final AuthorizedBirth birth;
  final EvidenceSource? source;
  final EvidenceImageProcessor processor;

  @override
  State<CorrectionFormPage> createState() => _CorrectionFormPageState();
}

class _CorrectionFormPageState extends State<CorrectionFormPage> {
  final _key = GlobalKey<FormState>();
  final _date = TextEditingController();
  final _reason = TextEditingController();
  final _justification = TextEditingController();
  final _selected = <String>{};
  late final _service = widget.service;
  late final AuthorizedBirth _birth;
  late final _create = _service.creationFor(_birth.birthId);
  late final _upload = _service.uploadFor(_birth.birthId);
  bool _preparing = false;
  bool _replaced = false;
  String? _message;

  bool _isOpen() => mounted && !_replaced;
  bool get _authorized => _isOpen() && _service.permitsBirth(_birth);
  bool get _frozen =>
      _create.locked || _create.confirmed || _upload.locked || _preparing;

  @override
  void initState() {
    super.initState();
    _birth = widget.birth;
    _service.scope.addListener(_clear);
  }

  @override
  void didUpdateWidget(covariant CorrectionFormPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_replaced && (widget.service != _service || widget.birth != _birth)) {
      _replaced = true;
      _clear();
    }
  }

  void _clear() {
    _date.clear();
    _reason.clear();
    _justification.clear();
    _selected.clear();
    _message = null;
  }

  @override
  void dispose() {
    _service.scope.removeListener(_clear);
    _date.dispose();
    _reason.dispose();
    _justification.dispose();
    super.dispose();
  }

  Future<void> _chooseImage() async {
    final source = widget.source;
    if (source == null ||
        !_authorized ||
        _frozen ||
        _upload.resourceId != null ||
        _selected.length >= 20) {
      return;
    }
    if (!widget.service.isOnline()) {
      setState(() => _message = correctionOffline.message);
      return;
    }
    setState(() {
      _preparing = true;
      _message = null;
    });
    final identity = widget.birth.identity;
    try {
      final bytes = await source.select((
        accountId: identity.accountId,
        ranchId: identity.ranchId,
        resourceId: widget.birth.birthId,
      ));
      if (!mounted || !_authorized || bytes == null) return;
      final image = await widget.processor.process(bytes);
      if (!mounted || !_authorized) return;
      await _upload.start(widget.service.upload(widget.birth, image));
    } on Exception {
      if (mounted && _authorized) {
        setState(() => _message = 'No se pudo preparar la evidencia.');
      }
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _send() async {
    if (!_authorized || _frozen || !_key.currentState!.validate()) return;
    final evidence = _upload.evidence;
    setState(() => _message = null);
    try {
      await _create.start(
        widget.service.create(
          birth: widget.birth,
          changes: [BirthChange('fecha_efectiva', _date.text.trim())],
          reason: _reason.text,
          evidenceIds: _selected,
          uploads: [?evidence],
          noEvidenceReason: _selected.isEmpty && evidence == null
              ? _justification.text
              : null,
        ),
      );
    } on CorrectionFailure catch (failure) {
      if (mounted && _authorized) setState(() => _message = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Solicitar corrección de parto')),
    body: ListenableBuilder(
      listenable: Listenable.merge([widget.service.scope, _create, _upload]),
      builder: (context, _) {
        if (!_authorized) {
          return const Center(
            child: Text('Se requiere un parto autorizado y versionado.'),
          );
        }
        return CorrectionExitGuard(
          hasUnsettledWrite: _create.locked || _upload.locked,
          child: Form(
            key: _key,
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    children: [
                      const SectionHeading('Nueva fecha del parto', large: true),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _date,
                        enabled: !_frozen,
                        decoration: const InputDecoration(
                          labelText: 'Fecha efectiva propuesta (AAAA-MM-DD)',
                        ),
                        keyboardType: TextInputType.datetime,
                        validator: (value) => validCorrectionDate(value?.trim() ?? '')
                            ? null
                            : 'Indica una fecha válida en formato AAAA-MM-DD.',
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _reason,
                        enabled: !_frozen,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Motivo de la corrección',
                        ),
                        validator: _validateReason,
                      ),
                      const SizedBox(height: 18),
                      const SectionHeading('Evidencias'),
                      for (final (index, file) in widget.birth.evidenceIds
                          .where(correctionId)
                          .indexed)
                        CheckboxListTile(
                          title: Text('Evidencia del parto ${index + 1}'),
                          value: _selected.contains(file),
                          onChanged: _frozen
                              ? null
                              : (selected) => setState(() {
                                  if (selected == true &&
                                      _selected.length +
                                              (_upload.resourceId == null ? 0 : 1) <
                                          20) {
                                    _selected.add(file);
                                  } else {
                                    _selected.remove(file);
                                  }
                                }),
                        ),
                      if (_selected.isEmpty && _upload.resourceId == null)
                        TextFormField(
                          controller: _justification,
                          enabled: !_frozen,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Justificación sin evidencia',
                          ),
                          validator: _validateReason,
                        ),
                      if (widget.source != null && _upload.resourceId == null)
                        OutlinedButton(
                          onPressed: _frozen ? null : _chooseImage,
                          child: const Text('Seleccionar y cargar evidencia'),
                        ),
                      if (_preparing) const LinearProgressIndicator(),
                      CorrectionWriteFeedback(
                        controller: _upload,
                        confirmation: 'Evidencia disponible para esta solicitud.',
                      ),
                      if (_message case final message?) Text(message),
                      CorrectionWriteFeedback(
                        controller: _create,
                        confirmation: 'Creación de la solicitud confirmada.',
                      ),
                    ],
                  ),
                ),
                FieldActionBar(
                  child: FilledButton(
                    onPressed: _frozen ? null : _send,
                    child: const Text('Enviar solicitud'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  String? _validateReason(String? value) => validCorrectionReason(value ?? '')
      ? null
      : 'Escribe entre 10 y 1,000 caracteres.';
}
