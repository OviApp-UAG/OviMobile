import 'package:material_ui/material_ui.dart';

import 'api_correction_service.dart';
import 'correction_models.dart';

const _lostScope = Center(child: Text('El contexto autorizado cambió.'));

class CorrectionRequestsPage extends StatefulWidget {
  const CorrectionRequestsPage({super.key, required this.service});
  final ApiCorrectionService service;

  @override
  State<CorrectionRequestsPage> createState() => _CorrectionRequestsPageState();
}

class _CorrectionRequestsPageState extends State<CorrectionRequestsPage> {
  late final _service = widget.service;
  late Future<CorrectionPage> _page;
  int _pageNumber = 1;
  bool _opening = false;
  bool _replaced = false;
  bool _isOpen() => mounted && !_replaced;

  @override
  void initState() {
    super.initState();
    _page = _service.list(isOpen: _isOpen);
  }

  @override
  void didUpdateWidget(covariant CorrectionRequestsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.service != _service) _replaced = true;
  }

  void _load(int page) => setState(() {
    _pageNumber = page;
    _page = _service.list(page: page, isOpen: _isOpen);
  });

  Future<void> _open(CorrectionRequest request) async {
    if (_opening || !_isOpen() || !_service.scope.isCurrent) return;
    _opening = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              CorrectionDetailPage(service: _service, id: request.id),
        ),
      );
    } finally {
      _opening = false;
      if (_isOpen() && _service.scope.isCurrent) _load(1);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Solicitudes de corrección')),
    body: ListenableBuilder(
      listenable: _service.scope,
      builder: (context, _) => !_isOpen() || !_service.scope.isCurrent
          ? _lostScope
          : FutureBuilder<CorrectionPage>(
              future: _page,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final page = snapshot.data;
                if (page == null) {
                  return _ReadFailure(
                    error: snapshot.error,
                    reload: () => _load(_pageNumber),
                  );
                }
                return ListView(
                  children: [
                    if (page.requests.isEmpty)
                      const ListTile(
                        title: Text('No hay solicitudes de corrección.'),
                      ),
                    for (final request in page.requests)
                      ListTile(
                        title: Text(request.status.label),
                        subtitle: Text(request.reason),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _open(request),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          if (page.pagination.hasPrevious)
                            OutlinedButton(
                              onPressed: () => _load(_pageNumber - 1),
                              child: const Text('Anterior'),
                            ),
                          Text(
                            'Página $_pageNumber de ${page.pagination.totalPages}',
                          ),
                          if (page.pagination.hasNext)
                            OutlinedButton(
                              onPressed: () => _load(_pageNumber + 1),
                              child: const Text('Siguiente'),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    ),
  );
}

class CorrectionDetailPage extends StatefulWidget {
  const CorrectionDetailPage({
    super.key,
    required this.service,
    required this.id,
  });
  final ApiCorrectionService service;
  final String id;

  @override
  State<CorrectionDetailPage> createState() => _CorrectionDetailPageState();
}

class _CorrectionDetailPageState extends State<CorrectionDetailPage> {
  late final _service = widget.service;
  late final _id = widget.id;
  late final _write = _service.cancellationFor(_id);
  late Future<CorrectionRequest> _detail;
  bool _asking = false;
  bool _replaced = false;
  bool _isOpen() => mounted && !_replaced;

  @override
  void initState() {
    super.initState();
    _detail = _service.detail(_id, isOpen: _isOpen);
    _write.addListener(_onWrite);
  }

  @override
  void didUpdateWidget(covariant CorrectionDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_replaced && (widget.service != _service || widget.id != _id)) {
      _replaced = true;
    }
  }

  void _reload() {
    final detail = _service.detail(_id, isOpen: _isOpen);
    setState(() {
      _detail = detail;
    });
  }

  void _onWrite() {
    if (_isOpen() &&
        _service.scope.isCurrent &&
        (_write.state == CorrectionWriteState.confirmed ||
            _write.state == CorrectionWriteState.failed)) {
      _reload();
    }
  }

  Future<void> _cancel(CorrectionRequest request) async {
    if (_asking ||
        _write.locked ||
        !_isOpen() ||
        !_service.permitsCancellation(request)) {
      return;
    }
    _asking = true;
    String? reason;
    try {
      reason = await showDialog<String>(
        context: context,
        builder: (_) => _CancelDialog(
          scope: _service.scope,
          isOpen: _isOpen,
          changes: _write,
        ),
      );
    } finally {
      _asking = false;
    }
    if (reason == null ||
        !_isOpen() ||
        !_service.permitsCancellation(request)) {
      return;
    }
    await _write.start(_service.cancel(request, reason));
  }

  @override
  void dispose() {
    _write.removeListener(_onWrite);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Solicitud de corrección')),
    body: ListenableBuilder(
      listenable: Listenable.merge([_service.scope, _write]),
      builder: (context, _) {
        if (!_isOpen() || !_service.scope.isCurrent) return _lostScope;
        return CorrectionExitGuard(
          hasUnsettledWrite: _write.locked,
          child: Column(
            children: [
              CorrectionWriteFeedback(
                controller: _write,
                confirmation: 'Cancelación confirmada.',
              ),
              Expanded(
                child: FutureBuilder<CorrectionRequest>(
                  future: _detail,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final request = snapshot.data;
                    if (request == null) {
                      return _ReadFailure(
                        error: snapshot.error,
                        reload: _reload,
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Text(
                          request.status.label,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        ListTile(
                          title: const Text('Motivo'),
                          subtitle: Text(request.reason),
                        ),
                        ListTile(
                          title: const Text('Versión objetivo del parto'),
                          subtitle: Text('${request.targetBirthVersion}'),
                        ),
                        ListTile(
                          title: const Text('Versión actual del parto'),
                          subtitle: Text('${request.currentBirthVersion}'),
                        ),
                        ListTile(
                          title: const Text('Versión de la solicitud'),
                          subtitle: Text('${request.requestVersion}'),
                        ),
                        Text(
                          'Campos propuestos',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        for (final change in request.changes)
                          ListTile(
                            title: Text(correctionFields[change.field]!),
                            subtitle: Text(_changeText(change)),
                          ),
                        if (request.evidenceIds.isNotEmpty)
                          ListTile(
                            title: const Text('Evidencia del expediente'),
                            subtitle: Text(
                              request.evidenceIds.length == 1
                                  ? '1 archivo adjunto'
                                  : '${request.evidenceIds.length} archivos adjuntos',
                            ),
                          ),
                        if (request.noEvidenceReason case final reason?)
                          ListTile(
                            title: const Text('Justificación sin evidencia'),
                            subtitle: Text(reason),
                          ),
                        if (_service.permitsCancellation(request))
                          OutlinedButton(
                            onPressed: _write.locked || _write.confirmed
                                ? null
                                : () => _cancel(request),
                            child: const Text('Cancelar solicitud'),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

String _changeText(BirthChange change) {
  final value = change.value;
  return switch ((change.field, value)) {
    ('gestacion_id', null) => 'Retirar vínculo con la gestación',
    ('gestacion_id', _) => 'Cambiar la gestación vinculada',
    ('evidence_replace', _) => 'Reemplazar un archivo del expediente',
    ('crias', List<Object?> children) => [
      for (final child in children.whereType<Map<String, Object?>>())
        _offspringChangeText(child),
    ].join('\n'),
    ('anular_crias', List<Object?> children) =>
      children.length == 1 ? '1 cría' : '${children.length} crías',
    ('fecha_efectiva' || 'hora_efectiva', final String date) => date,
    _ => 'Sin valor',
  };
}

String _offspringChangeText(Map<String, Object?> child) {
  final sex = switch (child['sexo']) {
    'FEMALE' => 'Hembra',
    'MALE' => 'Macho',
    'UNDETERMINED' => 'Sexo sin determinar',
    _ => null,
  };
  final condition = switch (child['condicion_nacimiento']) {
    'LIVE' => 'Nació viva',
    'STILLBORN' => 'Nació sin vida',
    _ => null,
  };
  return [
    ?sex,
    ?condition,
    if (child['peso_nacimiento_kg'] case final num weight) '$weight kg',
    if (child.containsKey('raza_codigo')) 'Cambio de raza',
    if (child.containsKey('color_codigo')) 'Cambio de color',
    if (child.containsKey('padre')) 'Cambio de padre',
  ].join(' · ');
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog({
    required this.scope,
    required this.isOpen,
    required this.changes,
  });

  final CorrectionScope scope;
  final bool Function() isOpen;
  final Listenable changes;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _submitted = false;
  bool get _isCurrent => widget.scope.isCurrent && widget.isOpen();

  @override
  void initState() {
    super.initState();
    widget.scope.addListener(_clear);
    widget.changes.addListener(_clear);
  }

  void _clear() {
    if (!_isCurrent) _reason.clear();
  }

  @override
  void dispose() {
    widget.scope.removeListener(_clear);
    widget.changes.removeListener(_clear);
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.scope, widget.changes]),
    builder: (context, _) => AlertDialog(
      title: const Text('Cancelar solicitud'),
      content: _isCurrent
          ? Form(
              key: _form,
              child: TextFormField(
                controller: _reason,
                decoration: const InputDecoration(
                  labelText: 'Motivo de cancelación',
                ),
                maxLines: 3,
                validator: (value) => validCorrectionReason(value ?? '')
                    ? null
                    : 'Escribe entre 10 y 1,000 caracteres.',
              ),
            )
          : const Text('El contexto autorizado cambió.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
        if (_isCurrent)
          FilledButton(
            onPressed: () {
              if (!_submitted && _isCurrent && _form.currentState!.validate()) {
                _submitted = true;
                Navigator.of(context).pop(_reason.text.trim());
              }
            },
            child: const Text('Confirmar cancelación'),
          ),
      ],
    ),
  );
}

class _ReadFailure extends StatelessWidget {
  const _ReadFailure({required this.error, required this.reload});
  final Object? error;
  final VoidCallback reload;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(switch (error) {
        CorrectionFailure(:final message) => message,
        _ => 'No se pudo consultar la solicitud.',
      }),
      OutlinedButton(
        onPressed: reload,
        child: const Text('Volver a consultar'),
      ),
    ],
  );
}

class CorrectionExitGuard extends StatefulWidget {
  const CorrectionExitGuard({
    super.key,
    required this.hasUnsettledWrite,
    required this.child,
  });

  final bool hasUnsettledWrite;
  final Widget child;

  @override
  State<CorrectionExitGuard> createState() => _CorrectionExitGuardState();
}

class _CorrectionExitGuardState extends State<CorrectionExitGuard> {
  bool _asking = false;

  Future<void> _onPop(bool didPop, Object? _) async {
    if (didPop || _asking || !widget.hasUnsettledWrite) return;
    final route = ModalRoute.of(context);
    _asking = true;
    try {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('¿Salir con un envío por verificar?'),
          content: const Text(
            'Puedes consultar el resultado al volver durante esta sesión. '
            'Si cierras la aplicación se perderá esta referencia.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Seguir aquí'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Salir'),
            ),
          ],
        ),
      );
      if (mounted && leave == true && route?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !widget.hasUnsettledWrite,
    onPopInvokedWithResult: _onPop,
    child: widget.child,
  );
}

class CorrectionWriteFeedback extends StatelessWidget {
  const CorrectionWriteFeedback({
    super.key,
    required this.controller,
    required this.confirmation,
  });

  final CorrectionWriteController controller;
  final String confirmation;

  @override
  Widget build(BuildContext context) {
    if (controller.state == CorrectionWriteState.busy) {
      return const LinearProgressIndicator();
    }
    final message = switch (controller.state) {
      CorrectionWriteState.confirmed => confirmation,
      CorrectionWriteState.confirmedUnidentified =>
        'OviAPI confirmó el trámite. Su solicitud aún no se puede identificar.',
      _ => controller.message,
    };
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Text(message),
          if (controller.state == CorrectionWriteState.uncertain)
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: controller.consultReceipt,
                  child: const Text('Consultar acuse'),
                ),
                if (controller.mayRetry)
                  OutlinedButton(
                    onPressed: controller.retry,
                    child: const Text('Reenviar el mismo intento'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
