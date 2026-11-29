import 'package:sqflite_sqlcipher/sqflite.dart';
import '../models/health_record.dart';
import 'database_helper.dart';

/// HealthRecord 数据访问对象
class HealthRecordDao {
  static const int pageSize = 20;

  Future<Database> get _db => DatabaseHelper.instance.database;

  // ─────────────────── 写入 ───────────────────

  Future<String> insert(HealthRecord record) async {
    final db = await _db;
    await db.insert(
      'health_records',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return record.id;
  }

  Future<void> insertBatch(List<HealthRecord> records) async {
    final db = await _db;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final r in records) {
        batch.insert('health_records', r.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> update(HealthRecord record) async {
    final db = await _db;
    await db.update(
      'health_records',
      record.toMap(),
      where: 'id = ?',
      whereArgs: [record.id],
    );
  }

  Future<void> softDelete(String id) async {
    final db = await _db;
    await db.update(
      'health_records',
      {
        'is_deleted': 1,
        'deleted_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> restore(String id) async {
    final db = await _db;
    await db.update(
      'health_records',
      {'is_deleted': 0, 'deleted_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> permanentDelete(String id) async {
    final db = await _db;
    await db.delete('health_records', where: 'id = ?', whereArgs: [id]);
  }

  // ─────────────────── 查询 ───────────────────

  Future<List<HealthRecord>> getTimelinePage({
    required String profileId,
    int page = 0,
    RecordType? filterType,
    String? keyword,
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    final db = await _db;

    String where = 'profile_id = ? AND is_deleted = 0';
    final args = <dynamic>[profileId];

    if (filterType != null) {
      where += ' AND type = ?';
      args.add(filterType.name);
    }

    final cleanKw = keyword?.trim();
    if (cleanKw != null && cleanKw.isNotEmpty) {
      final matchedTypes = <String>[];
      final lowerKw = cleanKw.toLowerCase();
      const typeKeywords = {
        RecordType.medicalNote: '病历就诊门诊',
        RecordType.report: '检查检验报告',
        RecordType.prescription: '处方用药',
        RecordType.aiReply: 'ai建议回复',
        RecordType.other: '其他',
      };
      for (final t in RecordType.values) {
        final label = typeKeywords[t] ?? '';
        if (label.contains(lowerKw) || t.name.toLowerCase().contains(lowerKw)) {
          matchedTypes.add(t.name);
        }
      }
      if (matchedTypes.isNotEmpty) {
        final placeholders = List.filled(matchedTypes.length, '?').join(', ');
        where += ' AND (content LIKE ? OR type IN ($placeholders))';
        args.add('%$cleanKw%');
        args.addAll(matchedTypes);
      } else {
        where += ' AND content LIKE ?';
        args.add('%$cleanKw%');
      }
    }

    if (startDate != null) {
      final startOfDay =
          DateTime(startDate.year, startDate.month, startDate.day);
      where += ' AND event_time >= ?';
      args.add(startOfDay.toIso8601String());
    }

    if (endDate != null) {
      final endOfDay =
          DateTime(endDate.year, endDate.month, endDate.day, 23, 59, 59, 999);
      where += ' AND event_time <= ?';
      args.add(endOfDay.toIso8601String());
    }

    final maps = await db.query(
      'health_records',
      where: where,
      whereArgs: args,
      orderBy: 'event_time DESC',
      limit: pageSize,
      offset: page * pageSize,
    );

    return maps.map(HealthRecord.fromMap).toList();
  }

  Future<HealthRecord?> getById(String id) async {
    final db = await _db;
    final maps = await db.query(
      'health_records',
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return HealthRecord.fromMap(maps.first);
  }

  Future<List<HealthRecord>> getRecentRecords({
    required String profileId,
    int days = 30,
    int limit = 10,
  }) async {
    final db = await _db;
    final since = DateTime.now().subtract(Duration(days: days));

    final maps = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 0 AND event_time >= ?',
      whereArgs: [profileId, since.toIso8601String()],
      orderBy: 'event_time DESC',
      limit: limit,
    );
    return maps.map(HealthRecord.fromMap).toList();
  }

  /// 按起止日期范围获取记录（支持 30 天 / 全部 / 自定义区间）
  Future<List<HealthRecord>> getRecordsInRange({
    required String profileId,
    DateTime? start,
    DateTime? end,
    int limit = 50,
  }) async {
    final db = await _db;
    String where = 'profile_id = ? AND is_deleted = 0';
    final args = <dynamic>[profileId];

    if (start != null) {
      final startOfDay = DateTime(start.year, start.month, start.day);
      where += ' AND event_time >= ?';
      args.add(startOfDay.toIso8601String());
    }
    if (end != null) {
      final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
      where += ' AND event_time <= ?';
      args.add(endOfDay.toIso8601String());
    }

    final maps = await db.query(
      'health_records',
      where: where,
      whereArgs: args,
      orderBy: 'event_time DESC',
      limit: limit,
    );
    return maps.map(HealthRecord.fromMap).toList();
  }

  Future<List<HealthRecord>> getDeleted(String profileId) async {
    final db = await _db;
    final maps = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 1',
      whereArgs: [profileId],
      orderBy: 'deleted_at DESC',
    );
    return maps.map(HealthRecord.fromMap).toList();
  }

  Future<int> purgeExpiredDeleted() async {
    final db = await _db;
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String();
    return db.delete(
      'health_records',
      where: 'is_deleted = 1 AND deleted_at < ?',
      whereArgs: [cutoff],
    );
  }

  Future<int> countByProfile(String profileId) async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM health_records '
      'WHERE profile_id = ? AND is_deleted = 0',
      [profileId],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<List<HealthRecord>> exportAll(String profileId) async {
    final db = await _db;
    final maps = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 0',
      whereArgs: [profileId],
      orderBy: 'event_time ASC',
    );
    return maps.map(HealthRecord.fromMap).toList();
  }
}
