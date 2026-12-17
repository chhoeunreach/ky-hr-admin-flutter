import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class PresenceLocationRecord {
  const PresenceLocationRecord({
    required this.id,
    required this.clientRecordId,
    required this.serverOrigin,
    required this.employeeId,
    required this.attendanceId,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.capturedAt,
  });

  final int id;
  final String clientRecordId;
  final String serverOrigin;
  final int employeeId;
  final int attendanceId;
  final double latitude;
  final double longitude;
  final double accuracy;
  final String capturedAt;

  Map<String, Object?> toApiJson() => {
        'client_record_id': clientRecordId,
        'attendance_id': attendanceId,
        'latitude': latitude,
        'longitude': longitude,
        'accuracy': accuracy,
        'captured_at': capturedAt,
      };

  factory PresenceLocationRecord.fromMap(Map<String, Object?> row) =>
      PresenceLocationRecord(
        id: row['id'] as int,
        clientRecordId: row['client_record_id'] as String,
        serverOrigin: row['server_origin'] as String,
        employeeId: row['employee_id'] as int,
        attendanceId: row['attendance_id'] as int,
        latitude: (row['latitude'] as num).toDouble(),
        longitude: (row['longitude'] as num).toDouble(),
        accuracy: (row['accuracy'] as num).toDouble(),
        capturedAt: row['captured_at'] as String,
      );
}

/// Small durable queue for work-hours GPS points. The server origin and
/// employee id prevent one signed-in account from uploading another's points.
class PresenceLocationQueue {
  PresenceLocationQueue._();
  static final PresenceLocationQueue instance = PresenceLocationQueue._();

  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final root = await getDatabasesPath();
    _db = await openDatabase(
      p.join(root, 'presence_locations.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE presence_location_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            client_record_id TEXT NOT NULL UNIQUE,
            server_origin TEXT NOT NULL,
            employee_id INTEGER NOT NULL,
            attendance_id INTEGER NOT NULL,
            latitude REAL NOT NULL,
            longitude REAL NOT NULL,
            accuracy REAL NOT NULL,
            captured_at TEXT NOT NULL,
            queued_at TEXT NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX presence_queue_account_idx '
          'ON presence_location_queue(server_origin, employee_id, captured_at)',
        );
      },
    );
    return _db!;
  }

  Future<PresenceLocationRecord> add({
    required String clientRecordId,
    required String serverOrigin,
    required int employeeId,
    required int attendanceId,
    required double latitude,
    required double longitude,
    required double accuracy,
    required DateTime capturedAt,
  }) async {
    final db = await _database;
    final id = await db.insert(
      'presence_location_queue',
      {
        'client_record_id': clientRecordId,
        'server_origin': serverOrigin,
        'employee_id': employeeId,
        'attendance_id': attendanceId,
        'latitude': latitude,
        'longitude': longitude,
        'accuracy': accuracy,
        'captured_at': capturedAt.toUtc().toIso8601String(),
        'queued_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return PresenceLocationRecord(
      id: id,
      clientRecordId: clientRecordId,
      serverOrigin: serverOrigin,
      employeeId: employeeId,
      attendanceId: attendanceId,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy,
      capturedAt: capturedAt.toUtc().toIso8601String(),
    );
  }

  Future<List<PresenceLocationRecord>> pending({
    required String serverOrigin,
    required int employeeId,
    int limit = 50,
  }) async {
    final db = await _database;
    final rows = await db.query(
      'presence_location_queue',
      where: 'server_origin = ? AND employee_id = ?',
      whereArgs: [serverOrigin, employeeId],
      orderBy: 'captured_at ASC, id ASC',
      limit: limit,
    );
    return rows.map(PresenceLocationRecord.fromMap).toList();
  }

  Future<void> removeIds(Iterable<int> ids) async {
    final values = ids.toList();
    if (values.isEmpty) return;
    final db = await _database;
    await db.delete(
      'presence_location_queue',
      where: 'id IN (${List.filled(values.length, '?').join(',')})',
      whereArgs: values,
    );
  }
}
