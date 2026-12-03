import 'package:material_ui/material_ui.dart';

import '../../ui/status_views.dart';
import 'birth_draft.dart';

class OffspringForm extends StatefulWidget {
  const OffspringForm({
    super.key,
    required this.draft,
    required this.child,
    required this.breeds,
    required this.colors,
    this.onChanged,
  });

  final BirthDraft draft;
  final OffspringDraft child;
  final Map<String, String> breeds;
  final Map<String, String> colors;
  final VoidCallback? onChanged;

  @override
  State<OffspringForm> createState() => _OffspringFormState();
}

class _OffspringFormState extends State<OffspringForm> {
  late final _folio = TextEditingController(text: widget.child.folio);

  @override
  void dispose() {
    _folio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    final pregnancy = widget.draft.pregnancy;
    final fields = <Widget>[
        const SectionHeading('Identificación'),
        DropdownButtonFormField<BirthCondition>(
          initialValue: child.condition,
          isExpanded: true,
          itemHeight: null,
          decoration: const InputDecoration(
            labelText: 'Condición al nacimiento',
          ),
          items: const [
            DropdownMenuItem(value: BirthCondition.live, child: Text('Viva')),
            DropdownMenuItem(
              value: BirthCondition.stillborn,
              child: Text('Nació sin vida'),
            ),
          ],
          onChanged: (value) => _update(() => child.condition = value),
        ),
        TextFormField(
          controller: _folio,
          decoration: InputDecoration(
            labelText: child.folioKind == FolioKind.auxiliary
                ? 'Folio auxiliar'
                : 'Folio de la cría',
          ),
          onChanged: (value) => _update(() => child.folio = value),
        ),
        if (child.condition == BirthCondition.stillborn &&
            child.folioKind == FolioKind.ordinary)
          TextButton(
            onPressed: child.trimmedFolio.isEmpty
                ? () => _update(() {
                    child.proposeAuxiliaryFolio();
                    _folio.text = child.folio;
                  })
                : null,
            child: const Text('Proponer folio auxiliar'),
          ),
        if (child.folioKind == FolioKind.auxiliary) ...[
          TextButton(
            onPressed: () => _update(() {
              child.useOrdinaryFolio();
              _folio.clear();
            }),
            child: const Text('Usar folio de manejo'),
          ),
          if (child.condition == BirthCondition.stillborn)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Confirmo el folio auxiliar'),
              value: child.auxiliaryConfirmed,
              onChanged: child.trimmedFolio.isEmpty
                  ? null
                  : (value) =>
                        _update(() => child.confirmAuxiliaryFolio(value!)),
            ),
        ],
        DropdownButtonFormField<OffspringSex>(
          initialValue: child.sex,
          isExpanded: true,
          itemHeight: null,
          decoration: const InputDecoration(labelText: 'Sexo'),
          items: const [
            DropdownMenuItem(value: OffspringSex.male, child: Text('Macho')),
            DropdownMenuItem(value: OffspringSex.female, child: Text('Hembra')),
            DropdownMenuItem(
              value: OffspringSex.undetermined,
              child: Text('Indeterminado'),
            ),
          ],
          onChanged: (value) => _update(() => child.sex = value),
        ),
        _catalog(
          'Raza',
          widget.breeds,
          child.breed,
          (value) => child.breed = value,
        ),
        _catalog(
          'Color',
          widget.colors,
          child.color,
          (value) => child.color = value,
        ),
        TextFormField(
          key: const ValueKey('birth-weight'),
          initialValue: child.weight,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Peso al nacer',
            suffixText: 'kg',
          ),
          onChanged: (value) => _update(() => child.weight = value),
        ),
        if (child.sex == OffspringSex.undetermined)
          TextFormField(
            key: const ValueKey('undetermined-sex-reason'),
            initialValue: child.undeterminedSexReason,
            decoration: const InputDecoration(
              labelText: 'Motivo del sexo indeterminado',
            ),
            onChanged: (value) =>
                _update(() => child.undeterminedSexReason = value),
          ),
        if (child.weight.trim().isEmpty)
          TextFormField(
            key: const ValueKey('missing-weight-reason'),
            initialValue: child.missingWeightReason,
            decoration: const InputDecoration(
              labelText: 'Por qué no se pudo pesar',
            ),
            onChanged: (value) =>
                _update(() => child.missingWeightReason = value),
          ),
        const Divider(height: 1),
        const SectionHeading('Padre de la cría'),
        DropdownButtonFormField<PaternityType>(
          initialValue: child.paternity,
          isExpanded: true,
          itemHeight: null,
          decoration: const InputDecoration(
            labelText: '¿Qué se sabe del padre?',
          ),
          items: [
            if (pregnancy?.fatherId != null &&
                !widget.draft.suggestionIsPresumed)
              const DropdownMenuItem(
                value: PaternityType.internal,
                child: Text('Padre de la gestación'),
              ),
            if (pregnancy?.fatherId != null)
              const DropdownMenuItem(
                value: PaternityType.presumed,
                child: Text('Padre probable'),
              ),
            const DropdownMenuItem(
              value: PaternityType.unknown,
              child: Text('Se desconoce'),
            ),
          ],
          onChanged: (value) => _update(() => child.paternity = value!),
        ),
        if (child.paternity == PaternityType.unknown)
          TextFormField(
            key: const ValueKey('unknown-father-reason'),
            initialValue: child.unknownReason,
            decoration: const InputDecoration(
              labelText: 'Motivo de filiación desconocida',
            ),
            onChanged: (value) => _update(() => child.unknownReason = value),
          ),
        if (child.paternity == PaternityType.internal)
          Text(
            'Padre de la gestación: '
            '${pregnancy?.fatherLabel ?? 'Sin referencia visible'}',
          ),
        if (child.paternity == PaternityType.presumed)
          Text(
            'Padre probable: ${pregnancy?.fatherLabel ?? 'Sin referencia visible'}',
          ),
        Text('Por completar: ${child.missing.join(', ')}'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final field in fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: field,
          ),
      ],
    );
  }

  void _update(VoidCallback change) {
    setState(change);
    widget.onChanged?.call();
  }

  Widget _catalog(
    String label,
    Map<String, String> options,
    String? selected,
    ValueChanged<String?> update,
  ) => DropdownButtonFormField<String>(
    initialValue: selected,
    isExpanded: true,
    itemHeight: null,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final option in options.entries)
        DropdownMenuItem(value: option.key, child: Text(option.value)),
    ],
    onChanged: (value) => _update(() => update(value)),
  );
}
