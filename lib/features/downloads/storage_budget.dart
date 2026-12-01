enum SizeEvidence { estimated, measured, unknown }

/// All sizes are bytes. The bound keeps arithmetic exact on Dart web too.
final class ByteSize {
  static const maxExactBytes = 9007199254740991;

  factory ByteSize.estimated(int bytes) =>
      ByteSize._(_validate(bytes), SizeEvidence.estimated);
  factory ByteSize.measured(int bytes) =>
      ByteSize._(_validate(bytes), SizeEvidence.measured);
  const ByteSize.unknown() : this._(null, SizeEvidence.unknown);

  const ByteSize._(this.bytes, this.evidence);

  final int? bytes;
  final SizeEvidence evidence;

  static int _validate(int value) =>
      RangeError.checkValueInInterval(value, 0, maxExactBytes, 'bytes');

  static ByteSize total(Iterable<ByteSize> items) {
    var bytes = 0;
    var estimated = false;
    var unknown = false;
    for (final item in items) {
      final size = item.bytes;
      if (size == null) {
        unknown = true;
        continue;
      }
      if (size > maxExactBytes - bytes) {
        throw RangeError('El total de bytes excede el rango exacto.');
      }
      bytes += size;
      estimated |= item.evidence == SizeEvidence.estimated;
    }
    if (unknown) return const ByteSize.unknown();
    return estimated ? ByteSize.estimated(bytes) : ByteSize.measured(bytes);
  }
}

enum StorageCapacity { sufficient, insufficient, unknown }

final class StorageBudget {
  StorageBudget({
    required ByteSize activeCopy,
    required ByteSize records,
    required ByteSize photos,
    required ByteSize temporary,
    required this.freeSpace,
  }) : additional = ByteSize.total([records, photos, temporary]),
       peak = ByteSize.total([activeCopy, records, photos, temporary]);

  /// The current volume's free bytes after accounting for the active copy.
  final ByteSize freeSpace;
  final ByteSize additional;
  final ByteSize peak;

  /// A planning result, not authorization to start a download.
  StorageCapacity get capacity {
    final required = additional.bytes;
    if (freeSpace.evidence != SizeEvidence.measured || required == null) {
      return StorageCapacity.unknown;
    }
    return required <= freeSpace.bytes!
        ? StorageCapacity.sufficient
        : StorageCapacity.insufficient;
  }
}
