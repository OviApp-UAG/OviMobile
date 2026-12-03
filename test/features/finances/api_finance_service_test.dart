import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/features/finances/api_finance_service.dart';
import 'package:ovimobile/features/finances/finance_models.dart';

import '../../support/fixtures.dart';

void main() {
  test(
    'payment sends only the contract fields and keeps an uncertain result',
    () async {
      final requests = <http.Request>[];
      final service = ApiFinanceService(
        ApiClient(
          config: testConfig,
          httpClient: MockClient((request) async {
            requests.add(request);
            throw http.ClientException('Respuesta perdida');
          }),
        ),
      );
      final entry = FinanceEntry(
        id: 'entry-1',
        ranchId: 'ranch-a',
        type: FinanceType.income,
        categoryCode: 'SERVICES',
        description: 'Servicio',
        eventDate: DateTime(2026, 11, 4),
        amountMxn: 1000,
        paidAmountMxn: 0,
        outstandingAmountMxn: 1000,
        paymentState: FinancePaymentState.pending,
      );
      const operationId = '90000000-0000-4000-8000-000000000002';
      final result = await service.addPayment(
        entry: entry,
        paymentDate: DateTime(2026, 11, 5),
        amountMxn: 250.50,
        operationId: operationId,
      );
      expect(requests.single.url.path, endsWith('/entry-1/payments/'));
      expect(jsonDecode(requests.single.body), {
        'operation_id': operationId,
        'fecha_pago': '2026-11-05',
        'importe_mxn': 250.50,
      });
      expect(
        result,
        isA<FinanceSaveFailed>().having(
          (failure) => failure.outcomeUnknown,
          'outcomeUnknown',
          isTrue,
        ),
      );
    },
  );

  test(
    'retries of one captured intent carry the same operation_id and body',
    () async {
      final requests = <http.Request>[];
      final client = ApiClient(
        config: testConfig,
        httpClient: MockClient((request) async {
          requests.add(request);
          final id = 'request-${requests.length}';
          final response = <String, Object?>{
            'success': true,
            'data': <String, Object?>{
              'id': 'entry-1',
              'ranch_id': 'ranch-a',
              'tipo': 'INCOME',
              'categoria_codigo': 'SERVICES',
              'descripcion': 'Servicio',
              'fecha_hecho': '2026-11-04',
              'importe_mxn': 10000.00,
              'paid_amount_mxn': 0,
              'outstanding_amount_mxn': 10000.00,
              'estado_pago': 'PENDING',
            },
            'meta': {'request_id': id},
          };
          return http.Response.bytes(
            utf8.encode(jsonEncode(response)),
            201,
            headers: {'content-type': 'application/json', 'x-request-id': id},
          );
        }),
      );
      final service = ApiFinanceService(client);
      const operationId = '90000000-0000-4000-8000-000000000001';
      final draft = FinanceEntryDraft(
        type: FinanceType.income,
        category: FinanceCategory.services,
        description: 'Servicio',
        eventDate: DateTime(2026, 11, 4),
        amountMxn: 10000,
        status: FinancePaymentState.pending,
      );
      final first = await service.createEntry(
        ranchId: 'ranch-a',
        draft: draft,
        operationId: operationId,
      );
      final retry = await service.createEntry(
        ranchId: 'ranch-a',
        draft: draft,
        operationId: operationId,
      );
      expect(first, isA<FinanceSaveAccepted>());
      expect(retry, isA<FinanceSaveAccepted>());
      expect(requests, hasLength(2));
      final firstBody = jsonDecode(requests[0].body) as Map<String, Object?>;
      final retryBody = jsonDecode(requests[1].body) as Map<String, Object?>;
      expect(firstBody['operation_id'], operationId);
      expect(retryBody, firstBody);
      expect(
        requests[0].url.path,
        '/api/v1/ranches/ranch-a/financial-entries/',
      );
    },
  );
}
