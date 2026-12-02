/// Formulario de validación profesional compartido por perfiles y versiones
/// de fórmula (MOB-033).
///
/// Nada viene marcado: la persona confirma que revisó exactamente lo que se
/// muestra, escribe el motivo y vuelve a confirmar en un resumen antes de
/// enviar.
library;

import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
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
  final Future<void> Function(String reason) onValidate;

  @override
  State<ProfessionalValidationForm> createState() =>
      _ProfessionalValidationFormState();
}

class _ProfessionalValidationFormState
    extends State<ProfessionalValidationForm> {
  final TextEditingController _reason = TextEditingController();
  bool _reviewed = false;
  bool _showErrors = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final problem = dietReasonProblem(_reason.text);
    if (!_reviewed || problem != null) {
      setState(() => _showErrors = true);
      return;
    }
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
    if (confirmed != true || !mounted) return;
    await widget.onValidate(_reason.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    if (widget.blockers.isNotEmpty) {
      return StatusPanel(
        kind: StatusKind.info,
        title: 'No se puede validar desde aquí.',
        message: widget.blockers.join('\n'),
      );
    }
    final reasonProblem = _showErrors ? dietReasonProblem(_reason.text) : null;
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
        FilledButton.icon(
          onPressed: widget.busy ? null : _submit,
          icon: const Icon(Icons.verified_outlined),
          label: Text(widget.busy ? 'Enviando…' : widget.buttonLabel),
        ),
      ],
    );
  }
}
