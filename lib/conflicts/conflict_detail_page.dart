import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ui/status_views.dart';
import 'conflict_center.dart';
import 'conflict_current.dart';
import 'conflict_kinds.dart';
import 'conflict_messages.dart';
import 'conflict_models.dart';
import 'conflict_policy.dart';
import 'conflict_scope.dart';

/// Etiqueta del botón que guarda la resolución de ADR-005.
const String conflictConfirmAction =
    'Confirmar mi captura sobre la versión vigente';

/// Título de la sección del registro vigente cuando la captura lo edita.
const String conflictCurrentValueTitle = 'Valor vigente en el servidor';

/// Título de esa sección cuando la captura es un alta: el registro vigente
/// solo da contexto.
const String conflictCurrentStateTitle = 'Estado vigente del registro';

/// Etiqueta del botón que vuelve a pedir el valor vigente.
const String conflictReloadCurrentAction = 'Consultar de nuevo';

/// Etiqueta del botón que abre el formulario del módulo de captura.
const String conflictCorrectAction = 'Corregir y volver a capturar';

/// Etiqueta del botón que vuelve a leer la cola.
const String conflictRecheckAction = 'Revisar de nuevo';

/// Una captura en conflicto o rechazada: qué pasó, lo capturado, el valor
/// vigente si la persona puede verlo y lo que se le permite hacer.
class ConflictDetailPage extends StatefulWidget {
  const ConflictDetailPage({
    super.key,
    required this.scope,
    required this.operationId,
  });

  /// Cuenta y rancho de la captura. Con otro acceso no se muestra.
  final ConflictScopeKey scope;
  final String operationId;

  @override
  State<ConflictDetailPage> createState() => _ConflictDetailPageState();
}

class _ConflictDetailPageState extends State<ConflictDetailPage> {
  ConflictCurrent? _current;
  bool _loadingCurrent = false;
  bool _saving = false;
  ConflictResolution? _result;
  bool _requested = false;

  ConflictRecord? _record(ConflictCenter center) {
    final snapshot = center.snapshot;
    if (snapshot.scope != widget.scope) return null;
    for (final record in snapshot.records) {
      if (record.operationId == widget.operationId) return record;
    }
    return null;
  }

  /// Pide el valor vigente una vez, en cuanto la captura está en la lista.
  ///
  /// ADR-002: ante un conflicto «se consulta la versión actual». Un rechazo
  /// no depende del valor vigente y una captura ya atendida tampoco. Se
  /// decide al construir, no al montar, porque otra pantalla puede abrir
  /// este detalle antes de que la cola termine de leerse.
  void _requestCurrent(ConflictCenter center, ConflictRecord record) {
    if (_requested ||
        record.cause.isRejection ||
        record.stage != ConflictStage.open) {
      return;
    }
    _requested = true;
    // Fuera de la construcción: la consulta cambia el estado.
    Future<void>.microtask(() {
      if (mounted) unawaited(_loadCurrent(center, record));
    });
  }

  Future<void> _loadCurrent(
    ConflictCenter center,
    ConflictRecord record,
  ) async {
    if (_loadingCurrent) return;
    setState(() => _loadingCurrent = true);
    final current = await center.loadCurrent(record);
    if (!mounted) return;
    setState(() {
      _loadingCurrent = false;
      _current = current;
    });
  }

