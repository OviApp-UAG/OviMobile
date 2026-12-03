import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart' show ApiReceiptStatus;
import '../../api/connection_status.dart';
import '../../api/operation_id.dart';
import '../../api/operation_receipts.dart';
import '../../auth/membership_refresh_scope.dart';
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
          accountId: account.id,
          membership: membership,
          service: service,
          canManage: canManage,
          canPrepare:
              membership.profile == 'WORKER' &&
              membership.permissions.contains(financeCapturePermission),
          canClose:
              membership.profile == 'OWNER' &&
              membership.permissions.contains('finance.close'),
        );
    }
  }
}

typedef _EntryIntent = ({FinanceEntryDraft draft, String operationId});
typedef _PaymentIntent = ({
  FinanceEntry entry,
  DateTime date,
  double amount,
  String operationId,
});

class _PendingFinanceSaves {
  _EntryIntent? entry;
  _PaymentIntent? payment;
}

final _pendingSavesByService =
    Expando<Map<(String, String), _PendingFinanceSaves>>();

class _FinanceView extends StatefulWidget {
  const _FinanceView({
    super.key,
    required this.accountId,
    required this.membership,
    required this.service,
    required this.canManage,
    required this.canPrepare,
    required this.canClose,
  });
  final String accountId;
  final RanchMembership membership;
  final FinanceService service;
  final bool canManage;
  final bool canPrepare;
  final bool canClose;
  @override
  State<_FinanceView> createState() => _FinanceViewState();
}

class _FinanceViewState extends State<_FinanceView> {
  FinanceResult? _result;
  FinanceResult? _cash;
  FinanceFailed? _saveFailure;
  List<FinancePeriod> _periods = const [];
  String? _selectedPeriodId;
  FinancePeriod? get _selectedPeriod =>
      _periods.where((period) => period.id == _selectedPeriodId).firstOrNull;
  FinanceOperationResult? _budget;
  FeedBudgetQuery? _budgetQuery;
  String? _operationNotice;
  bool _busy = false;
  late final _PendingFinanceSaves _pending;
  String get _ranchId => widget.membership.ranch.id;
  bool get _hasPendingSave =>
      _pending.entry != null || _pending.payment != null;

