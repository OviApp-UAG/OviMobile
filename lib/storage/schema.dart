import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'migrations.dart';

/// Migraciones del almacenamiento local, en orden. La posición `i` lleva el
/// esquema a la versión `i + 1`.
///
/// Para cambiar el esquema **agrega** una migración al final; nunca edites
/// una que ya se publicó (ver README, «Cómo agregar una migración»).
const List<Migration> schemaMigrations = [
  Migration(1, _createV1),
  Migration(2, _createCaptureIntents),
  Migration(3, _createDeliveryTables),
  Migration(4, _createAnimalConsultations),
];

Future<void> _createAnimalConsultations(Transaction txn) => txn.execute('''
CREATE TABLE animal_consultations (
  ranch_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  grant_id TEXT NOT NULL,
  cache_key TEXT NOT NULL,
  payload TEXT NOT NULL,
  PRIMARY KEY (ranch_id, device_id, grant_id, cache_key)
)''');

/// Versión de esquema que conoce esta compilación.
int get currentSchemaVersion => schemaMigrations.length;

Future<void> _createDeliveryTables(Transaction txn) async {
  await txn.execute('''
CREATE TABLE delivery_photos (
  file_id TEXT PRIMARY KEY NOT NULL,
  upload_id TEXT UNIQUE NOT NULL,
  operation_id TEXT NOT NULL REFERENCES operations(operation_id) ON DELETE CASCADE,
  sha256 TEXT NOT NULL,
  bytes BLOB,
  receipt_status TEXT,
  received_at TEXT,
  CHECK((bytes IS NOT NULL AND length(bytes) BETWEEN 1 AND 5000000)
     OR (bytes IS NULL AND receipt_status IS NOT NULL AND received_at IS NOT NULL))
)''');
  await txn.execute(
    'CREATE INDEX delivery_photos_capture ON delivery_photos(operation_id)',
  );
  await txn.execute('''
CREATE TABLE delivery_metadata (
  operation_id TEXT PRIMARY KEY NOT NULL REFERENCES operations(operation_id) ON DELETE CASCADE,
  restricted INTEGER NOT NULL DEFAULT 0 CHECK(restricted IN (0,1)),
  client_refs TEXT NOT NULL DEFAULT '{}'
)''');
  await txn.execute('''
CREATE TABLE withdrawn_grants (
  authorization_ref TEXT NOT NULL,
  device_id TEXT NOT NULL,
  ranch_id TEXT NOT NULL DEFAULT '',
  PRIMARY KEY(authorization_ref, device_id, ranch_id)
)''');
  await txn.execute('''
CREATE TABLE offline_grants (
  device_id TEXT PRIMARY KEY NOT NULL,
  grant_id TEXT NOT NULL,
  server_reference_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  boot_id TEXT NOT NULL,
  elapsed_us INTEGER NOT NULL,
  permissions TEXT NOT NULL
)''');
  await txn.execute(
    'CREATE VIEW visible_operations AS SELECT o.rowid AS rowid, o.* FROM operations o '
    'WHERE NOT EXISTS (SELECT 1 FROM withdrawn_grants w '
    "WHERE (w.ranch_id = '' OR w.ranch_id = o.ranch_id) AND w.device_id = o.device_id AND w.authorization_ref = o.authorization_ref)",
  );
  await txn.execute(
    'CREATE TABLE draft_grants (draft_id TEXT PRIMARY KEY REFERENCES drafts(draft_id) '
    'ON DELETE CASCADE, device_id TEXT NOT NULL, authorization_ref TEXT NOT NULL)',
  );
  await txn.execute(
    'CREATE TABLE download_grants (download_id TEXT PRIMARY KEY REFERENCES download_packages(download_id) '
    'ON DELETE CASCADE, device_id TEXT NOT NULL, authorization_ref TEXT NOT NULL)',
  );
  await txn.execute(
    'CREATE VIEW visible_downloads AS SELECT p.* FROM download_packages p '
    'LEFT JOIN download_grants g ON p.download_id = g.download_id WHERE NOT EXISTS '
    "(SELECT 1 FROM withdrawn_grants w WHERE (w.ranch_id = '' OR w.ranch_id = p.ranch_id) AND (g.download_id IS NULL OR "
    '(w.device_id = g.device_id AND w.authorization_ref = g.authorization_ref)))',
  );
  await txn.execute(
    'CREATE VIEW visible_drafts AS SELECT d.rowid AS rowid, d.* FROM drafts d '
    'LEFT JOIN draft_grants g ON g.draft_id = d.draft_id WHERE NOT EXISTS '
    "(SELECT 1 FROM withdrawn_grants w WHERE (w.ranch_id = '' OR w.ranch_id = d.ranch_id) AND (g.draft_id IS NULL OR "
    '(w.device_id = g.device_id AND w.authorization_ref = g.authorization_ref)))',
  );
}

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

