import 'package:material_ui/material_ui.dart';

import '../ui/field_action_bar.dart';
import '../ui/status_views.dart';
import 'identifiers.dart';

/// Identificadores de un animal y solicitudes de alta, rectificación o
/// reposición (MOB-011).
class IdentifiersPage extends StatefulWidget {
  const IdentifiersPage({
    super.key,
    required this.folio,
    required this.service,
    this.isOwner = false,
  });

  final String folio;
  final IdentifierService service;

  /// Solo el dueño solicita cambios.
  final bool isOwner;

  @override
  State<IdentifiersPage> createState() => _IdentifiersPageState();
}

class _IdentifiersPageState extends State<IdentifiersPage> {
  IdentifiersSnapshot? _snapshot;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final snapshot = await widget.service.load();
    if (mounted) {
      setState(() {
        _snapshot = snapshot;
        _loaded = true;
      });
    }
  }

  Future<void> _open(IdentifierType type, RequestAction action) async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => IdentifierRequestPage(
          service: widget.service,
          type: type,
          action: action,
        ),
      ),
    );
    if (created == true) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Solicitud enviada. Aparece como «En trámite».'),
        ),
      );
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(title: const Text('Identificación')),
      body: !_loaded
          ? const LoadingView(label: 'Cargando identificadores…')
          : snapshot == null
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                StatusPanel(
                  kind: StatusKind.error,
                  title: 'No se pudo cargar.',
                  message: 'Revisa tu conexión e intenta de nuevo.',
                  actionLabel: 'Reintentar',
                  actionIcon: Icons.refresh,
                  onAction: _load,
                ),
              ],
            )
          : _buildList(snapshot),
    );
  }

  Widget _buildList(IdentifiersSnapshot s) {
    final active = {
      for (final i in s.identifiers)
        if (!i.retired) i.type: i,
    };
    final pending = s.requests.where((r) => r.status == RequestStatus.pending);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SectionHeading('Folio ${widget.folio}', large: true),
        if (!widget.isOwner) ...[
          const SizedBox(height: 8),
          const Text('Solo el dueño puede solicitar cambios.'),
        ],
        const SizedBox(height: 16),
        const SectionHeading('Aretes y otros registros'),
        const SizedBox(height: 8),
        for (final type in IdentifierType.values)
          _TypeTile(
            type: type,
            current: active[type],
            pending: pending.where((r) => r.type == type).toList(),
            onAction: widget.isOwner ? (a) => _open(type, a) : null,
          ),
        if (s.identifiers.any((i) => i.retired)) ...[
          const SizedBox(height: 16),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Identificaciones retiradas'),
            children: [
              for (final i in s.identifiers.where((i) => i.retired))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history),
                  title: Text('${i.type.label}: ${i.value}'),
                  subtitle: Text(i.retiredReason ?? 'Sin motivo registrado'),
                ),
            ],
          ),
        ],
        if (s.requests.any((r) => r.status == RequestStatus.rejected))
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Solicitudes rechazadas'),
            children: [
              for (final r in s.requests.where(
                (r) => r.status == RequestStatus.rejected,
              ))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${r.action.label}: ${r.type.label} ${r.newValue}',
                  ),
                  subtitle: Text(r.resolution ?? 'Sin motivo registrado'),
                ),
            ],
          ),
        const ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text('Alcance de los trámites'),
          children: [
            Text(
              'OviApp registra el trámite. No expide identificación oficial ni '
              'permisos de movilización.',
            ),
          ],
        ),
      ],
    );
  }
}

class _TypeTile extends StatelessWidget {
  const _TypeTile({
    required this.type,
    required this.current,
    required this.pending,
    required this.onAction,
  });

  final IdentifierType type;
  final AnimalIdentifier? current;
  final List<IdentifierRequest> pending;
  final void Function(RequestAction action)? onAction;

