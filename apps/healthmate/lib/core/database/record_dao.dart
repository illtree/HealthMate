import 'package:sqflite_sqlcipher/sqflite.dart';
import '../models/health_record.dart';
import 'database_helper.dart';

/// HealthRecord 数据访问对象
///
/// 所有方法均为异步，sqflite 内部在独立线程执行。
/// 时间轴查询使用分页（pageSize=20），避免一次性加载全部记录。
class HealthRecordDao {
  static const int pageSize = 20;

  Future<Database> get _db => DatabaseHelper.instance.database;

  // ─────────────────── 写入 ───────────────────

  /// 插入新记录（单条）
  Future<String> insert(HealthRecord record) async {
    final db = await _db;
    await db.insert(
      'health_records',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return record.id;
  }

  /// 批量插入（导入时用，使用事务保证原子性）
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

  /// 更新记录
  Future<void> update(HealthRecord record) async {
    final db = await _db;
    await db.update(
      'health_records',
      record.toMap(),
      where: 'id = ?',
      whereArgs: [record.id],
    );
  }

  /// 软删除（移入回收站，30天后由后台任务永久清除）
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

  /// 恢复软删除的记录
  Future<void> restore(String id) async {
    final db = await _db;
    await db.update(
      'health_records',
      {'is_deleted': 0, 'deleted_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 永久删除（仅用于清空回收站）
  Future<void> permanentDelete(String id) async {
    final db = await _db;
    await db.delete('health_records', where: 'id = ?', whereArgs: [id]);
  }

  // ─────────────────── 查询 ───────────────────

  /// 时间轴分页查询（主要接口）
  /// 按 eventTime 倒序，每页 [pageSize] 条
  /// [page] 从 0 开始
  Future<List<HealthRecord>> getTimelinePage({
    required String profileId,
    int page = 0,
    RecordType? filterType,
  }) async {
    final db = await _db;

    String where = 'profile_id = ? AND is_deleted = 0';
    List<dynamic> args = [profileId];

    if (filterType != null) {
      where += ' AND type = ?';
      args.add(filterType.name);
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

  /// 获取单条记录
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

  /// 获取最近 N 天的记录摘要（用于 AI 上下文生成）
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

  /// 获取回收站记录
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

  /// 清空过期的回收站记录（软删除超过30天）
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

  /// 统计记录总数（用于显示"共X条记录"）
  Future<int> countByProfile(String profileId) async {
    final db = await _db;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM health_records '
      'WHERE profile_id = ? AND is_deleted = 0',
      [profileId],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// 导出当前档案全部记录（备份用）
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
