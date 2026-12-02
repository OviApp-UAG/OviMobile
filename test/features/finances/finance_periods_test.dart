import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/features/finances/api_finance_service.dart';
import 'package:ovimobile/features/finances/finance_models.dart';

import '../../support/fixtures.dart';

void main() {
  test('period close is versioned and carries a stable operation_id', () async {
    final requests = <http.Request>[];
    final client = ApiClient(
      config: testConfig,
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'status': 'CLOSED'},
            'meta': {'request_id': 'req-1'},
          }),
          200,
          headers: {
            'content-type': 'application/json',
            'x-request-id': 'req-1',
          },
        );
      }),
    );
    final service = ApiFinanceService(client);
    const period = FinancePeriod(
      id: 'period-2026-11',
      period: '2026-11',
      status: 'REVIEW',
      version: 3,
    );
    final result = await service.closePeriod(
      ranchId: 'ranch-a',
      period: period,
      reason: 'Cierre revisado por la persona propietaria',
      operationId: '90000000-0000-4000-8000-000000000039',
    );
    expect(result.succeeded, isTrue);
    expect(
      requests.single.url.path,
      '/api/v1/ranches/ranch-a/financial-periods/period-2026-11/close/',
    );
    final body = jsonDecode(requests.single.body) as Map<String, Object?>;
    expect(body['operation_id'], '90000000-0000-4000-8000-000000000039');
    expect(body['base_version'], 3);
    expect(body['motivo'], 'Cierre revisado por la persona propietaria');
  });

  test('compensating adjustment is linked, dated and idempotent', () async {
    final requests = <http.Request>[];
    final client = ApiClient(
      config: testConfig,
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {'id': 'adjustment-1'},
            'meta': {'request_id': 'req-2'},
          }),
          201,
          headers: {
            'content-type': 'application/json',
            'x-request-id': 'req-2',
          },
        );
      }),
    );
    final service = ApiFinanceService(client);
    const period = FinancePeriod(
      id: 'period-2026-11',
      period: '2026-11',
      status: 'CLOSED',
      version: 3,
    );
    final draft = FinanceEntryDraft(
      type: FinanceType.expense,
      category: FinanceCategory.maintenance,
      description: 'Corrección de mantenimiento',
      eventDate: DateTime(2026, 11, 20),
      amountMxn: 125.50,
      status: FinancePaymentState.pending,
    );
    final operationId = '90000000-0000-4000-8000-000000000040';
    final result = await service.compensatingAdjustment(
      ranchId: 'ranch-a',
      period: period,
      entryId: 'entry-1',
      draft: draft,
      reason: 'Corrección documentada del pago del periodo',
      operationId: operationId,
    );
    expect(result.succeeded, isTrue);
    expect(
      requests.single.url.path,
      '/api/v1/ranches/ranch-a/financial-entries/entry-1/adjustments/',
    );
    final body = jsonDecode(requests.single.body) as Map<String, Object?>;
    expect(body['operation_id'], operationId);
    expect(body['financial_period_id'], 'period-2026-11');
    expect(body['motivo'], 'Corrección documentada del pago del periodo');
    expect(body['fecha_hecho'], '2026-11-20');
    expect(body['importe_mxn'], 125.50);
  });
}