  @override
  void initState() {
    super.initState();
    final pendingByScope = _pendingSavesByService[widget.service] ??= {};
    _pending = pendingByScope.putIfAbsent((
      widget.accountId,
      _ranchId,
    ), _PendingFinanceSaves.new);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
    });
    final results = await Future.wait([
      widget.service.listEntries(ranchId: _ranchId),
      widget.service.periods(ranchId: _ranchId),
    ]);
    final result = results[0] as FinanceResult;
    final periods = (results[1] as List<FinancePeriod>).toList()
      ..sort((a, b) => b.period.compareTo(a.period));
    if (!mounted || widget.membership.ranch.id != _ranchId) return;
    setState(() {
      _busy = false;
      _result = result;
      _periods = periods;
      _selectedPeriodId = _selectedPeriod?.id ?? periods.firstOrNull?.id;
    });
    await _loadCashReport();
  }

  (String, String) get _cashDates {
    final period = _selectedPeriod?.period;
    final parts = period?.split('-') ?? const <String>[];
    final year = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final month = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (year == null || month == null || month < 1 || month > 12) {
      final now = DateTime.now();
      final current =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
      return (
        '$current-01',
        '$current-${DateTime(now.year, now.month + 1, 0).day.toString().padLeft(2, '0')}',
      );
    }
    final start =
        '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';
    final lastDay = DateTime(year, month + 1, 0).day;
    return ('$start-01', '$start-${lastDay.toString().padLeft(2, '0')}');
  }

  Future<void> _loadCashReport() async {
    final (from, to) = _cashDates;
    final report = await widget.service.cashReport(
      ranchId: _ranchId,
      from: from,
      to: to,
    );
    if (!mounted || _cashDates != (from, to)) return;
    setState(() => _cash = report);
  }

  Future<void> _selectPeriod(String periodId) async {
    setState(() {
      _selectedPeriodId = periodId;
      _cash = null;
    });
    await _loadCashReport();
  }

  bool get _online =>
      ConnectionScope.maybeOf(context)?.status is ConnectionAvailable;
  FinanceCapabilities get _capabilities => FinanceCapabilities(
    profile: widget.membership.profile,
    permissions: widget.membership.permissions,
    online: _online,
  );

  Future<void> _periodAction(String action) async {
    if (!_online ||
        !_capabilities.canPrepare && action == 'prepare' ||
        !_capabilities.canCloseOrAdjust && action != 'prepare' ||
        _periods.isEmpty) {
      return;
    }
    final period = _selectedPeriod ?? _periods.first;
    final reason = await _reason();
    if (reason == null || !mounted || !_online) return;
    if (action == 'prepare'
        ? !_capabilities.canPrepare
        : !_capabilities.canCloseOrAdjust) {
      return;
    }
    if (action != 'prepare' && !await _confirmIdentity()) return;
    if (!mounted || !_online) return;
    setState(() => _busy = true);
    final id = newOperationId();
    final result = switch (action) {
      'prepare' => await widget.service.preparePeriod(
        ranchId: _ranchId,
        period: period,
        reason: reason,
        operationId: id,
      ),
      'close' => await widget.service.closePeriod(
        ranchId: _ranchId,
        period: period,
        reason: reason,
        operationId: id,
      ),
      _ => await widget.service.reopenPeriod(
        ranchId: _ranchId,
        period: period,
        reason: reason,
        operationId: id,
      ),
    };
    if (!mounted) return;
    setState(() {
      _busy = false;
      _operationNotice = result.succeeded
          ? switch (action) {
              'prepare' => 'Periodo preparado para revisión.',
              'close' => 'Periodo cerrado.',
              _ => 'Periodo reabierto.',
            }
          : result.message ?? 'No se completó la operación.';
    });
    if (result.succeeded) await _load();
  }

  Future<bool> _confirmIdentity() async {
    final reauthenticate = MembershipRefreshScope.maybeRead(context)
        ?.reauthenticate;
    if (reauthenticate == null) return true;
    final controller = SessionScope.of(context);
    final current = controller.state;
    if (current is! ActiveSession || current.activeRanch?.id != _ranchId) {
      return false;
    }
    var secret = '';
    final password = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirma tu identidad'),
        content: TextField(
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (value) => secret = value,
          decoration: const InputDecoration(labelText: 'Contraseña de OviApp'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (secret.isNotEmpty) Navigator.of(context).pop(secret);
            },
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    secret = '';
    if (!mounted || password == null || !identical(controller.state, current)) {
      return false;
    }
    setState(() => _busy = true);
    final confirmed = await reauthenticate(current, password);
    if (!mounted || !identical(controller.state, current)) return false;
    setState(() {
      _busy = false;
      if (!confirmed) {
        _operationNotice = 'No pudimos confirmar tu identidad. Revisa tus datos e inténtalo de nuevo.';
      }
    });
    return confirmed;
  }

  Future<String?> _reason() async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Motivo de la operación'),
        content: TextField(
          controller: controller,
          maxLength: 1000,
          decoration: const InputDecoration(
            labelText: 'Motivo (10 a 1,000 caracteres)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.length >= 10) Navigator.pop(context, value);
            },
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
  }

  Future<void> _queryBudget() async {
    final result = await showDialog<FeedBudgetQuery>(
      context: context,
      builder: (_) => const _BudgetQueryDialog(),
    );
    if (result == null) return;
    final budget = await widget.service.feedBudget(
      ranchId: _ranchId,
      query: result,
    );
    if (mounted) {
      setState(() {
        _budget = budget;
        _budgetQuery = result;
      });
    }
  }

  String _budgetValue(Object? data) {
    if (data is Map<String, Object?>) {
      final value =
          data['presupuesto_estimado_mxn'] ?? data['costo_previsto_mxn'];
      final amount = value is num ? value : double.tryParse('$value');
      if (amount != null && amount.isFinite) {
        return '${_money(amount.toDouble())} MXN';
      }
    }
    return 'No disponible. Revisa la fórmula, sus precios y su vigencia.';
  }

  Future<void> _create(FinanceEntryDraft draft) async {
    if (!mounted || _busy || _hasPendingSave) return;
    _pending.entry = (draft: draft, operationId: newOperationId());
    await _sendPendingEntry();
  }

  Future<void> _sendPendingEntry() async {
    final pending = _pending.entry;
    if (pending == null) return;
    setState(() {
      _busy = true;
      _saveFailure = null;
    });
    final result = await widget.service.createEntry(
      ranchId: _ranchId,
      draft: pending.draft,
      operationId: pending.operationId,
    );
    if (!mounted) return;
    if (result case FinanceSaveAccepted()) {
      _pending.entry = null;
      await _load();
    } else if (result case FinanceSaveFailed(
      :final failure,
      :final outcomeUnknown,
    )) {
      setState(() {
        if (!outcomeUnknown) _pending.entry = null;
        _busy = false;
        _saveFailure = failure;
      });
    }
  }

  Future<void> _payment(FinanceEntry entry) async {
    if (_busy || _hasPendingSave) return;
    final result = await showDialog<({double amount, DateTime date})>(
      context: context,
      builder: (_) => _PaymentDialog(entry: entry),
    );
    if (result == null || !mounted || _busy || _hasPendingSave) return;
    _pending.payment = (
      entry: entry,
      date: result.date,
      amount: result.amount,
      operationId: newOperationId(),
    );
    await _sendPendingPayment();
  }

  Future<void> _sendPendingPayment() async {
    final pending = _pending.payment;
    if (pending == null) return;
    setState(() {
      _busy = true;
      _saveFailure = null;
    });
    final saved = await widget.service.addPayment(
      entry: pending.entry,
      paymentDate: pending.date,
      amountMxn: pending.amount,
      operationId: pending.operationId,
    );
    if (!mounted) return;
    if (saved is FinanceSaveAccepted) {
      _pending.payment = null;
      await _load();
    }
    if (saved case FinanceSaveFailed(:final failure, :final outcomeUnknown)) {
      setState(() {
        if (!outcomeUnknown) _pending.payment = null;
        _saveFailure = failure;
        _busy = false;
      });
    }
  }

  Future<void> _retryPending() async {
    final operationId =
        _pending.entry?.operationId ?? _pending.payment?.operationId;
    if (operationId == null || _busy) return;
    setState(() {
      _busy = true;
      _saveFailure = null;
    });
    final lookup = await widget.service.lookup(operationId);
    if (!mounted) return;
    switch (lookup) {
      case ReceiptFound(:final receipt)
          when receipt.status == ApiReceiptStatus.confirmed:
        _pending.entry = null;
        _pending.payment = null;
        await _load();
      case ReceiptFound(:final receipt):
        final rejected =
            receipt.status == ApiReceiptStatus.rejected ||
            receipt.status == ApiReceiptStatus.conflict;
        setState(() {
          _busy = false;
          if (rejected) {
            _pending.entry = null;
            _pending.payment = null;
          }
          _operationNotice = rejected
              ? 'El servidor no aplicó el movimiento. Revisa los datos antes de volver a capturarlo.'
              : 'El servidor recibió el movimiento. Espera su confirmación.';
        });
      case ReceiptAbsent():
        if (_pending.entry != null) {
          await _sendPendingEntry();
        } else {
          await _sendPendingPayment();
        }
      case ReceiptLookupFailed(:final message, :final supportReference):
        setState(() {
          _busy = false;
          _saveFailure = FinanceFailed(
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
        if (_cash case FinanceCashLoaded(:final report)) ...[
          const SizedBox(height: 12),
          Text(
            'Caja · periodo ${report.period} · alcance: ${report.scope}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            'Saldo / caja disponible: ${_money(report.availableBalanceMxn)} MXN',
          ),
          Text(
            'Inversión: ${report.investmentMxn == null ? 'Sin desglose en el informe' : '${_money(report.investmentMxn!)} MXN'}',
          ),
          Text(
            'Gastos operativos pagados: ${report.operatingExpensesMxn == null ? 'Sin desglose en el informe' : '${_money(report.operatingExpensesMxn!)} MXN'}',
          ),
          if (report.pendingCommitmentsMxn != 0)
            Text(
              'Compromisos pendientes (fuera de caja): ${_money(report.pendingCommitmentsMxn)} MXN',
            ),
          const Text(
            'El saldo de caja no es utilidad neta; el reparto no duplica el importe de origen.',
          ),
        ],
        if (_periods.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DropdownButtonFormField<String>(
                initialValue: _selectedPeriodId,
                decoration: const InputDecoration(
                  labelText: 'Periodo financiero',
                ),
                items: [
                  for (final period in _periods)
                    DropdownMenuItem(
                      value: period.id,
                      child: Text('${period.period} · ${period.statusLabel}'),
                    ),
                ],
                onChanged: _busy || !_online
                    ? null
                    : (period) {
                        if (period != null) _selectPeriod(period);
                      },
              ),
            ),
          ),
        if (_selectedPeriod != null)
          Text('Alcance del periodo: rancho · ${_selectedPeriod!.period}'),
        if (widget.canPrepare || widget.canClose) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              if (_capabilities.canPrepare)
                OutlinedButton(
                  onPressed: !_busy && _online && _periods.isNotEmpty
                      ? () => _periodAction('prepare')
                      : null,
                  child: const Text('Preparar / revisar'),
                ),
              if (_capabilities.canCloseOrAdjust &&
                  _selectedPeriod != null &&
                  _selectedPeriod!.status != 'CLOSED')
                FilledButton(
                  onPressed: !_busy && _online && _periods.isNotEmpty
                      ? () => _periodAction('close')
                      : null,
                  child: const Text('Cerrar definitivamente'),
                ),
              if (_capabilities.canCloseOrAdjust &&
                  _selectedPeriod?.status == 'CLOSED')
                OutlinedButton(
                  onPressed: !_busy && _online
                      ? () => _periodAction('reopen')
                      : null,
                  child: const Text('Autorizar reapertura'),
                ),
            ],
          ),
          if (!_online && widget.canClose)
            const Text(
              'Cierre, reapertura y ajustes requieren conexión con OviAPI.',
            ),
        ],
        OutlinedButton(
          onPressed: _queryBudget,
          child: const Text('Consultar alimento previsto'),
        ),
        if (_budget case FinanceOperationResult(
          succeeded: true,
          data: final data,
        )) ...[
          if (_budgetQuery case final query?)
            Text(
              'Alimento previsto · ${_date(query.from)} a ${_date(query.to)} · alcance: rancho, ${query.animalIds.length} animales seleccionados.',
            ),
          Text(
            'Costo previsto (no consumo ni pago observado): ${_budgetValue(data)}',
          ),
        ],
        if (_budget case FinanceOperationResult(
          succeeded: false,
          message: final message,
        ))
          Text(message ?? 'No se completó la operación.'),
        if (_operationNotice case final notice?)
          Semantics(liveRegion: true, child: Text(notice)),
        if (widget.canManage) ...[
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _busy || _hasPendingSave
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
        if (_hasPendingSave)
          StatusPanel(
            kind: StatusKind.warning,
            title: 'El último envío no tiene un resultado confirmado.',
            message:
                'Se conservaron los datos. Al reintentar se consulta primero '
                'el acuse y se usa la misma identidad de operación.',
            actionLabel: _busy ? null : 'Consultar y reintentar',
            actionIcon: Icons.refresh,
            onAction: _busy ? null : _retryPending,
          ),
        if (_cash case FinanceFailed(:final message, :final supportReference))
          StatusPanel(
            kind: StatusKind.error,
            title: message.title,
            message: message.action,
            supportReference: supportReference,
            actionLabel: 'Volver a consultar la caja',
            onAction: _loadCashReport,
          ),
        if (_saveFailure case final failure?)
          StatusPanel(
            kind: StatusKind.error,
            title: failure.message.title,
            message: failure.message.action,
            supportReference: failure.supportReference,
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
            supportReference: supportReference,
            actionLabel: 'Reintentar',
            onAction: _load,
          ),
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
            if (entry.categoryCode == FinanceCategory.equipment.code)
              const Text(
                'Clasificado como inversión; separado de gastos operativos.',
              ),
            for (final allocation in entry.allocations)
              Text(
                'Reparto · ${allocation.label}: ${_money(allocation.amountMxn)} MXN',
              ),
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
                    onPressed: _busy || _hasPendingSave
                        ? null
                        : () => _payment(entry),
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(entry.isProposal ? action : 'Registrar abono'),
                  ),
                ),
            ] else
              Text(
                isIncome ? 'Cobrado en su totalidad' : 'Pagado en su totalidad',
              ),
            if (_canAdjust(entry))
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _busy || _hasPendingSave
                      ? null
                      : () => _adjust(entry),
                  child: const Text('Registrar ajuste compensatorio'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  bool _canAdjust(FinanceEntry entry) =>
      _capabilities.canCloseOrAdjust &&
      !entry.isAdjustment &&
      entry.version != null &&
      _periods.any(
        (period) => period.id == entry.periodId && period.status == 'CLOSED',
      );

  Future<void> _adjust(FinanceEntry entry) async {
    if (_busy || _hasPendingSave || !_canAdjust(entry)) return;
    final input = await showDialog<({double amount, String reason})>(
      context: context,
      builder: (_) => const _AdjustmentDialog(),
    );
    if (input == null || !mounted || !_canAdjust(entry)) return;
    if (!await _confirmIdentity() || !mounted || !_online) return;
    setState(() => _busy = true);
    final result = await widget.service.compensatingAdjustment(
      entry: entry,
      amountMxn: input.amount,
      reason: input.reason,
      operationId: newOperationId(),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _operationNotice = result.succeeded
          ? 'Ajuste compensatorio registrado.'
          : result.message ?? 'No se completó el ajuste.';
    });
    if (result.succeeded) await _load();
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
  String? _error;
  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    super.dispose();
  }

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
          Navigator.pop(context, (amount: amount, date: date));
        },
        child: const Text('Confirmar pago'),
      ),
    ],
  );
}

