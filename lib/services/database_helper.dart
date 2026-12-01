import 'dart:developer' as developer;

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Valid values for the `status` column of the `image_uploads` table.
class UploadStatus {
  static const String pending = 'pending';
  static const String uploading = 'uploading';
}

class ImageUploadRecord {
  final int id;
  final String localPath;
  final String status;
  final int retryCount;
  final String createdAt;
  final String updatedAt;

  ImageUploadRecord({
    required this.id,
    required this.localPath,
    required this.status,
    required this.retryCount,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ImageUploadRecord.fromMap(Map<String, dynamic> map) {
    return ImageUploadRecord(
      id: map['id'] as int,
      localPath: map['local_path'] as String,
      status: map['status'] as String,
      retryCount: map['retry_count'] as int? ?? 0,
      createdAt: map['created_at'] as String? ?? '',
      updatedAt: map['updated_at'] as String? ?? '',
    );
  }
}

class AttendanceUploadRecord {
  final int id;
  final String offlineRequestId;
  final String attendanceType;
  final String identifier;
  final String attendanceStatusType;
  final String note;
  final String latitude;
  final String longitude;
  final String routerBssid;
  final String selfiePath;
  final String recordedAt;
  final String status;
  final int retryCount;
  final String createdAt;
  final String updatedAt;

  AttendanceUploadRecord({
    required this.id,
    required this.offlineRequestId,
    required this.attendanceType,
    required this.identifier,
    required this.attendanceStatusType,
    required this.note,
    required this.latitude,
    required this.longitude,
    required this.routerBssid,
    required this.selfiePath,
    required this.recordedAt,
    required this.status,
    required this.retryCount,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AttendanceUploadRecord.fromMap(Map<String, dynamic> map) {
    return AttendanceUploadRecord(
      id: map['id'] as int,
      offlineRequestId: map['offline_request_id'] as String,
      attendanceType: map['attendance_type'] as String,
      identifier: map['identifier'] as String? ?? '',
      attendanceStatusType: map['attendance_status_type'] as String? ?? '',
      note: map['note'] as String? ?? '',
      latitude: map['latitude'] as String? ?? '',
      longitude: map['longitude'] as String? ?? '',
      routerBssid: map['router_bssid'] as String? ?? '',
      selfiePath: map['selfie_path'] as String? ?? '',
      recordedAt: map['recorded_at'] as String? ?? '',
      status: map['status'] as String,
      retryCount: map['retry_count'] as int? ?? 0,
      createdAt: map['created_at'] as String? ?? '',
      updatedAt: map['updated_at'] as String? ?? '',
    );
  }
}

class DeliveryActionUploadRecord {
  final int id;
  final String offlineRequestId;
  final int userId;
  final String serverOrigin;
  final String action;
  final String endpointPath;
  final int? deliveryId;
  final String fieldsJson;
  final String filesJson;
  final String status;
  final int retryCount;
  final String? lastError;
  final String createdAt;

  DeliveryActionUploadRecord.fromMap(Map<String, dynamic> map)
      : id = map['id'] as int,
        offlineRequestId = map['offline_request_id'] as String,
        userId = map['user_id'] as int,
        serverOrigin = map['server_origin'] as String,
        action = map['action'] as String,
        endpointPath = map['endpoint_path'] as String,
        deliveryId = map['delivery_id'] as int?,
        fieldsJson = map['fields_json'] as String,
        filesJson = map['files_json'] as String,
        status = map['status'] as String,
        retryCount = map['retry_count'] as int? ?? 0,
        lastError = map['last_error'] as String?,
        createdAt = map['created_at'] as String? ?? '';
}

/// Singleton wrapper around the local `image_uploads` queue table.
///
/// This table tracks every image that has been compressed and saved
/// locally but not yet confirmed uploaded to the server. A row is only
/// removed once the server has acknowledged the upload (HTTP 200/201) and
/// the local file has been deleted.
class DatabaseHelper {
  DatabaseHelper._internal();
  static final DatabaseHelper instance = DatabaseHelper._internal();

  static const String _dbName = 'image_uploads.db';
  static const int _dbVersion = 3;
  static const String table = 'image_uploads';
  static const String attendanceTable = 'attendance_uploads';
  static const String deliveryActionTable = 'delivery_action_uploads';

  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    _db = await initDatabase();
    return _db!;
  }

  Future<Database> initDatabase() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);
    return openDatabase(
      path,
      version: _dbVersion,
      onCreate: (db, version) async {
        await _createImageUploadsTable(db);
        await _createAttendanceUploadsTable(db);
        await _createDeliveryActionUploadsTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createAttendanceUploadsTable(db);
        }
        if (oldVersion < 3) {
          await _createDeliveryActionUploadsTable(db);
        }
      },
    );
  }