  @override
  Widget build(BuildContext context) {
    final lines = [
      if (current != null)
        '${current!.value}${current!.issuer == null ? '' : ' · ${current!.issuer}'}'
      else
        'Sin registrar',
      for (final r in pending)
        'En trámite · ${r.action.label}: ${r.newValue} · ${r.reason}',
    ];
    final actions = current == null
        ? [RequestAction.add]
        : [RequestAction.rectify, RequestAction.replace];
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(type.label, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(lines.first, style: Theme.of(context).textTheme.bodyLarge),
            if (pending.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                lines.skip(1).join('\n'),
                style: TextStyle(color: colors.tertiary),
              ),
            ],
            if (onAction != null && pending.isEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final a in actions)
                    TextButton(
                      onPressed: () => onAction!(a),
                      child: Text(
                        a == RequestAction.add
                            ? 'Agregar'
                            : a == RequestAction.rectify
                            ? 'Corregir error'
                            : 'Reponer (pérdida o daño)',
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Formulario de la solicitud.
class IdentifierRequestPage extends StatefulWidget {
  const IdentifierRequestPage({
    super.key,
    required this.service,
    required this.type,
    required this.action,
  });

  final IdentifierService service;
  final IdentifierType type;
  final RequestAction action;

  @override
  State<IdentifierRequestPage> createState() => _IdentifierRequestPageState();
}

class _IdentifierRequestPageState extends State<IdentifierRequestPage> {
  final _value = TextEditingController();
  final _issuer = TextEditingController();
  final _reason = TextEditingController();
  final _noEvidence = TextEditingController();
  Map<String, String> _errors = const {};
  bool _sending = false;

  @override
  void dispose() {
    for (final c in [_value, _issuer, _reason, _noEvidence]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final draft = IdentifierRequestDraft(
      type: widget.type,
      action: widget.action,
      newValue: _value.text,
      reason: _reason.text,
      issuer: _issuer.text,
      noEvidenceReason: _noEvidence.text,
    );
    final errors = validateRequest(draft);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _sending = true);
    final result = await widget.service.submit(draft);
    if (!mounted) return;
    setState(() => _sending = false);
    final message = switch (result) {
      RequestCreated() => null,
      IdentifierOccupied() =>
        'Ese número ya está registrado en otro animal. La identidad de este '
            'animal no cambia; revisa el número.',
      RequestOffline() => 'Sin conexión. Las solicitudes se envían en línea; tus datos siguen aquí.',
      RequestForbidden() => 'Solo el dueño puede hacer esta solicitud.',
    };
    if (message == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _errors = {..._errors, 'general': message});
    }
  }

  Widget _field(
    TextEditingController c,
    String label,
    String key, {
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        errorText: _errors[key],
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.type;
    return Scaffold(
      appBar: AppBar(title: Text(widget.action.label)),
      bottomNavigationBar: FieldActionBar(
        child: FilledButton(
          onPressed: _sending ? null : _submit,
          child: Text(_sending ? 'Enviando…' : 'Enviar solicitud'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionHeading(t.label, large: true),
          const SizedBox(height: 12),
          if (widget.action != RequestAction.add) ...[
            const Text(
              'El número anterior no se borra: queda como retirado, con fecha '
              'y motivo, ligado al mismo animal.',
            ),
            const SizedBox(height: 12),
          ],
          if (_errors['general'] != null) ...[
            StatusPanel(
              kind: StatusKind.warning,
              title: 'No se envió la solicitud.',
              message: _errors['general']!,
            ),
            const SizedBox(height: 12),
          ],
          _field(
            _value,
            widget.action == RequestAction.add
                ? 'Número o código'
                : 'Número nuevo',
            'valor_nuevo',
            helper: 'Se guarda tal cual, con ceros al inicio.',
          ),
          if (t.issuerRequired || t == IdentifierType.tag)
            _field(
              _issuer,
              t.issuerRequired ? 'Emisor' : 'Emisor (opcional)',
              'emisor',
            ),
          _field(_reason, 'Motivo', 'motivo'),
          if (t.official)
            _field(
              _noEvidence,
              'Si no tienes evidencia, explica por qué',
              'sin_evidencia_motivo',
            ),
          Text(
            t.official
                ? 'Lo revisa un técnico competente antes de aplicarse.'
                : 'Lo confirma el dueño autorizado.',
          ),
        ],
      ),
    );
  }
}
