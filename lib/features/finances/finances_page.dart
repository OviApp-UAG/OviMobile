import 'package:material_ui/material_ui.dart';

import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import 'finance_models.dart';
import 'finance_service.dart';

const String financeViewPermission = 'finance.view';
const String financeManagePermission = 'finance.manage';
const String financeCapturePermission = 'finance.capture';

class FinancesPage extends StatelessWidget {
  const FinancesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = SessionScope.of(context).state;
    Widget info(String title, String message) => ListView(
      padding: const EdgeInsets.all(20),
      children: [
        StatusPanel(kind: StatusKind.info, title: title, message: message),
      ],
    );
    switch (state) {
      case NoSession():
        return info(
          'Inicia sesión para consultar finanzas.',
          'Los movimientos pertenecen al rancho activo.',
        );
      case ActiveSession(activeMembership: null):
        return info(
          'No hay un rancho activo.',
          'Elige un rancho en «Cuenta y rancho».',
        );
      case ActiveSession(:final account, activeMembership: final membership?):
        final canView = membership.permissions.contains(financeViewPermission);
        final canManage =
            membership.permissions.contains(financeManagePermission) ||
            membership.permissions.contains(financeCapturePermission);
        if (!canView) {
          return info(
            'Tu vínculo no permite consultar finanzas.',
            'Los importes y movimientos están ocultos. Pide al dueño de ${membership.ranch.name} que te conceda acceso financiero.',
          );
        }
        final service = FinanceServiceScope.maybeOf(context);
        if (service == null) {
          return info(
            'Finanzas no están disponibles.',
            'No se pudo configurar el servicio del servidor.',
          );
        }
        return _FinanceView(
          key: ValueKey('${account.id}\u0000${membership.ranch.id}'),
          membership: membership,
          service: service,
          canManage: canManage,
        );
    }
  }
}

class _FinanceView extends StatefulWidget {
  const _FinanceView({
    super.key,
    required this.membership,
    required this.service,
    required this.canManage,
  });
  final RanchMembership membership;
  final FinanceService service;
  final bool canManage;
  @override
  State<_FinanceView> createState() => _FinanceViewState();
}

