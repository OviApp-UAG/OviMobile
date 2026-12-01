/// Piezas comunes de las pantallas de personas: textos, confirmaciones y
/// listas de facultades.
library;

import 'package:material_ui/material_ui.dart';

import '../session/session_models.dart';
import 'people_models.dart';
import 'people_service.dart';

/// Aviso fijo de que estas acciones son en línea (REGLAS_DE_NEGOCIO 4.1).
const String peopleOnlineOnlyMessage =
    'Invitar, aceptar y cambiar permisos necesita conexión: nada se guarda '
    'para enviarse después.';

/// Lo que se recuerda en toda confirmación de una invitación: el canal es
/// interno y no hay acceso antes de aceptar (REGLAS_DE_NEGOCIO 2.1).
const String invitationChannelMessage =
    'OviApp no envía SMS, WhatsApp ni correo. La persona verá la invitación '
    'dentro de OviApp al iniciar sesión con ese teléfono verificado, y no '
    'tendrá acceso al rancho hasta que la acepte.';

/// Etiqueta del botón que consulta el resultado de una acción en duda.
const String resolvePendingLabel = 'Consultar resultado';

/// Etiqueta del botón que repite una acción que el servidor no procesó.
const String retryPendingLabel = 'Reintentar el envío';

/// Texto de una facultad que esta versión no sabe describir.
const String unknownPermissionLabel = 'Facultad que esta versión no reconoce';

/// Fecha y hora locales de [instant], por ejemplo «8 dic 2026, 12:00».
String formatInstant(BuildContext context, DateTime instant) {
  final local = instant.toLocal();
  final localizations = MaterialLocalizations.of(context);
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: true,
  );
  return '${localizations.formatMediumDate(local)}, $time';
}

/// Teléfono para mostrar, o un texto neutro si el servidor no lo entregó.
String phoneOrUnknown(String? phone) => phone ?? 'teléfono no disponible';

/// Descripción corta de la acción [operation], para completar frases como
/// «No sabemos si se aplicó …».
String describeOperation(PeopleOperation operation) {
  final profile = operation.profile == null
      ? ''
      : ' como ${profileLabel(operation.profile!).toLowerCase()}';
  final phone = phoneOrUnknown(operation.phone);
  return switch (operation.kind) {
    PeopleOperationKind.invite => 'la invitación a $phone$profile',
    PeopleOperationKind.cancelInvitation =>
      'la cancelación de la invitación a $phone',
    PeopleOperationKind.resendInvitation =>
      'el reenvío de la invitación a $phone',
    PeopleOperationKind.changePermissions =>
      'el cambio de permisos de una persona$profile',
    PeopleOperationKind.revokeMember =>
      'el retiro de acceso de una persona$profile',
    PeopleOperationKind.acceptInvitation =>
      'la aceptación de una invitación$profile',
    PeopleOperationKind.rejectInvitation =>
      'el rechazo de una invitación$profile',
  };
}

/// Lista de facultades con su etiqueta. Las que esta versión no reconoce se
/// cuentan, sin mostrar su código.
class PermissionSummary extends StatelessWidget {
  const PermissionSummary({
    super.key,
    required this.permissions,
    this.emptyText = 'Sin facultades concedidas.',
  });

  final Iterable<String> permissions;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    final sorted = sortPermissions(permissions);
    final known = [for (final code in sorted) ?permissionLabel(code)];
    final unknown = sorted.length - known.length;
    if (sorted.isEmpty) {
      return Text(emptyText, style: style);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final label in known) Text('• $label', style: style),
        if (unknown > 0)
          Text(
            unknown == 1
                ? '• 1 facultad que esta versión no reconoce'
                : '• $unknown facultades que esta versión no reconoce',
            style: style,
          ),
      ],
    );
  }
}

/// Pide confirmar una acción con un texto que dice qué va a pasar.
///
/// Devuelve `true` solo si la persona toca [confirmLabel]. Cerrar el diálogo
/// de cualquier otra forma no confirma nada.
Future<bool> confirmPeopleAction(
  BuildContext context, {
  required String title,
  required List<Widget> body,
  required String confirmLabel,
  String cancelLabel = 'Volver',
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Resultado de [askReason]: confirmado con su motivo (quizá vacío si era
/// opcional).
typedef ReasonAnswer = ({String reason});

/// Pide confirmar una acción que lleva motivo (tipo Motivo, 10 a 1,000
/// caracteres). Con [required] en `false` el motivo puede quedar vacío.
///
/// Devuelve `null` si la persona no confirma.
Future<ReasonAnswer?> askReason(
  BuildContext context, {
  required String title,
  required List<Widget> body,
  required String confirmLabel,
  bool required = true,
  String cancelLabel = 'Volver',
}) => showDialog<ReasonAnswer>(
  context: context,
  builder: (context) => _ReasonDialog(
    title: title,
    body: body,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
    required: required,
  ),
);

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.required,
  });

  final String title;
  final List<Widget> body;
  final String confirmLabel;
  final String cancelLabel;
  final bool required;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _confirm() {
    final problem = reasonProblem(_reason.text, required: widget.required);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.of(context).pop((reason: _reason.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...widget.body,
          const SizedBox(height: 16),
          TextField(
            controller: _reason,
            minLines: 2,
            maxLines: 5,
            maxLength: reasonMaxLength,
            decoration: InputDecoration(
              labelText: widget.required ? 'Motivo' : 'Motivo (opcional)',
              helperText:
                  'De $reasonMinLength a $reasonMaxLength caracteres. Queda '
                  'en el historial del rancho.',
              helperMaxLines: 3,
              errorText: _problem,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) {
              if (_problem != null) setState(() => _problem = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(onPressed: _confirm, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
