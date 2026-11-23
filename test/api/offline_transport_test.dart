import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/session/offline_access_policy.dart';
import 'package:ovimobile/session/session_protection_ports.dart';

const _path = 'fixture/';
const _requestId = 'test-request';
const _operationId = '00000000-0000-4000-8000-00000000012f';
const _body = {'operation_id': _operationId, 'value': 'á'};

ApiClient _client(
  MockClientHandler handler, {
  AccessTokenProvider? token,
  Duration timeout = const Duration(seconds: 15),
}) => ApiClient(
  config: ApiConfig.parse('https://example.test') as ApiConfigured,
  httpClient: MockClient(handler),
  accessTokenProvider: token,
  timeout: timeout,
);

http.Response _response(
  int status, {
  Map<String, Object?> metadata = const {},
}) {
  final success = status >= 200 && status < 300;
  return http.Response(
    jsonEncode({
      'success': success,
      if (success)
        'data': {'authorization_id': 'fixture'}
      else
        'error': {'code': 'TEST_ERROR', 'message': 'Test', 'details': []},
      'meta': {'request_id': _requestId, ...metadata},
    }),
    status,
    headers: const {'x-request-id': _requestId},
  );
}

Map<String, Object?> _receipt(String status) => {
  'operation_id': _operationId,
  'status': status,
  'received_at': '2026-11-17T18:00:00.123Z',
  'resource_id': null,
  'resource_version': null,
};

final class _UnavailableClock implements MonotonicClock {
  @override
  MonotonicReading? read() => null;
}

