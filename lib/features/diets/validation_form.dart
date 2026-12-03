/// Formulario de validación profesional compartido por perfiles y versiones
/// de fórmula (MOB-033).
///
/// Nada viene marcado: la persona confirma que revisó exactamente lo que se
/// muestra, escribe el motivo y vuelve a confirmar en un resumen antes de
/// enviar.
library;

import 'package:material_ui/material_ui.dart';

import '../../api/connection_status.dart';
import '../../session/session_controller.dart';
import '../../ui/status_views.dart';
import 'diet_evidence.dart';
import 'diet_grants.dart';
import 'diet_models.dart';

/// Por qué no se ofrece validar; vacío si se puede.
typedef ValidationBlockers = List<String>;

class ProfessionalValidationForm extends StatefulWidget {
  const ProfessionalValidationForm({
    super.key,
    required this.blockers,
    required this.reviewedLabel,
    required this.summary,
    required this.buttonLabel,
    required this.busy,
    required this.document,
    required this.evidenceService,
    required this.onValidate,
  });

  /// Motivos por los que no se puede validar; si hay alguno no se muestra
  /// el formulario.
  final ValidationBlockers blockers;

  /// Texto de la casilla «Revisé …».
  final String reviewedLabel;

  /// Lo que se valida, para el resumen de confirmación.
  final List<String> summary;
  final String buttonLabel;
  final bool busy;
  final DietReviewDocument? document;
  final DietReviewEvidenceService? evidenceService;
  final Future<void> Function(String reason, String evidenceId) onValidate;

  @override
  State<ProfessionalValidationForm> createState() =>
      _ProfessionalValidationFormState();
}

class _ProfessionalValidationFormState
    extends State<ProfessionalValidationForm> {
  final TextEditingController _reason = TextEditingController();
  bool _reviewed = false;
  bool _showErrors = false;
  DietReviewPdf? _pdf;
  String? _evidenceId;
  String? _evidenceMessage;
  bool _uploading = false;
  bool _uploadAttempted = false;
  bool _confirming = false;

  Future<void> _upload() async {
    final document = widget.document;
    final source = DietEvidenceSourceScope.maybeOf(context);
    final service = widget.evidenceService;
    if (document == null || source == null || service == null || _uploading) {
      return;
    }
    final session = SessionScope.of(context);
    final initial = session.state;
    bool canSend() =>
        mounted &&
        widget.document == document &&
        identical(session.state, initial) &&
        initial is ActiveSession &&
        initial.account.id == document.accountId &&
        initial.activeRanch?.id == document.ranchId &&
        initial.effectivePermissions.contains(nutritionValidatePermission);
    if (!canSend()) return;
    setState(() {
      _uploading = true;
      _evidenceMessage = null;
    });
    try {
      if (_pdf == null) {
        final selected = await source.select((
          accountId: document.accountId,
          ranchId: document.ranchId,
          resourceId: document.resourceId,
        ));
        if (selected == null || !canSend()) return;
        _pdf = DietReviewPdf.tryRead(selected);
        if (_pdf == null) {
          setState(() => _evidenceMessage = 'Elige un PDF de hasta 10 MB.');
        }
        // Android puede bloquear OviApp al abrir el selector externo.
        // El envío requiere otra acción ya de vuelta en la pantalla.
        return;
      }
      final pdf = _pdf!;
      _uploadAttempted = true;
      final uploaded = await service.uploadReviewPdf(
        document,
        pdf,
        canSend: canSend,
      );
      if (!canSend()) return;
      setState(() {
        if (uploaded) {
          _evidenceId = pdf.fileId;
          _pdf = null;
        } else {
          _evidenceMessage =
              'No se confirmó el PDF. Comprueba la conexión y reintenta.';
        }
      });
    } on Exception {
      if (!canSend()) return;
      setState(() => _evidenceMessage = 'No fue posible adjuntar el informe.');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_confirming || widget.busy) return;
    final problem = dietReasonProblem(_reason.text);
    final evidenceId = _evidenceId;
    if (!_reviewed || problem != null || evidenceId == null) {
      setState(() => _showErrors = true);
      return;
    }
    _confirming = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirma la validación'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in widget.summary) Text(line),
              const SizedBox(height: 8),
              Text('Motivo: ${_reason.text.trim()}'),
              const SizedBox(height: 8),
              const Text(
                'Quedará registrada a tu nombre como validación profesional.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(widget.buttonLabel),
          ),
        ],
      ),
    );
    _confirming = false;
    if (confirmed != true || !mounted) return;
    await widget.onValidate(_reason.text.trim(), evidenceId);
  }

  @override
  Widget build(BuildContext context) {
    final blockers = [
      ...widget.blockers,
      if (widget.document == null)
        'Falta la referencia de la versión para adjuntar su informe.',
      if (widget.evidenceService == null ||
          DietEvidenceSourceScope.maybeOf(context) == null)
        'La selección de informes PDF no está disponible en este dispositivo.',
    ];
    if (blockers.isNotEmpty) {
      return StatusPanel(
        kind: StatusKind.info,
        title: 'No se puede validar desde aquí.',
        message: blockers.join('\n'),
      );
    }
    final reasonProblem = _showErrors ? dietReasonProblem(_reason.text) : null;
    final online = ConnectionScope.of(context).status is ConnectionAvailable;
    final busy = widget.busy || _uploading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          value: _reviewed,
          onChanged: widget.busy
              ? null
              : (value) => setState(() => _reviewed = value ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(widget.reviewedLabel),
          subtitle: _showErrors && !_reviewed
              ? Text(
                  'Marca la casilla para confirmar tu revisión.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              : null,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _reason,
          enabled: !widget.busy,
          maxLength: dietReasonMax,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: 'Motivo de la validación',
            helperText: 'Entre $dietReasonMin y $dietReasonMax caracteres.',
            errorText: reasonProblem,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) {
            if (_showErrors) setState(() {});
          },
        ),
        const SizedBox(height: 8),
        if (_evidenceId == null)
          OutlinedButton.icon(
            onPressed: busy || !online ? null : _upload,
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: Text(
              _pdf == null
                  ? 'Adjuntar informe PDF'
                  : _uploadAttempted
                  ? 'Reintentar informe'
                  : 'Enviar informe PDF',
            ),
          )
        else
          const Text('Informe PDF confirmado por el servidor.'),
        if (_evidenceMessage case final message?)
          Semantics(liveRegion: true, child: Text(message)),
        if (_showErrors && _evidenceId == null)
          const Text('Adjunta el informe PDF antes de validar.'),
        if (!online)
          const Text('Conéctate para enviar el informe y validar la versión.'),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: busy || !online ? null : _submit,
          icon: const Icon(Icons.verified_outlined),
          label: Text(widget.busy ? 'Enviando…' : widget.buttonLabel),
        ),
      ],
    );
  }
}
