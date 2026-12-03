import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/api/api_result.dart';
import 'package:ovimobile/config/api_config.dart';
import 'package:ovimobile/features/corrections/api_correction_service.dart';
import 'package:ovimobile/features/corrections/correction_form_page.dart';
import 'package:ovimobile/features/corrections/correction_models.dart';
import 'package:ovimobile/features/corrections/correction_pages.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/app.dart';

import '../../support/animal_fakes.dart' show animalSession;
import '../../support/fixtures.dart' show pumpOviApp;

String id(int suffix) =>
    '00000000-0000-4000-8000-${suffix.toString().padLeft(12, '0')}';

const reason = 'Se corrige la fecha efectiva del parto.';
const justification = 'La fotografía original no está disponible.';
const title = 'Cancelar solicitud';

final class _DeferredEvidenceSource implements EvidenceSource {
  final result = Completer<Uint8List?>();
  bool selected = false;

  @override
  Future<Uint8List?> select(EvidenceScope scope) {
    selected = true;
    return result.future;
  }
}

Map<String, Object?> row({
  CorrectionStatus status = CorrectionStatus.pending,
  int ranch = 2,
  int request = 4,
  int requester = 1,
  int version = 3,
  bool evidence = false,
}) => {
  'kind': birthCorrectionKind,
  'id': id(request),
  'ranch_id': id(ranch),
  'resource_id': id(5),
  'resource_version': 7,
  'current_resource_version': 9,
  'version': version,
  'status': status.code,
  'requested_by': {'id': id(requester), 'nombre': 'Solicitante'},
  'motivo': reason,
  'proposed_changes': [
    {'field': 'fecha_efectiva', 'value': '2026-11-16'},
    {
      'field': 'crias',
      'value': [
        {'animal_id': id(6), 'base_version': 12, 'sexo': 'FEMALE'},
      ],
    },
  ],
  'evidence_ids': [if (evidence) id(8)],
  'sin_evidencia_motivo': evidence ? null : justification,
};

http.Response response(
  int status,
  Object? data, {
  Map<String, Object?> meta = const {},
}) {
  final ok = status < 300;
  return http.Response.bytes(
    utf8.encode(
      jsonEncode({
        'success': ok,
        if (ok)
          'data': data
        else
          'error': {
            'code': data,
            'message': 'Error contractual de prueba',
            'details': [],
          },
        'meta': {'request_id': 'correction-test', ...meta},
      }),
    ),
    status,
    headers: {
      'x-request-id': 'correction-test',
      'content-type': 'application/json',
    },
  );
}

Map<String, Object?> receipt(Object? operation, String resource, int version) =>
    {
      'operation_id': operation,
      'status': 'CONFIRMED',
      'resource_id': resource,
      'resource_version': version,
      'received_at': '2026-11-17T18:00:00Z',
    };

Map<String, Object?> pagination(int page, int total) => {
  'pagination': {
    'page': page,
    'page_size': 20,
    'total_items': total,
    'total_pages': total > 20 ? 2 : 1,
    'has_next': total > 20 && page == 1,
    'has_previous': page == 2,
  },
};

