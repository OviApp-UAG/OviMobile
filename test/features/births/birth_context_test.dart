import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/features/births/birth_context.dart';
import 'package:ovimobile/features/births/birth_draft.dart';

import '../../support/fixtures.dart' show testConfig;

const mother = (
  scope: (accountId: 'account', ranchId: 'ranch-test'),
  id: 'mother-test',
  label: 'FOLIO-7',
);

http.Response _ok(Object data, [Map<String, Object?> meta = const {}]) =>
    http.Response(
      jsonEncode({
        'success': true,
        'data': data,
        'meta': {'request_id': 'qa', ...meta},
      }),
      200,
      headers: {'content-type': 'application/json', 'x-request-id': 'qa'},
    );

void main() {
  test(
    'usa el corte del inventario, el catálogo y las gestaciones de la madre',
    () async {
      final pages = <int>[];
      final api = ApiClient(
        config: testConfig,
        accessTokenProvider: () => 'token-qa',
        httpClient: MockClient((request) async {
          final path = request.url.path;
          final query = request.url.queryParameters;
          if (path.endsWith('/catalogs/')) {
            return _ok([
              {
                'kind': query['kind'],
                'code': 'ACTIVE',
                'version': 'v1',
                'label': 'Vigente',
              },
            ]);
          }
          if (path.endsWith('/animals/')) {
            expect(query, {'page_size': '1', 'folio': mother.label});
            return _ok(
              [
                {'id': mother.id, 'sexo': 'FEMALE'},
              ],
              {'fecha_corte': '2026-11-29'},
            );
          }
          expect(path, endsWith('/animals/${mother.id}/pregnancies/'));
          expect(query['status'], 'CONFIRMED');
          final page = int.parse(query['page']!);
          pages.add(page);
          return _ok(
            [
              {
                'id': 'gestation-$page',
                'madre_id': mother.id,
                'status': 'CONFIRMED',
                'created_at': '2026-11-21T00:00:00Z',
                'padre_sugerido': {
                  'tipo': 'PRESUMED',
                  'animal_id': 'sire',
                  'certeza': 'DOCUMENTED',
                },
              },
            ],
            {
              'pagination': {
                'page': page,
                'page_size': 1,
                'total_items': 2,
                'total_pages': 2,
                'has_next': page == 1,
                'has_previous': page == 2,
              },
            },
          );
        }),
      );
      final context = await loadBirthContext(api, mother, () => true);
      expect(context?.ranchDay, '2026-11-29');
      expect(context?.breeds, {'ACTIVE': 'Vigente'});
      expect(pages, [1, 2]);
      final pregnancy = context!.pregnancies.first;
      final draft = BirthDraft(
        scope: mother.scope,
        responsibleId: 'account',
        suggestionIsPresumed: true,
      )..changeOrigin(mother, pregnancy);
      draft.growTo(1);
      expect(draft.offspring.single.paternity, PaternityType.presumed);
      expect(pregnancy.certainty, PaternityCertainty.documented);
    },
  );

  test('una ficha retirada o de otra madre no habilita captura', () async {
    final requests = <String>[];
    final api = ApiClient(
      config: testConfig,
      accessTokenProvider: () => 'token-qa',
      httpClient: MockClient((request) async {
        requests.add(request.url.path);
        return _ok(
          [
            {'id': 'otra', 'sexo': 'FEMALE'},
          ],
          {'fecha_corte': '2026-11-29'},
        );
      }),
    );
    expect(await loadBirthContext(api, mother, () => true), isNull);
    expect(requests.where((path) => path.endsWith('/pregnancies/')), isEmpty);
  });
}