void main() {
  test('POST sends UTF-8 JSON and the optional token once', () async {
    var calls = 0;
    var tokenReads = 0;
    final client = _client(
      (request) async {
        calls++;
        expect(request.method, 'POST');
        expect(request.url, Uri.parse('https://example.test/api/v1/fixture/'));
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], 'Bearer test-token');
        expect(
          request.headers['content-type'],
          'application/json; charset=utf-8',
        );
        expect(jsonDecode(utf8.decode(request.bodyBytes)), _body);
        return _response(201, metadata: {'receipt': _receipt('CONFIRMED')});
      },
      token: () {
        tokenReads++;
        return 'test-token';
      },
    );
    final result = await client.post(_path, body: _body) as ApiSuccess;
    expect(result.statusCode, 201);
    expect(result.requestId, _requestId);
    final receipt = result.receipt as ApiReceipt;
    expect(receipt.operationId, _operationId);
    expect(receipt.receivedAt, DateTime.utc(2026, 11, 17, 18, 0, 0, 123));
    expect(receipt.status, ApiReceiptStatus.confirmed);
    expect(receipt.resourceId, isNull);
    expect(receipt.resourceVersion, isNull);
    expect(calls, 1);
    expect(tokenReads, 1);

    // Neither a successful response nor a receipt is an offline grant.
    expect(result.data, isNot(isA<OfflineAuthorizationMetadata>()));
    expect(
      OfflineAccessPolicy(_UnavailableClock())
          .evaluate(
            metadata: null,
            identity: (accountId: 'account', deviceId: 'device'),
            permission: (
              ranchId: 'ranch',
              section: 'weights',
              capability: OfflineCapability.capture,
            ),
          )
          .status,
      OfflineAccessStatus.unverifiable,
    );
  });

  test(
    'POST preserves 401 without a token and 404 without a receipt',
    () async {
      for (final status in [401, 404]) {
        final client = _client((request) async {
          expect(request.headers.containsKey('authorization'), isFalse);
          return _response(status);
        }, token: () => null);
        final result =
            await client.post(_path, body: _body) as ApiNormalizedError;
        expect(result.statusCode, status);
        expect(result.code, 'TEST_ERROR');
        expect(result.requestId, _requestId);
        expect(result.receipt, isA<ApiReceiptAbsent>());
      }
    },
  );

  test('202 is under review and 409 remains a normalized conflict', () async {
    for (final (status, wire, receiptStatus) in [
      (202, 'UNDER_REVIEW', ApiReceiptStatus.underReview),
      (409, 'CONFLICT', ApiReceiptStatus.conflict),
    ]) {
      final client = _client(
        (_) async => _response(status, metadata: {'receipt': _receipt(wire)}),
      );
      final result = await client.post(_path, body: _body);
      expect(
        result,
        status == 202 ? isA<ApiSuccess>() : isA<ApiNormalizedError>(),
      );
      expect(result.requestId, _requestId);
      expect((result.receipt as ApiReceipt).status, receiptStatus);
    }
  });

  test('an absent receipt differs from malformed receipt metadata', () async {
    final malformed = [
      null,
      [],
      {'status': 'UNDER_REVIEW'},
      {..._receipt('UNDER_REVIEW'), 'operation_id': 'arbitrary'},
      {..._receipt('UNDER_REVIEW'), 'received_at': '2026-02-31T18:00:00Z'},
      {..._receipt('UNDER_REVIEW'), 'received_at': '2026-11-17T18:00:00'},
      {..._receipt('UNDER_REVIEW'), 'resource_id': 'bad-id'},
      {..._receipt('UNDER_REVIEW'), 'resource_version': 0},
      _receipt('NEW_STATUS'),
      _receipt('CONFIRMED'),
    ];
    for (final receipt in malformed) {
      final client = _client(
        (_) async => _response(202, metadata: {'receipt': receipt}),
      );
      final result = await client.post(_path, body: _body) as ApiSuccess;
      expect(result.statusCode, 202);
      expect(result.requestId, _requestId);
      expect(result.receipt, isA<ApiReceiptMalformed>());
    }
    final client = _client((_) async => _response(202));
    expect(
      (await client.post(_path, body: _body)).receipt,
      isA<ApiReceiptAbsent>(),
    );
  });

  test(
    'a mismatched request ID prevents delivery of receipt metadata',
    () async {
      final client = _client(
        (_) async => _response(
          201,
          metadata: {
            'request_id': 'contradictory',
            'receipt': _receipt('CONFIRMED'),
          },
        ),
      );
      final result = await client.post(_path, body: _body) as ApiOutOfContract;
      expect(result.problem, ApiContractProblem.requestIdMismatch);
      expect(result.requestId, _requestId);
      expect(result.receipt, isA<ApiReceiptAbsent>());
    },
  );

  test('timeout and lost response do not retry or replace the UUID', () async {
    for (final problem in ApiTransportProblem.values) {
      var calls = 0;
      final unavailable = Completer<http.Response>();
      final client = _client((request) async {
        calls++;
        expect(jsonDecode(utf8.decode(request.bodyBytes)), _body);
        if (problem == ApiTransportProblem.timeout) return unavailable.future;
        throw http.ClientException('Lost response');
      }, timeout: Duration.zero);
      final result = await client.post(_path, body: _body) as ApiTransportError;
      expect(result.problem, problem);
      expect(result.receipt, isA<ApiReceiptAbsent>());
      expect(calls, 1);
    }
  });

  test('getBytes keeps even unexpected successful payloads opaque', () async {
    for (final bytes in [
      utf8.encode(' { "test": true }\n'),
      [0xff, 0xfe, 0],
    ]) {
      final client = _client((request) async {
        expect(request.method, 'GET');
        expect(request.followRedirects, isFalse);
        return http.Response.bytes(
          bytes,
          200,
          headers: const {
            'content-type': 'application/json',
            'x-request-id': _requestId,
          },
        );
      });
      final result = await client.getBytes(_path) as ApiBytesResponse;
      expect(result.statusCode, 200);
      expect(result.bytes, bytes);
      expect(result.headers['content-type'], 'application/json');
      expect(result.requestId, _requestId);
      expect(() => result.bytes.add(1), throwsUnsupportedError);
    }
  });

  test(
    'getBytes preserves normalized errors and rejects unexpected errors',
    () async {
      final normalized = _client((_) async => _response(404));
      final missing = await normalized.getBytes(_path) as ApiNormalizedError;
      expect(missing.statusCode, 404);
      expect(missing.requestId, _requestId);
      final unexpected = _client((_) async => http.Response('<html>', 503));
      final invalid = await unexpected.getBytes(_path) as ApiOutOfContract;
      expect(invalid.statusCode, 503);
      expect(invalid.problem, ApiContractProblem.notJson);
      final transport = _client(
        (_) async => throw http.ClientException('No response'),
      );
      expect(await transport.getBytes(_path), isA<ApiTransportError>());
    },
  );
}
