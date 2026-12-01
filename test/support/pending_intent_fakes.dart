// Doble en memoria del almacén de intenciones pendientes, exclusivo de las
// pruebas. Una misma instancia compartida entre dos montajes de la aplicación
// hace de «teléfono»: lo guardado sobrevive al «reinicio del proceso».

import 'package:ovimobile/storage/pending_intent_store.dart';

final class MemoryPendingIntentStore implements PendingIntentStore {
  /// Lo que hay guardado, por entrada.
  final Map<String, String> entries = {};

  /// Entradas escritas, en orden (incluye las que se sobrescriben).
  final List<String> writes = [];

  bool failReads = false;
  bool failWrites = false;
  bool failDeletes = false;

  @override
  Future<String?> read(String entry) async {
    if (failReads) throw Exception('lectura ficticia fallida');
    return entries[entry];
  }

  @override
  Future<void> write(String entry, String value) async {
    if (failWrites) throw Exception('escritura ficticia fallida');
    writes.add(value);
    entries[entry] = value;
  }

  @override
  Future<void> delete(String entry) async {
    if (failDeletes) throw Exception('borrado ficticio fallido');
    entries.remove(entry);
  }
}