class _FinanceViewState extends State<_FinanceView> {
  FinanceResult? _result;
  bool _busy = false;
  ({FinanceEntryDraft draft, String operationId})? _pendingEntry;
  ({
    FinanceEntry entry,
    DateTime date,
    double amount,
    String? reference,
    String operationId,
  })?
  _pendingPayment;
  String get _ranchId => widget.membership.ranch.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
    });
    final result = await widget.service.listEntries(ranchId: _ranchId);
    if (!mounted || widget.membership.ranch.id != _ranchId) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  Future<void> _create(FinanceEntryDraft draft) async {
    _pendingEntry = (draft: draft, operationId: newOperationId());
    await _sendPendingEntry();
  }

  Future<void> _sendPendingEntry() async {
    final pending = _pendingEntry;
    if (pending == null) return;
    setState(() {
      _busy = true;
    });
    final result = await widget.service.createEntry(
      ranchId: _ranchId,
      draft: pending.draft,
      operationId: pending.operationId,
    );
    if (!mounted) return;
    if (result case FinanceSaveAccepted()) {
      _pendingEntry = null;
      await _load();
    } else if (result case FinanceSaveFailed(:final failure)) {
      setState(() {
        _busy = false;
        _result = failure;
      });
    }
  }

  Future<void> _payment(FinanceEntry entry) async {
    final result =
        await showDialog<({double amount, DateTime date, String reference})>(
          context: context,
          builder: (_) => _PaymentDialog(entry: entry),
        );
    if (result == null) return;
    _pendingPayment = (
      entry: entry,
      date: result.date,
      amount: result.amount,
      reference: result.reference,
      operationId: newOperationId(),
    );
    await _sendPendingPayment();
  }

  Future<void> _sendPendingPayment() async {
    final pending = _pendingPayment;
    if (pending == null) return;
    setState(() {
      _busy = true;
    });
    final saved = await widget.service.addPayment(
      entry: pending.entry,
      paymentDate: pending.date,
      amountMxn: pending.amount,
      reference: pending.reference,
      operationId: pending.operationId,
    );
    if (!mounted) return;
    if (saved is FinanceSaveAccepted) {
      _pendingPayment = null;
      await _load();
    }
    if (saved case FinanceSaveFailed(:final failure)) {
      setState(() {
        _result = failure;
        _busy = false;
      });
    }
  }

  Future<void> _retryPending() async {
    final operationId =
        _pendingEntry?.operationId ?? _pendingPayment?.operationId;
    if (operationId == null) return;
    setState(() => _busy = true);
    final lookup = await widget.service.lookup(operationId);
    if (!mounted) return;
    switch (lookup) {
      case ReceiptFound():
        _pendingEntry = null;
        _pendingPayment = null;
        await _load();
      case ReceiptAbsent():
        if (_pendingEntry != null) {
          await _sendPendingEntry();
        } else {
          await _sendPendingPayment();
        }
      case ReceiptLookupFailed(:final message, :final supportReference):
        setState(() {
          _busy = false;
          _result = FinanceFailed(
            message: message,
            supportReference: supportReference,
          );
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Re-check permissions on every build and scope state to ranch ID. A
    // permission or ranch switch never renders the previous ranch's data.
    if (!widget.membership.permissions.contains(financeViewPermission)) {
      return const Center(
        child: Text('El acceso financiero ya no está disponible.'),
      );
    }
    final entries = _result is FinanceLoaded
        ? (_result! as FinanceLoaded).entries
        : const <FinanceEntry>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        Text(
          'Finanzas · ${widget.membership.ranch.name}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        const Text('Importes en MXN. El saldo de caja no es utilidad neta.'),
        if (widget.canManage) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    final draft = await Navigator.of(context)
                        .push<FinanceEntryDraft>(
                          MaterialPageRoute(builder: (_) => const _EntryForm()),
                        );
                    if (draft != null) await _create(draft);
                  },
            icon: const Icon(Icons.add),
            label: const Text('Registrar cobro, pago o compromiso'),
          ),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_pendingEntry != null || _pendingPayment != null)
          StatusPanel(
            kind: StatusKind.warning,
            title: 'El último envío no tiene un resultado confirmado.',
            message:
                'Se conservaron los datos. Al reintentar se consulta primero '
                'el acuse y se usa la misma identidad de operación.',
            actionLabel: 'Consultar y reintentar',
            actionIcon: Icons.refresh,
            onAction: _busy ? null : _retryPending,
          ),
        if (_result case FinanceFailed(
          :final message,
          :final supportReference,
        )) ...[
          const SizedBox(height: 16),
          StatusPanel(
            kind: StatusKind.error,
            title: message.title,
            message: message.action,
          ),
          if (supportReference != null)
            Text('Referencia de soporte: $supportReference'),
          TextButton(onPressed: _load, child: const Text('Reintentar')),
        ],
        if (_result is FinanceLoaded && entries.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 28),
            child: Text('No hay movimientos financieros en este rancho.'),
          ),
        for (final entry in entries)
          if (entry.ranchId == _ranchId) _entryCard(entry),
      ],
    );
  }

  Widget _entryCard(FinanceEntry entry) {
    final category =
        FinanceCategory.parse(entry.categoryCode, entry.type)?.label ??
        'Categoría financiera';
    final isIncome = entry.type == FinanceType.income;
    final action = isIncome ? 'Confirmar cobro' : 'Confirmar pago';
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.description,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  label: Text(
                    entry.isProposal ? 'Propuesta de venta' : entry.statusLabel,
                  ),
                ),
              ],
            ),
            Text('$category · ${isIncome ? 'Ingreso' : 'Egreso'}'),
            Text(
              'Hecho: ${_date(entry.eventDate)} · ${_money(entry.amountMxn)} MXN',
            ),
            if (entry.paymentDate != null)
              Text(
                '${isIncome ? 'Cobro' : 'Pago'}: ${_date(entry.paymentDate!)}',
              ),
            if (entry.reference?.isNotEmpty == true)
              Text('Referencia: ${entry.reference}'),
            if (entry.paymentState == FinancePaymentState.pending) ...[
              Text('Pendiente: ${_money(entry.outstandingAmountMxn)} MXN'),
              if (widget.canManage)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _busy ? null : () => _payment(entry),
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(entry.isProposal ? action : 'Registrar abono'),
                  ),
                ),
            ] else
              Text(
                isIncome ? 'Cobrado en su totalidad' : 'Pagado en su totalidad',
              ),
          ],
        ),
      ),
    );
  }
}

