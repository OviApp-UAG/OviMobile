import 'package:http/http.dart' as http;

import '../../api/api_client.dart';
import '../../api/api_result.dart';
import '../animals/animal_catalogs.dart';
import '../animals/animal_display.dart';
import '../animals/animal_fields.dart';
import '../animals/animal_service.dart';
import 'birth_draft.dart';

typedef BirthContext = ({
  String ranchDay,
  List<BirthPregnancy> pregnancies,
  Map<String, String> breeds,
  Map<String, String> colors,
});

Future<BirthContext?> loadBirthContext(
  ApiClient client,
  BirthMother mother,
  bool Function() isCurrent,
) async {
  try {
    final root = 'ranches/${mother.scope.ranchId}/animals';
    final results = await Future.wait([
      client.get(
        '$root/?page_size=1&folio=${Uri.encodeQueryComponent(mother.label)}',
        canSend: isCurrent,
      ),
      client.get('catalogs/?kind=BREED', canSend: isCurrent),
      client.get('catalogs/?kind=COLOR', canSend: isCurrent),
    ]);
    final inventory = results[0];
    if (!isCurrent() ||
        inventory is! ApiSuccess ||
        inventory.data is! List ||
        !(inventory.data! as List).whereType<Map<String, Object?>>().any(
          (row) => row['id'] == mother.id && row['sexo'] == 'FEMALE',
        )) {
      return null;
    }
    final cut = inventory.meta['fecha_corte'];
    final day = CalendarDate.tryParse(cut);
    if (day == null) return null;
    Map<String, String>? catalog(ApiResult result, CatalogKind kind) {
      if (result is! ApiSuccess) return null;
      final value = AnimalCatalog.tryParse(result.data, kind);
      return value == null
          ? null
          : {
              for (final entry in value.entriesForCapture(day))
                entry.code: entry.label,
            };
    }

    final breeds = catalog(results[1], CatalogKind.breed);
    final colors = catalog(results[2], CatalogKind.color);
    if (breeds == null || breeds.isEmpty || colors == null || colors.isEmpty) {
      return null;
    }
    final pregnancies = <BirthPregnancy>[];
    final seen = <String>{};
    for (var page = 1; isCurrent(); page++) {
      final reply = await client.get(
        '$root/${mother.id}/pregnancies/?status=CONFIRMED&page=$page',
        canSend: isCurrent,
      );
      if (!isCurrent() || reply is! ApiSuccess || reply.data is! List) {
        return null;
      }
      final rows = reply.data! as List;
      final pagination = AnimalPagination.tryParse(reply.meta['pagination']);
      if (pagination == null ||
          pagination.page != page ||
          rows.length > pagination.pageSize) {
        return null;
      }
      for (final row in rows) {
        if (row is! Map<String, Object?> ||
            row['madre_id'] != mother.id ||
            row['status'] != 'CONFIRMED' ||
            row['id'] is! String ||
            !seen.add(row['id']! as String)) {
          return null;
        }
        final date = row['created_at'];
        final label = date is String && date.length >= 10
            ? CalendarDate.tryParse(date.substring(0, 10))
            : null;
        final suggested = row['padre_sugerido'];
        final father =
            suggested is Map<String, Object?> &&
                suggested['tipo'] == 'PRESUMED' &&
                suggested['animal_id'] is String
            ? suggested
            : null;
        final certainty = switch (father?['certeza']) {
          'DOCUMENTED' => PaternityCertainty.documented,
          'DECLARED' => PaternityCertainty.declared,
          _ => null,
        };
        pregnancies.add((
          scope: mother.scope,
          id: row['id']! as String,
          motherId: mother.id,
          label: label == null
              ? 'Gestación confirmada'
              : 'Gestación confirmada · ${formatCalendarDate(label)}',
          fatherId: certainty == null ? null : father!['animal_id']! as String,
          fatherLabel: certainty == null ? null : 'Semental del empadre',
          certainty: certainty,
        ));
      }
      if (!pagination.hasNext) {
        return (
          ranchDay: cut! as String,
          pregnancies: pregnancies,
          breeds: breeds,
          colors: colors,
        );
      }
      if (rows.isEmpty) return null;
    }
  } on http.ClientException {
    return null;
  }
  return null;
}