Map<String, Object?> body(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

final class Fixture {
  Fixture(
    MockClientHandler handler, {
    AccessTokenProvider? token,
    CorrectionCredentialReader? credentials,
  }) {
    http = MockClient(handler);
    service = ApiCorrectionService(
      client: ApiClient(
        config: ApiConfig.parse('https://ovi.example') as ApiConfigured,
        httpClient: http,
      ),
      scope: scope,
      isOnline: () => online,
      readCredentials:
          credentials ??
          (identity) async {
            final value = token == null ? 'test-token' : await token();
            return value == null ? null : (identity: identity, token: value);
          },
    );
    addTearDown(() {
      scope.dispose();
      authorization.dispose();
      http.close();
    });
  }

  final authorization = ValueNotifier<CorrectionIdentity?>((
    accountId: id(1),
    ranchId: id(2),
    affiliationId: id(3),
    generation: 1,
    session: Object(),
  ));
  late final scope = CorrectionScope(authorization: authorization);
  late final MockClient http;
  late final ApiCorrectionService service;
  bool online = true;

  AuthorizedBirth get birth => AuthorizedBirth(
    identity: scope.identity!,
    birthId: id(5),
    version: 7,
    offspringVersions: {id(6): 12},
    evidenceIds: [id(8)],
  );

  CorrectionCommand create() => service.create(
    birth: birth,
    changes: [BirthChange('fecha_efectiva', '2026-11-16')],
    reason: reason,
    noEvidenceReason: justification,
  );

  CorrectionRequest get request => CorrectionRequest.tryParse(row(), id(2))!;
}

void main() {
  test('revoking before transport releases the unused reservation', () async {
    final entered = Completer<void>();
    final token = Completer<String?>();
    var posts = 0;
    final f = Fixture(
      (_) async {
        posts++;
        return response(409, 'VERSION_CONFLICT');
      },
      token: () {
        entered.complete();
        return token.future;
      },
    );
    final otherAuthorization = ValueNotifier(f.authorization.value);
    addTearDown(otherAuthorization.dispose);
    final otherScope = CorrectionScope(authorization: otherAuthorization);
    addTearDown(otherScope.dispose);
    final peer = ApiCorrectionService(
      client: ApiClient(
        config: ApiConfig.parse('https://ovi.example') as ApiConfigured,
        httpClient: f.http,
      ),
      scope: otherScope,
      isOnline: () => true,
      readCredentials: (identity) => (identity: identity, token: 'peer-token'),
    );
    final work = f.service.creationFor(f.birth.birthId).start(f.create());
    await entered.future;
    f.authorization.value = null;
    await peer
        .creationFor(f.birth.birthId)
        .start(
          peer.create(
            birth: f.birth,
            changes: [BirthChange('fecha_efectiva', '2026-11-16')],
            reason: reason,
            noEvidenceReason: justification,
          ),
        );
    token.complete('old-token');
    await work;
    expect(posts, 1);
  });
  for (final scenario in [
    'independent',
    'equivalent scope',
    'wrong birth',
    'after timeout',
  ]) {
    test('central lock rejects $scenario', () async {
      final sent = Completer<void>();
      final retained = Completer<http.Response>();
      final ids = <Object?>[];
      final f = Fixture((request) async {
        ids.add(body(request)['operation_id']);
        if (ids.length == 1) {
          sent.complete();
          return retained.future;
        }
        throw http.ClientException('Second POST');
      });
      final first = f.service.creationFor(f.birth.birthId);
      final work = first.start(f.create());
      await sent.future;
      var service = f.service;
      if (scenario == 'equivalent scope') {
        final scope = CorrectionScope(authorization: f.authorization);
        addTearDown(scope.dispose);
        service = ApiCorrectionService(
          client: ApiClient(
            config: ApiConfig.parse('https://ovi.example') as ApiConfigured,
            httpClient: f.http,
          ),
          scope: scope,
          isOnline: () => true,
          readCredentials: (identity) =>
              (identity: identity, token: 'test-token'),
        );
      }
      final second = switch (scenario) {
        'wrong birth' => service.creationFor(id(99)),
        'equivalent scope' => service.creationFor(f.birth.birthId),
        _ => CorrectionWriteController(service),
      };
      if (scenario == 'independent' || scenario == 'after timeout') {
        addTearDown(second.dispose);
      }
      if (scenario == 'after timeout') {
        retained.completeError(TimeoutException('First POST'));
        await work;
      }
      await second.start(
        service.create(
          birth: f.birth,
          changes: [BirthChange('fecha_efectiva', '2026-11-16')],
          reason: reason,
          noEvidenceReason: justification,
        ),
      );
      if (!retained.isCompleted) {
        retained.completeError(TimeoutException('First POST'));
      }
      await work;
      expect(ids, hasLength(1), reason: 'POST UUIDs: $ids');
    });
  }

  for (final negative in ['REJECTED', 'CONFLICT']) {
    test(
      'negative receipt $negative without error keeps the attempt',
      () async {
        late Object? operation;
        var posts = 0;
        var reads = 0;
        final f = Fixture((request) async {
          if (request.method == 'POST') {
            posts++;
            operation = body(request)['operation_id'];
            throw http.ClientException('Response lost');
          }
          return response(200, {
            ...receipt(operation, id(4), 3),
            'status': ++reads == 1 ? negative : 'CONFIRMED',
            'resource_id': null,
            'resource_version': null,
            'requires_review': false,
          });
        });
        final writer = f.service.creationFor(f.birth.birthId);
        await writer.start(f.create());
        await writer.consultReceipt();
        expect(writer.state, CorrectionWriteState.uncertain);
        await writer.start(f.create());
        expect(posts, 1);
        await writer.consultReceipt();
        expect(writer.state, CorrectionWriteState.confirmedUnidentified);
        final peer = CorrectionWriteController(f.service);
        addTearDown(peer.dispose);
        await peer.start(f.create());
        expect(posts, 1);
      },
    );
  }
  for (final invalid in [
    'invalid details',
    'other UUID',
    'contradictory resource',
  ]) {
    test(
      'invalid negative receipt $invalid retains ownership until valid rejection',
      () async {
        final ids = <Object?>[];
        var reads = 0;
        final f = Fixture((request) async {
          if (request.method == 'POST') {
            ids.add(body(request)['operation_id']);
            throw http.ClientException('Response lost');
          }
          final first = ++reads == 1;
          return response(200, {
            ...receipt(
              first && invalid == 'other UUID' ? id(88) : ids.first,
              id(4),
              3,
            ),
            'status': 'REJECTED',
            'resource_id': first && invalid == 'contradictory resource'
                ? id(4)
                : null,
            'resource_version': null,
            'requires_review': false,
            'error': {
              'code': 'VALIDATION_ERROR',
              'message': 'La propuesta no es válida.',
              'details': first && invalid == 'invalid details' ? 'invalid' : [],
            },
          });
        });
        final owner = f.service.creationFor(f.birth.birthId);
        final peer = CorrectionWriteController(f.service);
        addTearDown(peer.dispose);
        await owner.start(f.create());
        await owner.consultReceipt();
        await peer.start(f.create());
        expect(owner.state, CorrectionWriteState.uncertain);
        expect(ids, hasLength(1));
        await owner.consultReceipt();
        expect(owner.state, CorrectionWriteState.failed);
        await peer.start(f.create());
        expect(ids, hasLength(2));
        expect(ids.toSet(), hasLength(2));
      },
    );
  }

  test(
    'an invalidated scope neither releases a peer nor blocks other births',
    () async {
      final sent = Completer<void>();
      final pending = Completer<http.Response>();
      final postedBirths = <Object?>[];
      final f = Fixture((request) async {
        postedBirths.add(body(request)['resource_id']);
        if (postedBirths.length == 1) {
          sent.complete();
          return pending.future;
        }
        return response(409, 'VERSION_CONFLICT');
      });
      final otherAuthorization = ValueNotifier(f.authorization.value);
      addTearDown(otherAuthorization.dispose);
      final otherScope = CorrectionScope(authorization: otherAuthorization);
      addTearDown(otherScope.dispose);
      final peer = ApiCorrectionService(
        client: ApiClient(
          config: ApiConfig.parse('https://ovi.example') as ApiConfigured,
          httpClient: f.http,
        ),
        scope: otherScope,
        isOnline: () => true,
        readCredentials: (identity) =>
            (identity: identity, token: 'test-token'),
      );
      CorrectionCommand proposal(String birthId) => peer.create(
        birth: AuthorizedBirth(
          identity: f.birth.identity,
          birthId: birthId,
          version: 7,
        ),
        changes: [BirthChange('fecha_efectiva', '2026-11-16')],
        reason: reason,
        noEvidenceReason: justification,
      );
      final owner = f.service.creationFor(f.birth.birthId);
      final work = owner.start(f.create());
      await sent.future;
      final blocked = peer.creationFor(f.birth.birthId);
      blocked.invalidate();
      final direct = CorrectionWriteController(peer);
      addTearDown(direct.dispose);
      await direct.start(proposal(f.birth.birthId));
      await peer.creationFor(id(67)).start(proposal(id(67)));
      expect(postedBirths, [f.birth.birthId, id(67)]);
      f.authorization.value = null;
      pending.complete(response(409, 'VERSION_CONFLICT'));
      await work;
      await direct.start(proposal(f.birth.birthId));
      expect(postedBirths, [f.birth.birthId, id(67)]);
    },
  );

  test(
    'creation and evidence share a birth reservation until the upload settles',
    () async {
      final sent = Completer<void>();
      final pending = Completer<http.Response>();
      final paths = <String>[];
      final f = Fixture((request) async {
        paths.add(request.url.path);
        if (paths.length == 1) {
          sent.complete();
          return pending.future;
        }
        return response(409, 'VERSION_CONFLICT');
      });
      final upload = f.service.uploadFor(f.birth.birthId);
      final creation = f.service.creationFor(f.birth.birthId);
      final work = upload.start(
        f.service.upload(
          f.birth,
          ProcessedEvidenceImage.png(Uint8List.fromList([1, 2, 3])),
        ),
      );
      await sent.future;
      await creation.start(f.create());
      expect(paths, ['/api/v1/files/']);
      pending.complete(response(400, 'VALIDATION_ERROR'));
      await work;
      await creation.start(f.create());
      expect(paths, [
        '/api/v1/files/',
        '/api/v1/ranches/${id(2)}/correction-requests/',
      ]);
    },
  );

  test(
    'a registered controller rejects a different action or resource while idle',
    () async {
      final f = Fixture((_) async => fail('The transport must remain idle'));
      await f.service.creationFor(id(99)).start(f.create());
      await f.service.uploadFor(f.birth.birthId).start(f.create());
      await f.service
          .creationFor(f.birth.birthId)
          .start(f.service.cancel(f.request, reason));
    },
  );
  test(
    'a new process scope does not recover or resend a retained POST',
    () async {
      final pending = Completer<http.Response>();
      final sent = Completer<void>();
      late Object? operation;
      final original = Fixture((request) {
        operation = body(request)['operation_id'];
        sent.complete();
        return pending.future;
      });
      final originalWriter = original.service.creationFor(
        original.birth.birthId,
      );
      final first = originalWriter.start(original.create());
      await sent.future;
      original.authorization.value = null;
      final restarted = Fixture((_) async => fail('Restart must not send'));
      final newWriter = restarted.service.creationFor(restarted.birth.birthId);
      await newWriter.consultReceipt();
      await newWriter.retry();
      pending.complete(
        response(201, row(), meta: {'receipt': receipt(operation, id(4), 3)}),
      );
      await first;
      expect(originalWriter.state, CorrectionWriteState.invalidated);
      expect(newWriter.state, CorrectionWriteState.idle);
    },
  );

  for (final order in ['credentials first', 'scope first']) {
    for (final phase in ['receipt', 'multipart']) {
      test('$phase sends no credentials after $order transition', () async {
        final entered = Completer<CorrectionIdentity>();
        final release =
            Completer<({CorrectionIdentity identity, String token})?>();
        var reads = 0;
        var requests = 0;
        final f = Fixture(
          (request) async {
            requests++;
            expect(request.headers['authorization'], 'Bearer old-token');
            expect(phase, 'receipt');
            throw http.ClientException('Response lost');
          },
          credentials: (identity) {
            if (++reads == 1 && phase == 'receipt') {
              return (identity: identity, token: 'old-token');
            }
            entered.complete(identity);
            return release.future;
          },
        );
        final controller = CorrectionWriteController(f.service);
        addTearDown(controller.dispose);
        final Future<void> pending;
        if (phase == 'receipt') {
          await controller.start(f.create());
          pending = controller.consultReceipt();
        } else {
          pending = controller.start(
            f.service.upload(
              f.birth,
              ProcessedEvidenceImage.png(Uint8List.fromList([1, 2, 3])),
            ),
          );
        }
        final old = await entered.future;
        final next = (
          accountId: id(15),
          ranchId: old.ranchId,
          affiliationId: old.affiliationId,
          session: Object(),
          generation: 2,
        );
        if (order == 'scope first') f.authorization.value = null;
        release.complete((identity: next, token: 'new-token'));
        await pending;
        expect(requests, phase == 'receipt' ? 1 : 0);
        if (order == 'credentials first') f.authorization.value = next;
        expect(controller.state, CorrectionWriteState.invalidated);
      });
    }
  }

  for (final invalid in [
    'other operation',
    'omitted fields',
    'partial fields',
    'contradictory error',
  ]) {
    test('does not settle a receipt with $invalid', () async {
      late Object? operation;
      var gets = 0;
      final f = Fixture((request) async {
        if (request.method == 'POST') {
          operation = body(request)['operation_id'];
          throw http.ClientException('Response lost');
        }
        return response(200, {
          ...receipt(
              invalid == 'other operation' ? id(99) : operation,
              id(4),
              3,
            )
            ..remove('resource_id')
            ..remove('resource_version'),
          if (invalid != 'omitted fields') 'resource_id': null,
          if (invalid != 'omitted fields')
            'resource_version': invalid == 'partial fields' ? 3 : null,
          if (invalid == 'contradictory error')
            'error': {
              'code': 'STATE_CONFLICT',
              'message': 'Conflict',
              'details': [],
            },
          if (++gets == 2) 'requires_review': false,
        });
      });
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      await controller.start(f.create());
      await controller.consultReceipt();
      expect(controller.state, CorrectionWriteState.uncertain);
      expect(controller.mayRetry, isFalse);
    });
  }

  test(
    'multipart retry preserves file bytes and fields without sync writes',
    () async {
      final file = Uint8List.fromList([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        255,
      ]);
      final image = ProcessedEvidenceImage.png(file);
      final payloads = <String>[];
      final f = Fixture((request) async {
        if (request.method == 'GET') {
          expect(request.url.path, startsWith('/api/v1/sync/operations/'));
          return response(404, 'NOT_FOUND');
        }
        expect(request.url.path, '/api/v1/files/');
        final boundary = request.headers['content-type']!
            .split('boundary=')
            .last;
        final payload = latin1
            .decode(request.bodyBytes)
            .replaceAll('--$boundary', '--BOUNDARY');
        expect(payload, contains(image.hash));
        expect(payload, contains(latin1.decode(image.bytes)));
        expect(payload, contains('CORRECTION'));
        payloads.add(payload);
        throw http.ClientException('Response lost');
      });
      final writer = f.service.uploadFor(f.birth.birthId);
      await writer.start(f.service.upload(f.birth, image));
      file.fillRange(0, file.length, 0);
      await writer.consultReceipt();
      await writer.retry();
      expect(payloads, hasLength(2));
      expect(payloads.first, payloads.last);
    },
  );

  testWidgets('reopening a detail preserves its uncertain cancellation', (
    tester,
  ) async {
    var posts = 0;
    var confirmed = false;
    late Object? operation;
    final f = Fixture((request) async {
      if (request.method == 'POST') {
        posts++;
        operation = body(request)['operation_id'];
        throw http.ClientException('Response lost');
      }
      if (request.url.path.contains('/sync/operations/')) {
        confirmed = true;
        return response(200, {
          ...receipt(operation, id(4), 3),
          'resource_id': null,
          'resource_version': null,
          'requires_review': false,
        });
      }
      return response(
        200,
        row(
          status: confirmed
              ? CorrectionStatus.cancelled
              : CorrectionStatus.pending,
        ),
      );
    });
    Widget detail() => MaterialApp(
      home: CorrectionDetailPage(service: f.service, id: id(4)),
    );
    await tester.pumpWidget(detail());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(title), 300);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), justification);
    await tester.tap(find.text('Confirmar cancelación'));
    await tester.pumpAndSettle();
    expect(find.text('Resultado sin confirmar.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(detail());
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(find.text('Consultar acuse'), findsOneWidget);
    await tester.tap(find.text('Consultar acuse'));
    await tester.pumpAndSettle();
    expect(find.text('Cancelación confirmada.'), findsOneWidget);
    expect(find.text('Cancelada'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'revocation during image selection prevents upload and creation',
    (tester) async {
      final source = _DeferredEvidenceSource();
      final f = Fixture((_) async => fail('No HTTP requests expected'));
      await tester.pumpWidget(
        MaterialApp(
          home: CorrectionFormPage(
            service: f.service,
            birth: f.birth,
            source: source,
          ),
        ),
      );
      await tester.ensureVisible(find.text('Seleccionar y cargar evidencia'));
      await tester.tap(find.text('Seleccionar y cargar evidencia'));
      expect(source.selected, isTrue);
      f.authorization.value = null;
      source.result.complete(Uint8List.fromList([1, 2, 3]));
      await tester.pumpAndSettle();
      expect(find.text('Enviar solicitud'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final cancel in [false, true]) {
    test(
      'minimal confirmed receipt settles ${cancel ? 'cancellation' : 'creation'}',
      () async {
        late Object? operation;
        final f = Fixture((request) async {
          if (request.method == 'POST') {
            operation = body(request)['operation_id'];
            throw http.ClientException('Response lost');
          }
          return response(200, {
            ...receipt(operation, id(4), 3),
            'resource_id': null,
            'resource_version': null,
            'requires_review': false,
          });
        });
        final controller = CorrectionWriteController(f.service);
        addTearDown(controller.dispose);
        await controller.start(
          cancel ? f.service.cancel(f.request, reason) : f.create(),
        );
        await controller.consultReceipt();
        expect(controller.state, isNot(CorrectionWriteState.uncertain));
        expect(controller.resourceId, cancel ? id(4) : null);
        expect(
          controller.state,
          cancel
              ? CorrectionWriteState.confirmed
              : CorrectionWriteState.confirmedUnidentified,
        );
        await controller.retry();
      },
    );
  }

  for (final status in [401, 403, 409, 429]) {
    test('rejected retry $status preserves the original attempt', () async {
      var posts = 0;
      var lookups = 0;
      late String original;
      final f = Fixture((request) async {
        if (request.method == 'POST') {
          if (++posts == 1) {
            original = request.body;
            throw http.ClientException('Response lost');
          }
          expect(request.body, original);
          return response(status, switch (status) {
            401 => 'AUTHENTICATION_REQUIRED',
            403 => 'PERMISSION_DENIED',
            409 => 'STATE_CONFLICT',
            _ => 'RATE_LIMITED',
          });
        }
        if (++lookups == 1) return response(404, 'NOT_FOUND');
        return response(
          200,
          receipt((jsonDecode(original) as Map)['operation_id'], id(4), 3),
        );
      });
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      await controller.start(f.create());
      await controller.consultReceipt();
      await controller.retry();
      expect(controller.state, CorrectionWriteState.uncertain);
      await controller.start(f.create());
      expect(posts, 2);
      await controller.consultReceipt();
      expect(controller.state, CorrectionWriteState.confirmed);
    });
  }

  test('rejects malformed and duplicate historical changes', () {
    final valid = row()['proposed_changes']! as List<Object?>;
    for (final changes in [
      [valid.first, valid.first],
      [
        {
          'field': 'crias',
          'value': [
            {'animal_id': id(6), 'sexo': 'FEMALE'},
          ],
        },
      ],
      [
        {'field': 'fecha_efectiva', 'value': false},
      ],
    ]) {
      expect(
        CorrectionRequest.tryParse({
          ...row(),
          'proposed_changes': changes,
        }, id(2)),
        isNull,
      );
    }
    expect(CorrectionRequest.tryParse(row(), id(2)), isNotNull);
  });

  test('rejects a truncated last page', () async {
    final f = Fixture(
      (_) async => response(200, [row()], meta: pagination(2, 22)),
    );
    await expectLater(
      f.service.list(page: 2),
      throwsA(isA<CorrectionFailure>()),
    );
  });

  test('version and state conflicts explain different next steps', () {
    CorrectionFailure failure(String code) => CorrectionFailure.fromApi(
      ApiNormalizedError(
        statusCode: 409,
        code: code,
        message: '',
        details: const [],
        requestId: 'test',
      ),
    );
    expect(failure('VERSION_CONFLICT').message, contains('versión vigente'));
    expect(failure('STATE_CONFLICT').message, contains('estado autorizado'));
    expect(failure('IDEMPOTENCY_CONFLICT').message, contains('identificador'));
  });
  test('parses the four states and independent versions', () {
    for (final state in CorrectionStatus.values) {
      final parsed = CorrectionRequest.tryParse(row(status: state), id(2))!;
      expect(parsed.status, state);
      expect(parsed.targetBirthVersion, 7);
      expect(parsed.currentBirthVersion, 9);
      expect(parsed.requestVersion, 3);
      expect((parsed.changes.last.value as List).single['base_version'], 12);
      expect(parsed.canCancel(id(1)), state == CorrectionStatus.pending);
      expect(parsed.canCancel(id(11)), isFalse);
    }
    expect(CorrectionRequest.tryParse(row(), id(21)), isNull);
    expect(
      CorrectionRequest.tryParse({...row(), 'status': 'UNKNOWN'}, id(2)),
      isNull,
    );
  });

  test(
    'lists and reads a real contract page under the authorized ranch',
    () async {
      final f = Fixture((request) async {
        expect(request.headers['authorization'], 'Bearer test-token');
        expect(
          request.url.path,
          startsWith('/api/v1/ranches/${id(2)}/correction-requests/'),
        );
        final query = request.url.queryParameters;
        if (query.isEmpty) return response(200, row());
        expect(query['kind'], birthCorrectionKind);
        expect(query['page_size'], '20');
        return query['page'] == '2'
            ? response(200, [row()], meta: pagination(2, 21))
            : response(
                200,
                List.generate(20, (index) => row(request: index + 20)),
                meta: pagination(1, 21),
              );
      });
      expect((await f.service.list()).pagination.hasNext, isTrue);
      expect((await f.service.list(page: 2)).requests.single.id, id(4));
      expect((await f.service.detail(id(4))).id, id(4));
    },
  );

  test(
    'rejects records returned for another ranch or another detail ID',
    () async {
      final f = Fixture(
        (request) async => request.url.hasQuery
            ? response(200, [row(ranch: 70)], meta: pagination(1, 1))
            : response(200, row(request: 70)),
      );
      await expectLater(f.service.list(), throwsA(isA<CorrectionFailure>()));
      await expectLater(
        f.service.detail(id(4)),
        throwsA(isA<CorrectionFailure>()),
      );
    },
  );

  test('serializes a typed creation and validates scope, fields, reason and evidence', () async {
    final f = Fixture((request) async {
      final payload = body(request);
      expect(payload, {
        'operation_id': isA<String>(),
        'kind': birthCorrectionKind,
        'resource_id': id(5),
        'resource_version': 7,
        'proposed_changes': [
          {
            'field': 'crias',
            'value': [
              {'animal_id': id(6), 'base_version': 12, 'sexo': 'FEMALE'},
            ],
          },
        ],
        'motivo': reason,
        'evidence_ids': [id(8)],
      });
      return response(
        201,
        row(evidence: true),
        meta: {'receipt': receipt(payload['operation_id'], id(4), 3)},
      );
    });
    final changes = [
      BirthChange('crias', [
        {'animal_id': id(6), 'base_version': 12, 'sexo': 'FEMALE'},
      ]),
    ];
    final birth = f.birth;
    final failure = throwsA(isA<CorrectionFailure>());
    expect(
      () => f.service.create(
        birth: birth,
        changes: changes,
        reason: 'Corto',
        evidenceIds: [id(8)],
      ),
      failure,
    );
    expect(
      () => f.service.create(
        birth: birth,
        changes: [],
        reason: reason,
        evidenceIds: [id(8)],
      ),
      failure,
    );
    expect(
      () => f.service.create(
        birth: birth,
        changes: changes,
        reason: reason,
        evidenceIds: [id(18)],
      ),
      failure,
    );
    expect(
      () => f.service.create(birth: birth, changes: changes, reason: reason),
      failure,
    );
    expect(
      validBirthChanges([BirthChange('fecha_efectiva', '2026-02-30')], {}),
      isFalse,
    );
    expect(validBirthChanges(changes, {id(6): 7}), isFalse);
    final controller = CorrectionWriteController(f.service);
    addTearDown(controller.dispose);
    await controller.start(
      f.service.create(
        birth: birth,
        changes: changes,
        reason: ' $reason ',
        evidenceIds: [id(8)],
      ),
    );
    expect(controller.state, CorrectionWriteState.confirmed);
  });

  test(
    'uploads multipart evidence and binds its proof to the original birth',
    () async {
      final image = ProcessedEvidenceImage.png(Uint8List.fromList([1, 2, 3]));
      late String uploaded;
      final f = Fixture((request) async {
        if (request.url.path.endsWith('/files/')) {
          String field(String name) =>
              RegExp('name="$name"\\r\\n\\r\\n([^\\r]+)')
                  .firstMatch(request.body)!
                  .group(1)!;
          expect(
            request.headers['content-type'],
            startsWith('multipart/form-data'),
          );
          expect(field('resource_id'), id(5));
          expect(field('purpose'), 'CORRECTION');
          expect(field('sha256'), image.hash);
          uploaded = field('file_id');
          return response(
            201,
            {'id': uploaded, 'status': 'AVAILABLE', 'version': 2},
            meta: {'receipt': receipt(field('operation_id'), uploaded, 2)},
          );
        }
        final payload = body(request);
        expect(payload['evidence_ids'], [uploaded]);
        return response(400, 'VALIDATION_ERROR');
      });
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      final birth = f.birth;
      await controller.start(f.service.upload(birth, image));
      final proof = controller.evidence!;
      final changes = [BirthChange('fecha_efectiva', '2026-11-16')];
      expect(
        () => f.service.create(
          birth: AuthorizedBirth(
            identity: birth.identity,
            birthId: id(55),
            version: birth.version,
          ),
          changes: changes,
          reason: reason,
          uploads: [proof],
        ),
        throwsA(isA<CorrectionFailure>()),
      );
      final creation = CorrectionWriteController(f.service);
      addTearDown(creation.dispose);
      await creation.start(
        f.service.create(
          birth: f.birth,
          changes: changes,
          reason: reason,
          uploads: [proof],
        ),
      );
      expect(creation.state, CorrectionWriteState.failed);
      f.authorization.value = null;
      expect(controller.evidence, isNull);
      expect(
        () => f.service.create(
          birth: birth,
          changes: changes,
          reason: reason,
          uploads: [proof],
        ),
        throwsA(isA<CorrectionFailure>()),
      );
    },
  );

  test(
    'cancellation only sends own pending request and uses its version',
    () async {
      final f = Fixture((request) async {
        expect(request.url.path, endsWith('/${id(4)}/cancel/'));
        expect(body(request)['base_version'], 3);
        return response(
          200,
          row(status: CorrectionStatus.cancelled, version: 4),
          meta: {'receipt': receipt(body(request)['operation_id'], id(4), 4)},
        );
      });
      for (final state in CorrectionStatus.values.where(
        (s) => s != CorrectionStatus.pending,
      )) {
        final parsed = CorrectionRequest.tryParse(row(status: state), id(2))!;
        expect(
          () => f.service.cancel(parsed, justification),
          throwsA(isA<CorrectionFailure>()),
        );
      }
      final other = CorrectionRequest.tryParse(row(requester: 11), id(2))!;
      expect(
        () => f.service.cancel(other, reason),
        throwsA(isA<CorrectionFailure>()),
      );
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      await controller.start(f.service.cancel(f.request, reason));
      expect(controller.state, CorrectionWriteState.confirmed);
    },
  );

  test('offline start and lost response never schedule a send; explicit retry is identical', () async {
    final posts = <http.Request>[];
    var gets = 0;
    final inFlight = Completer<http.Response>();
    final dispatched = Completer<void>();
    final f = Fixture((request) async {
      if (request.method == 'GET') {
        gets++;
        expect(
          request.url.path,
          endsWith('/${body(posts.single)['operation_id']}/'),
        );
        return response(404, 'NOT_FOUND');
      }
      posts.add(request);
      if (posts.length == 1) {
        dispatched.complete();
        return inFlight.future;
      }
      return response(409, 'VERSION_CONFLICT');
    });
    final controller = CorrectionWriteController(f.service);
    addTearDown(controller.dispose);
    f.online = false;
    await controller.start(f.create());
    expect(posts, isEmpty);
    f.online = true;
    final first = controller.start(f.create());
    await dispatched.future;
    await controller.start(f.create());
    f.online = false;
    inFlight.completeError(http.ClientException('Connection lost'));
    await first;
    expect(posts, hasLength(1));
    expect(controller.state, CorrectionWriteState.uncertain);
    final reopened = CorrectionWriteController(f.service);
    addTearDown(reopened.dispose);
    expect(reopened.state, CorrectionWriteState.idle);
    await reopened.consultReceipt();
    await reopened.retry();
    await controller.consultReceipt();
    f.online = true;
    await controller.retry();
    expect(gets, 0);
    expect(posts, hasLength(1));
    await controller.consultReceipt();
    expect(gets, 1);
    expect(controller.state, CorrectionWriteState.uncertain);
    await controller.retry();
    expect(posts, hasLength(2));
    expect(posts.last.body, posts.first.body);
    expect(controller.state, CorrectionWriteState.uncertain);
  });

  test(
    'recovers a confirmed creation with the original ID and no second POST',
    () async {
      late String operation;
      var posts = 0;
      final f = Fixture((request) async {
        if (request.method == 'POST') {
          posts++;
          operation = body(request)['operation_id']! as String;
          throw http.ClientException('Response lost after acceptance');
        }
        expect(request.url.path, '/api/v1/sync/operations/$operation/');
        return response(200, receipt(operation, id(4), 3));
      });
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      await controller.start(f.create());
      await controller.consultReceipt();
      expect(controller.state, CorrectionWriteState.confirmed);
      expect(controller.resourceId, id(4));
      await controller.retry();
      expect(posts, 1);
    },
  );

  test('revocation during credential lookup prevents handing credentials to transport', () async {
    final token = Completer<String?>();
    final f = Fixture(
      (_) async => fail('Transport must not receive a request'),
      token: () => token.future,
    );
    final controller = CorrectionWriteController(f.service);
    addTearDown(controller.dispose);
    final work = controller.start(f.create());
    f.authorization.value = null;
    token.complete('stale-token');
    await work;
    expect(controller.state, CorrectionWriteState.invalidated);
  });

  for (final field in [
    'account',
    'ranch',
    'session',
    'generation',
    'affiliation',
  ]) {
    test('late response is discarded after a change in $field', () async {
      final pending = Completer<http.Response>();
      final sent = Completer<http.Request>();
      final f = Fixture((request) {
        sent.complete(request);
        return pending.future;
      });
      final controller = CorrectionWriteController(f.service);
      addTearDown(controller.dispose);
      final work = controller.start(f.create());
      final request = await sent.future;
      final snapshot = f.authorization.value!;
      f.authorization.value = (
        accountId: field == 'account' ? id(10) : snapshot.accountId,
        ranchId: field == 'ranch' ? id(10) : snapshot.ranchId,
        affiliationId: field == 'affiliation' ? id(10) : snapshot.affiliationId,
        session: field == 'session' ? Object() : snapshot.session,
        generation: field == 'generation' ? 2 : snapshot.generation,
      );
      f.authorization.value = snapshot;
      pending.complete(
        response(
          201,
          row(),
          meta: {'receipt': receipt(body(request)['operation_id'], id(4), 3)},
        ),
      );
      await work;
      expect(controller.state, CorrectionWriteState.invalidated);
      expect(controller.resourceId, isNull);
      await expectLater(f.service.list(), throwsA(isA<CorrectionFailure>()));
    });
  }

  testWidgets(
    'detail shows each state, versions and authorization-sensitive cancellation',
    (tester) async {
      const states = CorrectionStatus.values;
      for (var i = 0; i < states.length; i++) {
        final f = Fixture(
          (_) async => response(200, row(status: states[i], requester: 10)),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: CorrectionDetailPage(
              key: ValueKey(i),
              service: f.service,
              id: id(4),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(states[i].label), findsOneWidget);
        expect(find.text('Versión objetivo del parto'), findsOneWidget);
        expect(find.text('Versión actual del parto'), findsOneWidget);
        expect(find.text(title), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('409 on cancellation reloads the resolved request', (
    tester,
  ) async {
    var posts = 0;
    final f = Fixture((request) async {
      if (request.method == 'POST') {
        posts++;
        expect(body(request)['base_version'], 3);
        return response(409, 'STATE_CONFLICT');
      }
      return response(
        200,
        row(
          status: posts == 0
              ? CorrectionStatus.pending
              : CorrectionStatus.approved,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CorrectionDetailPage(service: f.service, id: id(4)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text(title), 300);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), justification);
    await tester.tap(find.text('Confirmar cancelación'));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(find.text('Aprobada'), findsOneWidget);
    expect(find.text(title), findsNothing);
    expect(find.text('Cancelación confirmada.'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('form is unavailable to a different authorized generation', (
    tester,
  ) async {
    final f = Fixture((_) async => fail('No requests expected'));
    final birth = f.birth;
    await tester.pumpWidget(
      MaterialApp(
        home: CorrectionFormPage(service: f.service, birth: birth),
      ),
    );
    expect(find.text('Versión objetivo del parto · 7'), findsOneWidget);
    f.authorization.value = null;
    await tester.pumpAndSettle();
    expect(
      find.text('Se requiere un parto autorizado y versionado.'),
      findsOneWidget,
    );
    expect(find.text('Enviar solicitud'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('creation confirms a request without sending an animal write', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final f = Fixture((request) async {
      requests.add(request);
      expect(body(request)['resource_version'], 7);
      return response(
        201,
        row(),
        meta: {'receipt': receipt(body(request)['operation_id'], id(4), 3)},
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CorrectionFormPage(service: f.service, birth: f.birth),
      ),
    );
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '2026-11-16');
    await tester.enterText(fields.at(1), reason);
    await tester.enterText(fields.at(2), justification);
    await tester.ensureVisible(find.text('Enviar solicitud'));
    await tester.tap(find.text('Enviar solicitud'));
    await tester.pumpAndSettle();
    expect(find.text('Creación de la solicitud confirmada.'), findsOneWidget);
    expect(requests.single.method, 'POST');
    expect(
      requests.single.url.path,
      '/api/v1/ranches/${id(2)}/correction-requests/',
    );
    expect(
      find.textContaining('Versión objetivo del parto · 7'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'default navigation keeps correction creation and listing closed',
    (tester) async {
      await tester.pumpWidget(const OviApp(requireSignIn: false));
      await tester.pumpAndSettle();
      expect(find.byType(CorrectionFormPage), findsNothing);
      expect(find.byType(CorrectionRequestsPage), findsNothing);
      expect(find.text('Solicitar corrección de parto'), findsNothing);
    },
  );

  testWidgets('account and animal tabs do not expose correction routes', (
    tester,
  ) async {
    final session = animalSession(permissions: const {'animals.view'});
    addTearDown(session.dispose);
    await pumpOviApp(tester, session: session);
    for (final tab in [
      'Cuenta y rancho',
      'Animales',
      'Inicio',
      'Sincronización',
    ]) {
      await tester.tap(find.text(tab).first);
      await tester.pumpAndSettle();
      expect(find.text('Solicitudes de corrección'), findsNothing);
      expect(find.text('Solicitar corrección de parto'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'double confirmation dispatches once and another detail ignores its late result',
    (tester) async {
      final retained = Completer<http.Response>();
      var posts = 0;
      late Object? operation;
      final f = Fixture((request) async {
        if (request.method == 'POST') {
          posts++;
          operation = body(request)['operation_id'];
          return retained.future;
        }
        return request.url.path.endsWith('/${id(9)}/')
            ? response(200, row(request: 9, status: CorrectionStatus.rejected))
            : response(200, row());
      });
      Widget detail(int number) => MaterialApp(
        home: CorrectionDetailPage(
          key: ValueKey(number),
          service: f.service,
          id: id(number),
        ),
      );
      await tester.pumpWidget(detail(4));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(title), 300);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), justification);
      final confirm = find.text('Confirmar cancelación');
      await tester.tap(confirm);
      await tester.tap(confirm, warnIfMissed: false);
      await tester.pump();
      expect(posts, 1);
      await tester.pumpWidget(detail(9));
      await tester.pumpAndSettle();
      expect(find.text('Rechazada'), findsOneWidget);
      retained.complete(
        response(
          200,
          row(status: CorrectionStatus.cancelled, version: 4),
          meta: {'receipt': receipt(operation, id(4), 4)},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rechazada'), findsOneWidget);
      expect(find.text('Cancelación confirmada.'), findsNothing);
      expect(posts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