class _EntryForm extends StatefulWidget {
  const _EntryForm();
  @override
  State<_EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<_EntryForm> {
  final _description = TextEditingController();
  final _amount = TextEditingController();
  final _eventDate = TextEditingController(text: _today());
  final _paymentDate = TextEditingController();
  final _reference = TextEditingController();
  FinanceType _type = FinanceType.income;
  FinanceCategory? _category;
  bool _paid = false;
  String? _error;
  static String _today() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  List<FinanceCategory> get _categories =>
      FinanceCategory.values.where((e) => e.type == _type).toList();

  void _save() {
    final date = DateTime.tryParse(_eventDate.text.trim());
    final payment = _paid ? DateTime.tryParse(_paymentDate.text.trim()) : null;
    final amountText = _amount.text.trim().replaceAll(',', '.');
    final amount = double.tryParse(amountText);
    if (date == null || amount == null || _category == null) {
      setState(
        () => _error = 'Completa categoría, fecha del hecho e importe válido.',
      );
      return;
    }
    final draft = FinanceEntryDraft(
      type: _type,
      category: _category!,
      description: _description.text,
      eventDate: date,
      amountMxn: amount,
      status: _paid ? FinancePaymentState.paid : FinancePaymentState.pending,
      paymentDate: payment,
      reference: _reference.text,
    );
    final validation = draft.validate();
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    Navigator.of(context).pop(draft);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Nuevo movimiento')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        SegmentedButton<FinanceType>(
          segments: const [
            ButtonSegment(value: FinanceType.income, label: Text('Ingreso')),
            ButtonSegment(value: FinanceType.expense, label: Text('Egreso')),
          ],
          selected: {_type},
          onSelectionChanged: (v) => setState(() {
            _type = v.first;
            _category = null;
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<FinanceCategory>(
          initialValue: _category,
          decoration: const InputDecoration(labelText: 'Categoría'),
          items: [
            for (final c in _categories)
              DropdownMenuItem(value: c, child: Text(c.label)),
          ],
          onChanged: (v) => setState(() => _category = v),
        ),
        TextField(
          controller: _description,
          decoration: const InputDecoration(labelText: 'Descripción'),
        ),
        TextField(
          controller: _eventDate,
          decoration: const InputDecoration(
            labelText: 'Fecha del hecho (AAAA-MM-DD)',
          ),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Importe (MXN)'),
        ),
        TextField(
          controller: _reference,
          decoration: const InputDecoration(
            labelText: 'Referencia o contraparte (opcional)',
          ),
        ),
        SwitchListTile(
          title: const Text('Ya se cobró / pagó'),
          value: _paid,
          onChanged: (v) => setState(() => _paid = v),
        ),
        if (_paid)
          TextField(
            controller: _paymentDate,
            decoration: const InputDecoration(
              labelText: 'Fecha real de cobro/pago (AAAA-MM-DD)',
            ),
          ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _save, child: const Text('Revisar y guardar')),
      ],
    ),
  );
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.entry});
  final FinanceEntry entry;
  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  final _amount = TextEditingController();
  final _date = TextEditingController(text: _EntryFormState._today());
  final _reference = TextEditingController();
  String? _error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.entry.isProposal ? 'Confirmar cobro de venta' : 'Registrar abono',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Saldo pendiente: ${_money(widget.entry.outstandingAmountMxn)} MXN',
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Importe recibido/pagado (MXN)',
          ),
        ),
        TextField(
          controller: _date,
          decoration: const InputDecoration(
            labelText: 'Fecha real de pago (AAAA-MM-DD)',
          ),
        ),
        TextField(
          controller: _reference,
          decoration: const InputDecoration(
            labelText: 'Referencia/comprobante (opcional)',
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final amount = double.tryParse(
            _amount.text.trim().replaceAll(',', '.'),
          );
          final date = DateTime.tryParse(_date.text.trim());
          if (amount == null ||
              !amount.isFinite ||
              amount <= 0 ||
              date == null ||
              amount > widget.entry.outstandingAmountMxn + 0.000001 ||
              (amount * 100 - (amount * 100).round()).abs() > 0.000001) {
            setState(
              () => _error =
                  'Indica un importe válido hasta el saldo y una fecha real.',
            );
            return;
          }
          Navigator.pop(context, (
            amount: amount,
            date: date,
            reference: _reference.text,
          ));
        },
        child: const Text('Confirmar pago'),
      ),
    ],
  );
}

String _date(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String _money(double value) => value.toStringAsFixed(2);
