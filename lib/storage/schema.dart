import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'migrations.dart';

/// Migraciones del almacenamiento local, en orden. La posición `i` lleva el
/// esquema a la versión `i + 1`.
///
/// Para cambiar el esquema **agrega** una migración al final; nunca edites
/// una que ya se publicó (ver README, «Cómo agregar una migración»).
const List<Migration> schemaMigrations = [Migration(1, _createV1)];

/// Versión de esquema que conoce esta compilación.
int get currentSchemaVersion => schemaMigrations.length;

/// Esquema 1.
///
/// - Todo registro de negocio lleva `ranch_id NOT NULL`.
/// - JSON se guarda como TEXT; instantes en UTC con formato RFC 3339.
/// - La tabla `meta` es invariante entre versiones: guarda la cuenta dueña
///   del archivo y se lee antes de migrar.
/// - Nunca se guardan tokens, contraseñas ni la clave de la base.
Future<void> _createV1(Transaction txn) async {
  await txn.execute('''
CREATE TABLE meta (
  key TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL
)''');

  // Cola de capturas (ADR-005).
  await txn.execute('''
CREATE TABLE operations (
  operation_id TEXT PRIMARY KEY NOT NULL CHECK (length(operation_id) > 0),
  ranch_id TEXT NOT NULL CHECK (length(ranch_id) > 0),
  device_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (length(kind) > 0),
  resource_id TEXT,
  base_version INTEGER CHECK (base_version IS NULL OR base_version > 0),
  supersedes_operation_id TEXT,
  effective_date TEXT,
  authorization_ref TEXT,
  capture_context TEXT,
  payload TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('ON_DEVICE', 'SENDING', 'CONFIRMED',
    'EVIDENCE_PENDING', 'UNDER_REVIEW', 'CONFLICT', 'REJECTED')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (operation_id, ranch_id)
)''');
  await txn.execute(
    'CREATE INDEX operations_ranch_state ON operations (ranch_id, state)',
  );
  // Defensa en la propia base: solo una operación confirmada puede salir de
  // la cola. Un pendiente, rechazo o conflicto nunca se borra.
  await txn.execute('''
CREATE TRIGGER operations_keep_unconfirmed
BEFORE DELETE ON operations
WHEN OLD.state <> 'CONFIRMED'
BEGIN
  SELECT RAISE(ABORT, 'Una operación sin confirmar no se puede borrar');
END''');

  // Acuses del servidor (ADR-005). Enlazados a su operación y a su rancho.
  await txn.execute('''
CREATE TABLE receipts (
  operation_id TEXT PRIMARY KEY NOT NULL,
  ranch_id TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('CONFIRMED', 'EVIDENCE_PENDING',
    'UNDER_REVIEW', 'CONFLICT', 'REJECTED')),
  received_at TEXT NOT NULL,
  resource_id TEXT,
  resource_version INTEGER,
  error_code TEXT,
  error_message TEXT,
  stored_at TEXT NOT NULL,
  FOREIGN KEY (operation_id, ranch_id)
    REFERENCES operations (operation_id, ranch_id)
)''');

  // Borradores: capturas que la persona aún no confirma; no son cola.
  await txn.execute('''
CREATE TABLE drafts (
  draft_id TEXT PRIMARY KEY NOT NULL CHECK (length(draft_id) > 0),
  ranch_id TEXT NOT NULL CHECK (length(ranch_id) > 0),
  kind TEXT NOT NULL CHECK (length(kind) > 0),
  payload TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)''');
  await txn.execute('CREATE INDEX drafts_ranch ON drafts (ranch_id)');

  // Copias de consulta (ADR-007). Separadas de la cola: retirarlas no toca
  // operaciones, acuses ni borradores.
  await txn.execute('''
CREATE TABLE download_packages (
  download_id TEXT PRIMARY KEY NOT NULL CHECK (length(download_id) > 0),
  ranch_id TEXT NOT NULL CHECK (length(ranch_id) > 0),
  schema_version INTEGER NOT NULL,
  as_of TEXT NOT NULL,
  offline_expires_at TEXT,
  status TEXT NOT NULL CHECK (status IN ('STAGING', 'ACTIVE')),
  manifest TEXT NOT NULL,
  created_at TEXT NOT NULL,
  activated_at TEXT,
  UNIQUE (download_id, ranch_id)
)''');
  // A lo sumo una copia activa por rancho.
  await txn.execute('''
CREATE UNIQUE INDEX download_packages_one_active
ON download_packages (ranch_id) WHERE status = 'ACTIVE' ''');

  await txn.execute('''
CREATE TABLE download_records (
  download_id TEXT NOT NULL,
  section TEXT NOT NULL,
  resource_id TEXT NOT NULL,
  ranch_id TEXT NOT NULL,
  resource_version INTEGER,
  payload TEXT NOT NULL,
  PRIMARY KEY (download_id, section, resource_id),
  FOREIGN KEY (download_id, ranch_id)
    REFERENCES download_packages (download_id, ranch_id) ON DELETE CASCADE
)''');
  await txn.execute(
    'CREATE INDEX download_records_ranch ON download_records '
    '(ranch_id, download_id, section)',
  );
}
