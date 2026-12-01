import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/downloads/storage_budget.dart';

StorageBudget budget(ByteSize free, {ByteSize? photos}) => StorageBudget(
  activeCopy: ByteSize.measured(30),
  records: ByteSize.estimated(80),
  photos: photos ?? ByteSize.estimated(200 * 5000000),
  temporary: ByteSize.measured(20),
  freeSpace: free,
);

void main() {
  test('200 fotos de 5 MB y coexistencia con la copia activa', () {
    final result = budget(ByteSize.measured(1000000100));
    expect(result.additional.bytes, 1000000100);
    expect(result.additional.evidence, SizeEvidence.estimated);
    expect(result.peak.bytes, 1000000130);
    expect(result.capacity, StorageCapacity.sufficient);
    expect(
      budget(ByteSize.measured(1000000099)).capacity,
      StorageCapacity.insufficient,
    );
  });

  test('una estimacion de espacio libre no es una medicion', () {
    expect(
      budget(ByteSize.estimated(1000000100)).capacity,
      StorageCapacity.unknown,
    );
    expect(budget(const ByteSize.unknown()).capacity, StorageCapacity.unknown);
    final unknown = budget(
      ByteSize.measured(1000000100),
      photos: const ByteSize.unknown(),
    );
    expect(unknown.additional.evidence, SizeEvidence.unknown);
    expect(unknown.peak.bytes, isNull);
    expect(unknown.capacity, StorageCapacity.unknown);
  });

  test('limites exactos y rechazo de entradas invalidas', () {
    const max = ByteSize.maxExactBytes;
    expect(
      ByteSize.total([ByteSize.measured(max), ByteSize.measured(0)]).bytes,
      max,
    );
    expect(() => ByteSize.estimated(-1), throwsRangeError);
    expect(() => ByteSize.measured(max + 1), throwsRangeError);
    expect(
      () => ByteSize.total([ByteSize.measured(max), ByteSize.measured(1)]),
      throwsRangeError,
    );
  });
}
