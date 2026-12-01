// Separate Dart library sharing the storage implementation for transaction tests.
// ignore: unnecessary_library_name
library ovimobile_storage;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqlite_api.dart';

import 'package:ovimobile/session/session_protection_ports.dart';
import 'package:ovimobile/api/api_client.dart';
import 'package:ovimobile/storage/queue_delivery.dart';
import 'package:ovimobile/storage/draft_sections.dart';
import 'package:ovimobile/storage/draft_repository.dart';
import 'package:ovimobile/storage/local_store_failure.dart';
import 'package:ovimobile/storage/migrations.dart';
import 'package:ovimobile/storage/operation_queue.dart';
import 'package:ovimobile/storage/schema.dart';
import 'package:ovimobile/storage/storage_admission.dart';
import 'package:ovimobile/storage/storage_clock.dart';

part '../../lib/storage/local_store_impl.dart';
part '../../lib/storage/download_repository_impl.dart';

typedef TestDownloadVerifier = _DownloadCoverageVerifier;

Future<LocalStore> openDownloadFixture(
  Database database,
  String accountId,
  TestDownloadVerifier? verifier,
) async {
  await database.execute('PRAGMA foreign_keys = ON');
  // The fixture owns this test database. Production LocalStore instances
  // belong to a different library and cannot receive this verifier.
  return LocalStore._(accountId, database, utcNow, (_) {}, verifier);
}