  Future<void> _createImageUploadsTable(Database db) async {
    await db.execute('''
          CREATE TABLE $table (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            local_path TEXT NOT NULL,
            status TEXT NOT NULL,
            retry_count INTEGER DEFAULT 0,
            created_at TEXT,
            updated_at TEXT
          )
        ''');
  }

  Future<void> _createAttendanceUploadsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $attendanceTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        offline_request_id TEXT NOT NULL UNIQUE,
        attendance_type TEXT NOT NULL,
        identifier TEXT,
        attendance_status_type TEXT,
        note TEXT,
        latitude TEXT,
        longitude TEXT,
        router_bssid TEXT,
        selfie_path TEXT,
        recorded_at TEXT NOT NULL,
        status TEXT NOT NULL,
        retry_count INTEGER DEFAULT 0,
        last_error TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
  }

  Future<void> _createDeliveryActionUploadsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $deliveryActionTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        offline_request_id TEXT NOT NULL UNIQUE,
        user_id INTEGER NOT NULL,
        server_origin TEXT NOT NULL,
        action TEXT NOT NULL,
        endpoint_path TEXT NOT NULL,
        delivery_id INTEGER,
        fields_json TEXT NOT NULL,
        files_json TEXT NOT NULL,
        status TEXT NOT NULL,
        retry_count INTEGER DEFAULT 0,
        last_error TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS delivery_action_order_idx '
      'ON $deliveryActionTable(delivery_id, created_at)',
    );
  }

  String _now() => DateTime.now().toIso8601String();

  /// Inserts a new `pending` row for [localPath]. Returns the new row id.
  Future<int> insertUpload(String localPath) async {
    try {
      final db = await _database;
      final now = _now();
      final id = await db.insert(table, {
        'local_path': localPath,
        'status': UploadStatus.pending,
        'retry_count': 0,
        'created_at': now,
        'updated_at': now,
      });
      developer.log('Queued upload #$id for $localPath',
          name: 'DatabaseHelper');
      return id;
    } catch (e, st) {
      developer.log('insertUpload failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
      rethrow;
    }
  }

  /// Returns every row currently in `pending` status, oldest first.
  Future<List<ImageUploadRecord>> getPendingUploads() async {
    try {
      final db = await _database;
      final rows = await db.query(
        table,
        where: 'status = ?',
        whereArgs: [UploadStatus.pending],
        orderBy: 'created_at ASC',
      );
      return rows.map(ImageUploadRecord.fromMap).toList();
    } catch (e, st) {
      developer.log('getPendingUploads failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
      return [];
    }
  }

  /// Atomically claims a row by flipping it from `pending` to `uploading`.
  /// The `WHERE status = pending` clause is the guard against two workers
  /// uploading the same file: only the caller whose UPDATE actually matched
  /// a pending row gets `true` back and should proceed with the upload.
  Future<bool> markAsUploading(int id) async {
    try {
      final db = await _database;
      final count = await db.update(
        table,
        {'status': UploadStatus.uploading, 'updated_at': _now()},
        where: 'id = ? AND status = ?',
        whereArgs: [id, UploadStatus.pending],
      );
      return count > 0;
    } catch (e, st) {
      developer.log('markAsUploading failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
      return false;
    }
  }

  /// Upload failed: put the row back to `pending` and bump `retry_count` so
  /// it gets retried on the next sync pass instead of being lost.
  Future<void> markAsPendingAndIncrementRetry(int id) async {
    try {
      final db = await _database;
      await db.rawUpdate(
        'UPDATE $table SET status = ?, retry_count = retry_count + 1, updated_at = ? WHERE id = ?',
        [UploadStatus.pending, _now(), id],
      );
    } catch (e, st) {
      developer.log('markAsPendingAndIncrementRetry failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  /// Upload succeeded and the local file has already been deleted by the
  /// caller — remove the row, there's nothing left to track.
  Future<void> deleteUploadRecord(int id) async {
    try {
      final db = await _database;
      await db.delete(table, where: 'id = ?', whereArgs: [id]);
    } catch (e, st) {
      developer.log('deleteUploadRecord failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  /// Safety net for app/process kills mid-upload: any row left in
  /// `uploading` for longer than [staleAfter] almost certainly belongs to a
  /// worker that died before it could mark success or failure. Reset it
  /// back to `pending` so it gets picked up again instead of being stuck.
  Future<void> resetStuckUploadingToPending({
    Duration staleAfter = const Duration(minutes: 10),
  }) async {
    try {
      final db = await _database;
      final cutoff = DateTime.now().subtract(staleAfter).toIso8601String();
      final count = await db.update(
        table,
        {'status': UploadStatus.pending},
        where: 'status = ? AND updated_at < ?',
        whereArgs: [UploadStatus.uploading, cutoff],
      );
      if (count > 0) {
        developer.log('Reset $count stuck uploading row(s) to pending',
            name: 'DatabaseHelper');
      }
    } catch (e, st) {
      developer.log('resetStuckUploadingToPending failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  Future<int> insertAttendanceUpload({
    required String offlineRequestId,
    required String attendanceType,
    required String identifier,
    required String attendanceStatusType,
    required String note,
    required String latitude,
    required String longitude,
    required String routerBssid,
    required String selfiePath,
    required String recordedAt,
  }) async {
    final db = await _database;
    final now = _now();
    return db.insert(
      attendanceTable,
      {
        'offline_request_id': offlineRequestId,
        'attendance_type': attendanceType,
        'identifier': identifier,
        'attendance_status_type': attendanceStatusType,
        'note': note,
        'latitude': latitude,
        'longitude': longitude,
        'router_bssid': routerBssid,
        'selfie_path': selfiePath,
        'recorded_at': recordedAt,
        'status': UploadStatus.pending,
        'retry_count': 0,
        'created_at': now,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<AttendanceUploadRecord>> getPendingAttendanceUploads() async {
    try {
      final db = await _database;
      final rows = await db.query(
        attendanceTable,
        where: 'status = ?',
        whereArgs: [UploadStatus.pending],
        orderBy: 'created_at ASC',
      );
      return rows.map(AttendanceUploadRecord.fromMap).toList();
    } catch (e, st) {
      developer.log('getPendingAttendanceUploads failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
      return [];
    }
  }

  Future<bool> markAttendanceAsUploading(int id) async {
    try {
      final db = await _database;
      final count = await db.update(
        attendanceTable,
        {'status': UploadStatus.uploading, 'updated_at': _now()},
        where: 'id = ? AND status = ?',
        whereArgs: [id, UploadStatus.pending],
      );
      return count > 0;
    } catch (e, st) {
      developer.log('markAttendanceAsUploading failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
      return false;
    }
  }

  Future<void> markAttendanceAsPendingAndIncrementRetry(
    int id, {
    String? error,
  }) async {
    try {
      final db = await _database;
      await db.rawUpdate(
        'UPDATE $attendanceTable SET status = ?, retry_count = retry_count + 1, last_error = ?, updated_at = ? WHERE id = ?',
        [UploadStatus.pending, error, _now(), id],
      );
    } catch (e, st) {
      developer.log('markAttendanceAsPendingAndIncrementRetry failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  Future<void> deleteAttendanceUploadRecord(int id) async {
    try {
      final db = await _database;
      await db.delete(attendanceTable, where: 'id = ?', whereArgs: [id]);
    } catch (e, st) {
      developer.log('deleteAttendanceUploadRecord failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  Future<void> resetStuckAttendanceUploadingToPending({
    Duration staleAfter = const Duration(minutes: 10),
  }) async {
    try {
      final db = await _database;
      final cutoff = DateTime.now().subtract(staleAfter).toIso8601String();
      await db.update(
        attendanceTable,
        {'status': UploadStatus.pending},
        where: 'status = ? AND updated_at < ?',
        whereArgs: [UploadStatus.uploading, cutoff],
      );
    } catch (e, st) {
      developer.log('resetStuckAttendanceUploadingToPending failed: $e',
          name: 'DatabaseHelper', error: e, stackTrace: st);
    }
  }

  Future<int> insertDeliveryAction({
    required String offlineRequestId,
    required int userId,
    required String serverOrigin,
    required String action,
    required String endpointPath,
    required int? deliveryId,
    required String fieldsJson,
    required String filesJson,
  }) async {
    final db = await _database;
    final duplicate = await db.query(
      deliveryActionTable,
      columns: ['id'],
      where: 'user_id = ? AND server_origin = ? AND delivery_id = ? '
          'AND endpoint_path = ? AND status IN (?, ?, ?)',
      whereArgs: [
        userId,
        serverOrigin,
        deliveryId,
        endpointPath,
        UploadStatus.pending,
        UploadStatus.uploading,
        'failed',
      ],
      limit: 1,
    );
    if (duplicate.isNotEmpty) {
      throw StateError('សកម្មភាពនេះកំពុងរង់ចាំ sync រួចហើយ។');
    }
    final now = _now();
    return db.insert(deliveryActionTable, {
      'offline_request_id': offlineRequestId,
      'user_id': userId,
      'server_origin': serverOrigin,
      'action': action,
      'endpoint_path': endpointPath,
      'delivery_id': deliveryId,
      'fields_json': fieldsJson,
      'files_json': filesJson,
      'status': UploadStatus.pending,
      'retry_count': 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<List<DeliveryActionUploadRecord>> getPendingDeliveryActions() async {
    final db = await _database;
    final rows = await db.query(
      deliveryActionTable,
      where: 'status IN (?, ?)',
      whereArgs: [UploadStatus.pending, 'failed'],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(DeliveryActionUploadRecord.fromMap).toList();
  }

  Future<bool> markDeliveryActionAsUploading(int id) async {
    final db = await _database;
    final count = await db.update(
      deliveryActionTable,
      {'status': UploadStatus.uploading, 'updated_at': _now()},
      where: 'id = ? AND status = ?',
      whereArgs: [id, UploadStatus.pending],
    );
    return count > 0;
  }

  Future<void> retryDeliveryAction(int id, String error) async {
    final db = await _database;
    await db.rawUpdate(
      'UPDATE $deliveryActionTable SET status = ?, retry_count = retry_count + 1, last_error = ?, updated_at = ? WHERE id = ?',
      [UploadStatus.pending, error, _now(), id],
    );
  }

  Future<void> failDeliveryAction(int id, String error) async {
    final db = await _database;
    await db.update(
      deliveryActionTable,
      {'status': 'failed', 'last_error': error, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> retryFailedDeliveryActions({
    required int userId,
    required int deliveryId,
  }) async {
    final db = await _database;
    await db.update(
      deliveryActionTable,
      {'status': UploadStatus.pending, 'updated_at': _now()},
      where: 'user_id = ? AND delivery_id = ? AND status = ?',
      whereArgs: [userId, deliveryId, 'failed'],
    );
  }

  Future<void> deleteDeliveryAction(int id) async {
    final db = await _database;
    await db.delete(deliveryActionTable, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> resetStuckDeliveryActions({
    Duration staleAfter = const Duration(minutes: 10),
  }) async {
    final db = await _database;
    final cutoff = DateTime.now().subtract(staleAfter).toIso8601String();
    await db.update(
      deliveryActionTable,
      {'status': UploadStatus.pending},
      where: 'status = ? AND updated_at < ?',
      whereArgs: [UploadStatus.uploading, cutoff],
    );
  }

  Future<int> getPendingDeliveryActionCount(
      {int? userId, int? deliveryId}) async {
    final db = await _database;
    final where = StringBuffer('status IN (?, ?)');
    final args = <Object?>[UploadStatus.pending, 'failed'];
    if (userId != null) {
      where.write(' AND user_id = ?');
      args.add(userId);
    }
    if (deliveryId != null) {
      where.write(' AND delivery_id = ?');
      args.add(deliveryId);
    }
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM $deliveryActionTable WHERE $where',
          args,
        )) ??
        0;
  }

  Future<void> close() async {
    final db = _db;
    if (db != null) {
      await db.close();
      _db = null;
    }
  }
}