class _AdjustmentDialog extends StatefulWidget {
  const _AdjustmentDialog();
  @override
  State<_AdjustmentDialog> createState() => _AdjustmentDialogState();
}

class _AdjustmentDialogState extends State<_AdjustmentDialog> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  String? _error;
  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ajuste compensatorio'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _reason,
          decoration: const InputDecoration(
            labelText: 'Motivo (10 a 1,000 caracteres)',
          ),
        ),
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Importe MXN'),
        ),
        if (_error != null) Text(_error!),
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
          final reason = _reason.text.trim();
          if (amount == null ||
              !amount.isFinite ||
              amount <= 0 ||
              (amount * 100 - (amount * 100).round()).abs() > 0.000001 ||
              reason.length < 10 ||
              reason.length > 1000) {
            setState(
              () => _error = 'Indica un motivo y un importe en pesos con hasta dos decimales.',
            );
            return;
          }
          Navigator.pop(context, (amount: amount, reason: reason));
        },
        child: const Text('Registrar ajuste'),
      ),
    ],
  );
}

class _BudgetQueryDialog extends StatefulWidget {
  const _BudgetQueryDialog();
  @override
  State<_BudgetQueryDialog> createState() => _BudgetQueryDialogState();
}

class _BudgetQueryDialogState extends State<_BudgetQueryDialog> {
  final _formula = TextEditingController();
  final _version = TextEditingController(text: '1');
  final _animals = TextEditingController();
  final _from = TextEditingController(text: _EntryFormState._today());
  final _to = TextEditingController(text: _EntryFormState._today());
  String? _error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Presupuesto de alimento'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _formula,
            decoration: const InputDecoration(labelText: 'ID de fórmula'),
          ),
          TextField(
            controller: _version,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Versión de fórmula'),
          ),
          TextField(
            controller: _animals,
            decoration: const InputDecoration(
              labelText: 'IDs de animales separados por coma',
            ),
          ),
          TextField(
            controller: _from,
            decoration: const InputDecoration(labelText: 'Desde (AAAA-MM-DD)'),
          ),
          TextField(
            controller: _to,
            decoration: const InputDecoration(labelText: 'Hasta (AAAA-MM-DD)'),
          ),
          if (_error != null) Text(_error!),
          const Text(
            'Resultado previsto; no representa consumo ni pago observado.',
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final version = int.tryParse(_version.text.trim());
          final ids = _animals.text
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
          final from = DateTime.tryParse(_from.text.trim());
          final to = DateTime.tryParse(_to.text.trim());
          if (_formula.text.trim().isEmpty ||
              version == null ||
              version < 1 ||
              ids.isEmpty ||
              from == null ||
              to == null ||
              to.isBefore(from)) {
            setState(
              () => _error =
                  'Completa fórmula, versión, animales y periodo válido.',
            );
            return;
          }
          Navigator.pop(
            context,
            FeedBudgetQuery(
              formulaId: _formula.text.trim(),
              formulaVersion: version,
              animalIds: ids,
              from: from,
              to: to,
            ),
          );
        },
        child: const Text('Consultar'),
      ),
    ],
  );
}

String _date(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String _money(double value) => value.toStringAsFixed(2);
