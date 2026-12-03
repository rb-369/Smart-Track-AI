import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;

import 'sms_parser.dart';

/// Represents a row in the local SQLite `queued_transactions` table.
class QueuedTransactionRow {
  const QueuedTransactionRow({
    required this.id,
    required this.dedupeKey,
    required this.payloadJson,
    required this.synced,
    required this.createdAt,
  });

  final int id;
  final String dedupeKey;
  final String payloadJson;
  final bool synced;
  final DateTime createdAt;

  ParsedSmsTransaction toParsedTransaction() {
    final map = jsonDecode(payloadJson) as Map<String, dynamic>;
    return ParsedSmsTransaction.fromJson(map);
  }
}

/// Offline SQLite queue for parsed bank SMS transactions awaiting backend sync.
class LocalQueueService {
  LocalQueueService({
    this.databaseFactory,
    this.dbPath,
  });

  final sqflite.DatabaseFactory? databaseFactory;
  final String? dbPath;
  sqflite.Database? _db;

  static const String tableName = 'queued_transactions';

  Future<sqflite.Database> _getDb() async {
    if (_db != null && _db!.isOpen) return _db!;

    final factory = databaseFactory ?? sqflite.databaseFactory;
    final String path;
    if (dbPath != null) {
      path = dbPath!;
    } else {
      final dbDir = await sqflite.getDatabasesPath();
      path = p.join(dbDir, 'smart_track_queue.db');
    }

    _db = await factory.openDatabase(
      path,
      options: sqflite.OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE $tableName (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              dedupe_key TEXT UNIQUE NOT NULL,
              payload_json TEXT NOT NULL,
              synced INTEGER NOT NULL DEFAULT 0,
              created_at TEXT NOT NULL
            )
          ''');
        },
      ),
    );
    return _db!;
  }

  /// Inserts a parsed transaction into the offline queue idempotently.
  /// Duplicate `dedupe_key` values are ignored.
  Future<void> enqueue(ParsedSmsTransaction tx, {String? userId}) async {
    final db = await _getDb();
    final payload = tx.toSyncJson(userId: userId);
    final effectiveKey = payload['dedupeKey'] as String;

    await db.insert(
      tableName,
      {
        'dedupe_key': effectiveKey,
        'payload_json': jsonEncode(payload),
        'synced': 0,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: sqflite.ConflictAlgorithm.ignore,
    );
  }

  /// Returns up to [limit] unsynced transactions ordered oldest-first.
  Future<List<QueuedTransactionRow>> getPending({int limit = 50}) async {
    final db = await _getDb();
    final rows = await db.query(
      tableName,
      where: 'synced = ?',
      whereArgs: [0],
      orderBy: 'id ASC',
      limit: limit,
    );

    return rows
        .map(
          (r) => QueuedTransactionRow(
            id: r['id'] as int,
            dedupeKey: r['dedupe_key'] as String,
            payloadJson: r['payload_json'] as String,
            synced: (r['synced'] as int) == 1,
            createdAt: DateTime.parse(r['created_at'] as String),
          ),
        )
        .toList();
  }

  /// Marks the given [dedupeKeys] as synced (`synced = 1`).
  Future<void> markSynced(List<String> dedupeKeys) async {
    if (dedupeKeys.isEmpty) return;
    final db = await _getDb();
    final placeholders = List.filled(dedupeKeys.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE $tableName SET synced = 1 WHERE dedupe_key IN ($placeholders)',
      dedupeKeys,
    );
  }

  /// Returns the number of unsynced rows currently in the queue.
  Future<int> pendingCount() async {
    final db = await _getDb();
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM $tableName WHERE synced = 0',
    );
    return sqflite.Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
