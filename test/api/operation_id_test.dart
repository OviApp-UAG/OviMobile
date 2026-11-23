import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/api/operation_id.dart';

final _uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  group('newOperationId', () {
    test('tiene forma de UUID en minúsculas con 36 caracteres', () {
      final id = newOperationId();
      expect(id, hasLength(36));
      expect(id, id.toLowerCase());
      expect(id.split('-').map((p) => p.length), [8, 4, 4, 4, 12]);
    });

    test('versión 4 y variante RFC 9562 en muchas llamadas', () {
      for (var i = 0; i < 2000; i++) {
        final id = newOperationId();
        expect(_uuidV4.hasMatch(id), isTrue, reason: id);
        final hex = id.replaceAll('-', '');
        expect(int.parse(hex[12], radix: 16), 4);
        expect(int.parse(hex[16], radix: 16) & 0xc, 0x8);
      }
    });

    test('no se repite en muchas llamadas', () {
      final ids = {for (var i = 0; i < 10000; i++) newOperationId()};
      expect(ids, hasLength(10000));
    });

    test('los bits aleatorios varían en todas las posiciones libres', () {
      // Cada dígito hexadecimal que no fija versión toma más de un valor.
      final seen = List.generate(32, (_) => <String>{});
      for (var i = 0; i < 500; i++) {
        final hex = newOperationId().replaceAll('-', '');
        for (var j = 0; j < 32; j++) {
          seen[j].add(hex[j]);
        }
      }
      for (var j = 0; j < 32; j++) {
        if (j == 12) {
          expect(seen[j], {'4'});
        } else {
          expect(seen[j].length, greaterThan(1), reason: 'posición $j');
        }
      }
    });
  });
}