/// The capture fingerprint stores a digest only. Its input representation
/// will be defined by the promotion API. Retention after ordinary queue
/// purges, revocation or account deletion requires an explicit policy.
Future<void> _createCaptureIntents(Transaction txn) async {
  await txn.execute('''
CREATE TABLE capture_intents (
  intent_id TEXT PRIMARY KEY NOT NULL CHECK (length(trim(intent_id)) > 0),
  account_id TEXT NOT NULL CHECK (length(trim(account_id)) > 0),
  device_id TEXT NOT NULL CHECK (length(trim(device_id)) > 0),
  ranch_id TEXT NOT NULL CHECK (length(trim(ranch_id)) > 0),
  section TEXT NOT NULL CHECK (length(trim(section)) > 0),
  draft_id TEXT UNIQUE CHECK (draft_id IS NULL OR length(trim(draft_id)) > 0),
  state TEXT NOT NULL DEFAULT 'PENDING',
  operation_id TEXT UNIQUE,
  capture_fingerprint TEXT,
  CHECK (
    (state = 'PENDING' AND operation_id IS NULL AND capture_fingerprint IS NULL)
    OR (
      state = 'PROMOTED'
      AND operation_id IS NOT NULL
      AND length(operation_id) = 36
      AND length(replace(operation_id, '-', '')) = 32
      AND operation_id NOT GLOB '*[^0-9a-f-]*'
      AND substr(operation_id, 9, 1) = '-'
      AND substr(operation_id, 14, 2) = '-4'
      AND substr(operation_id, 19, 1) = '-'
      AND substr(operation_id, 20, 1) GLOB '[89ab]'
      AND substr(operation_id, 24, 1) = '-'
      AND capture_fingerprint IS NOT NULL
      AND length(capture_fingerprint) = 64
      AND capture_fingerprint NOT GLOB '*[^0-9a-f]*'
    )
  )
)''');
  // References are checked on binding. They remain available after the
  // referenced rows are removed, without cascading deletion or blocking purges.
  await txn.execute('''
CREATE TRIGGER capture_intents_validate_insert
BEFORE INSERT ON capture_intents
WHEN NEW.state <> 'PENDING'
  OR NOT EXISTS (SELECT 1 FROM meta
    WHERE key = 'account_id' AND value = NEW.account_id)
  OR (NEW.draft_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM drafts
    WHERE draft_id = NEW.draft_id AND ranch_id = NEW.ranch_id))
BEGIN
  SELECT RAISE(ABORT, 'Invalid capture intent origin');
END''');
  await txn.execute('''
CREATE TRIGGER capture_intents_validate_update
BEFORE UPDATE ON capture_intents
WHEN OLD.state <> 'PENDING' OR NEW.state <> 'PROMOTED'
  OR NEW.intent_id IS NOT OLD.intent_id OR NEW.account_id IS NOT OLD.account_id
  OR NEW.device_id IS NOT OLD.device_id OR NEW.ranch_id IS NOT OLD.ranch_id
  OR NEW.section IS NOT OLD.section OR NEW.draft_id IS NOT OLD.draft_id
  OR NOT EXISTS (SELECT 1 FROM operations WHERE operation_id = NEW.operation_id
    AND ranch_id = OLD.ranch_id AND device_id = OLD.device_id)
BEGIN
  SELECT RAISE(ABORT, 'Invalid capture intent promotion');
END''');
}