  Future<void> _confirm(
    ConflictCenter center,
    ConflictRecord record,
    ConflictCurrentFound current,
  ) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Confirmar tu captura?'),
        content: const SingleChildScrollView(
          child: Text(
            'Se guardará en este teléfono una captura nueva con los mismos '
            'datos, hecha sobre la versión vigente que acabas de revisar.\n\n'
            'La captura que quedó en conflicto se conserva sin cambios. Si '
            'el registro vuelve a cambiar antes de que la nueva llegue al '
            'servidor, volverá a quedar en conflicto.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted || _saving) return;
    setState(() => _saving = true);
    final result = await center.confirmOnCurrentVersion(record, current);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final center = ConflictScope.maybeOf(context);
    final record = center == null ? null : _record(center);
    if (center != null && record != null) _requestCurrent(center, record);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          record == null ? conflictsEntryTitle : conflictKindLabel(record),
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: center == null || record == null
                  ? [
                      if (center != null &&
                          center.snapshot.phase == ConflictPhase.loading &&
                          center.snapshot.scope == widget.scope)
                        const LoadingView(label: 'Revisando las capturas…')
                      else
                        StatusPanel(
                          kind: StatusKind.info,
                          title:
                              _result?.status == ConflictResolutionStatus.saved
                              ? 'Tu captura quedó guardada en este teléfono.'
                              : 'Esta captura ya no está en la lista del '
                                    'rancho activo.',
                          message:
                              'Vuelve a la lista para ver las capturas de este '
                              'rancho.',
                        ),
                    ]
                  : _content(context, center, record),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    ConflictCenter center,
    ConflictRecord record,
  ) {
    final theme = Theme.of(context);
    final operation = record.operation;
    final receipt = record.receipt;
    final serverMessage = receipt?.errorMessage?.trim();
    final current = _current;
    final options = center.optionsFor(record, current);

    final effective = formatConflictDay(operation.effectiveDate);
    final created = operation.createdAt;
    final dates = <(String, String)>[
      if (effective != null) ('Fecha del hecho', effective),
      if (created != null)
        ('Guardada en este teléfono', formatConflictInstant(created)),
      if (receipt != null)
        ('Respuesta del servidor', formatConflictInstant(receipt.receivedAt)),
    ];

    final kind = record.kind;
    final proposed = <(String, String)>[
      if (kind != null)
        for (final field in kind.fields)
          if (operation.payload.containsKey(field.key))
            if (field.format(operation.payload[field.key]) case final text?)
              (field.label, text),
    ];

    return [
      if (record.attempt > 1) ...[
        Text(
          'Intento ${record.attempt}: esta captura sustituyó a una anterior '
          'que tampoco se aplicó.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
      ],
      StatusPanel(
        kind: record.cause.isRejection ? StatusKind.error : StatusKind.warning,
        title: conflictCauseTitle(record.cause),
        message: conflictCauseExplanation(record.cause),
      ),
      if (serverMessage != null && serverMessage.isNotEmpty) ...[
        const SizedBox(height: 16),
        _Value(label: 'Motivo que dio el servidor', value: serverMessage),
      ],
      if (dates.isNotEmpty) ...[
        const SizedBox(height: 24),
        const SectionHeading('Fechas'),
        for (final (label, value) in dates) _Value(label: label, value: value),
      ],
      const SizedBox(height: 24),
      const SectionHeading('Lo que capturaste'),
      if (kind == null)
        const _Note(
          'Esta versión de la aplicación no conoce este tipo de captura y '
          'no muestra sus valores. Siguen guardados en este teléfono.',
        )
      else if (proposed.isEmpty)
        const _Note('Esta captura no tiene valores que se puedan mostrar aquí.')
      else
        for (final (label, value) in proposed)
          _Value(label: label, value: value),
      ..._currentSection(center, record, current),
      const SizedBox(height: 24),
      const SectionHeading('Qué puedes hacer'),
      const SizedBox(height: 12),
      ..._actions(center, record, current, options),
    ];
  }

  List<Widget> _currentSection(
    ConflictCenter center,
    ConflictRecord record,
    ConflictCurrent? current,
  ) {
    if (record.cause.isRejection || record.stage != ConflictStage.open) {
      return const [];
    }
    if (current is ConflictCurrentNotApplicable) return const [];
    final body = <Widget>[];
    final kind = record.kind;
    if (_loadingCurrent || current == null) {
      body.add(const LoadingView(label: 'Consultando el valor vigente…'));
    } else {
      switch (current) {
        case ConflictCurrentFound():
          final base = record.operation.baseVersion;
          // Datos que la captura cambia: vigente y propuesto, juntos.
          final compared = [
            for (final field in kind?.fields ?? const <ConflictField>[])
              if (field.currentKey != null) field,
          ];
          final comparedKeys = {for (final field in compared) field.currentKey};
          body.addAll([
            // Lo propuesto está arriba, en «Lo que capturaste», con el mismo
            // nombre de campo.
            for (final field in compared)
              _Value(
                label: field.label,
                value:
                    field.format(current.values[field.currentKey]) ??
                    'Sin dato',
              ),
            // El resto de la ficha: contexto para entender el conflicto.
            for (final entry in current.values.entries)
              if (!comparedKeys.contains(entry.key))
                if (entry.value case final String raw)
                  if (conflictCurrentFieldLabel(entry.key) case final label?)
                    if (conflictCurrentValueLabel(entry.key, raw)
                        case final text when text.isNotEmpty)
                      _Value(label: label, value: text),
            _Value(
              label: 'Versión vigente del registro',
              value: base == null
                  ? '${current.version}'
                  : '${current.version} (tu captura se hizo sobre la $base)',
            ),
            if (current.updatedAt case final updated?)
              _Value(
                label: 'Última modificación',
                value: formatConflictInstant(updated),
              ),
          ]);
        case ConflictCurrentNotVisible():
          final message = conflictBlockMessage(
            ConflictBlock.currentNotVisible,
            record,
          );
          body.add(
            StatusPanel(
              kind: StatusKind.info,
              title: message.title,
              message: message.message,
            ),
          );
        case ConflictCurrentUnavailable(
          :final message,
          :final supportReference,
        ):
          body.add(
            StatusPanel(
              kind: StatusKind.warning,
              title: message.title,
              message: message.action,
              supportReference: supportReference,
              actionLabel: conflictReloadCurrentAction,
              onAction: () => unawaited(_loadCurrent(center, record)),
            ),
          );
        case ConflictCurrentNotApplicable():
          break;
      }
    }
    return [
      const SizedBox(height: 24),
      SectionHeading(
        kind?.versioned == true
            ? conflictCurrentValueTitle
            : conflictCurrentStateTitle,
      ),
      const SizedBox(height: 12),
      ...body,
    ];
  }

  List<Widget> _actions(
    ConflictCenter center,
    ConflictRecord record,
    ConflictCurrent? current,
    ConflictOptions options,
  ) {
    final result = _result;
    final widgets = <Widget>[];
    if (result != null) {
      final (kind, title, message) = _resultMessage(result, record);
      widgets.addAll([
        StatusPanel(
          kind: kind,
          title: title,
          message: message,
          liveRegion: true,
        ),
        const SizedBox(height: 16),
      ]);
    }

    if (_saving) {
      widgets.add(const LoadingView(label: 'Guardando tu captura…'));
    } else if (options.canConfirmOnCurrentVersion &&
        current is ConflictCurrentFound) {
      widgets.addAll([
        Text(
          'Revisa el valor vigente. Si tu captura sigue siendo la correcta, '
          'confírmala: se guarda como una captura nueva y la que quedó en '
          'conflicto se conserva.\n\n'
          'Si el valor vigente es el correcto, no confirmes nada: el '
          'registro no cambia y tu captura se queda guardada aquí.',
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => unawaited(_confirm(center, record, current)),
          icon: const Icon(Icons.task_alt),
          label: const Text(conflictConfirmAction),
        ),
      ]);
    } else if (options.block != ConflictBlock.currentNotLoaded &&
        // El motivo ya se explicó junto al valor vigente.
        options.block != ConflictBlock.currentUnavailable &&
        options.block != ConflictBlock.currentNotVisible &&
        (result == null || options.block != result.block)) {
      final message = conflictBlockMessage(options.block, record);
      final inDoubt = options.block == ConflictBlock.resolutionInDoubt;
      widgets.add(
        StatusPanel(
          kind: record.stage == ConflictStage.resolved
              ? StatusKind.success
              : StatusKind.info,
          title: message.title,
          message: message.message,
          actionLabel: inDoubt ? conflictRecheckAction : null,
          onAction: inDoubt ? center.refresh : null,
        ),
      );
    } else if (options.block == ConflictBlock.currentNotLoaded) {
      widgets.add(const _Note('Se está consultando el valor vigente.'));
    } else if (result == null) {
      widgets.add(
        const _Note(
          'No hay nada que confirmar por ahora. Tu captura sigue guardada '
          'en este teléfono.',
        ),
      );
    }

    final correction = record.kind?.correction;
    if (options.canCorrect && correction != null && !_saving) {
      widgets.addAll([
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => unawaited(correction(context, record)),
          icon: const Icon(Icons.edit_outlined),
          label: const Text(conflictCorrectAction),
        ),
      ]);
    }
    return widgets;
  }

  static (StatusKind, String, String) _resultMessage(
    ConflictResolution result,
    ConflictRecord record,
  ) => switch (result.status) {
    ConflictResolutionStatus.saved => (
      StatusKind.success,
      'Tu captura quedó guardada en este teléfono.',
      'Sustituye a la que estaba en conflicto y todavía no se envía al '
          'servidor. La original se conserva sin cambios.',
    ),
    ConflictResolutionStatus.savedUnverified => (
      StatusKind.warning,
      'Tu captura quedó guardada, pero no se pudo volver a leer.',
      'No la repitas. Al volver a esta pantalla aparecerá como resolución '
          'guardada.',
    ),
    ConflictResolutionStatus.alreadyAnswered => (
      StatusKind.info,
      'Este conflicto ya tenía una captura que lo sustituye.',
      'No se guardó otra.',
    ),
    ConflictResolutionStatus.inDoubt => (
      StatusKind.warning,
      'No se sabe si la captura nueva quedó guardada.',
      'No la repitas ahora. Toca «$conflictRecheckAction» para comprobarlo; '
          'nada se borró.',
    ),
    ConflictResolutionStatus.notAllowed => () {
      final message = conflictBlockMessage(
        result.block ?? ConflictBlock.unknownCause,
        record,
      );
      return (StatusKind.info, message.title, message.message);
    }(),
    ConflictResolutionStatus.noLongerInConflict => (
      StatusKind.info,
      'Esta captura ya no está en conflicto.',
      'Su estado cambió mientras la revisabas. No se guardó nada nuevo.',
    ),
    ConflictResolutionStatus.contextChanged => (
      StatusKind.info,
      'Cambió la cuenta, el rancho o el acceso.',
      'No se guardó nada.',
    ),
    ConflictResolutionStatus.storageUnavailable => (
      StatusKind.error,
      'No se pudieron leer las decisiones guardadas en este teléfono.',
      'Para no resolver dos veces el mismo conflicto, no se guardó nada. '
          'Intenta de nuevo.',
    ),
    ConflictResolutionStatus.busy => (
      StatusKind.info,
      'Ya hay una resolución de esta captura en curso.',
      'Espera a que termine.',
    ),
    ConflictResolutionStatus.failed => (
      StatusKind.error,
      'No se pudo guardar la captura nueva.',
      'Nada cambió. Intenta de nuevo.',
    ),
  };
}

/// Un dato con su nombre arriba y su valor abajo: no se corta a 360 px ni
/// con el texto al doble de tamaño.
class _Value extends StatelessWidget {
  const _Value({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(value, style: theme.textTheme.bodyLarge),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
  );
}
