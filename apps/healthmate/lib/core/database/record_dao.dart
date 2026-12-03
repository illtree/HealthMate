import 'package:sqflite_sqlcipher/sqflite.dart';
import '../models/health_record.dart';
import 'database_helper.dart';

/// 健康记录 DAO
class HealthRecordDao {
  final DatabaseHelper _dbHelper;
  HealthRecordDao(this._dbHelper);

  Future<void> insert(HealthRecord record) async {
    final db = await _dbHelper.database;
    await db.insert(
      'health_records',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<HealthRecord>> getRecords({
    required String profileId,
    RecordType? typeFilter,
    int limit = 20,
    int offset = 0,
  }) async {
    final db = await _dbHelper.database;
    final where = StringBuffer('profile_id = ? AND is_deleted = 0');
    final args = <dynamic>[profileId];

    if (typeFilter != null) {
      where.write(' AND type = ?');
      args.add(typeFilter.name);
    }

    final rows = await db.query(
      'health_records',
      where: where.toString(),
      whereArgs: args,
      orderBy: 'event_time DESC, upload_time DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map(HealthRecord.fromMap).toList();
  }

  Future<List<HealthRecord>> getRecentRecords({
    required String profileId,
    int days = 90,
    int limit = 100,
  }) async {
    final db = await _dbHelper.database;
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final rows = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 0 AND event_time >= ?',
      whereArgs: [profileId, cutoff.toIso8601String()],
      orderBy: 'event_time DESC, upload_time DESC',
      limit: limit,
    );
    return rows.map(HealthRecord.fromMap).toList();
  }

  Future<List<HealthRecord>> searchRecords({
    required String profileId,
    String keyword = '',
    DateTime? startDate,
    DateTime? endDate,
    int limit = 50,
    int offset = 0,
  }) async {
    final db = await _dbHelper.database;
    final where = StringBuffer('profile_id = ? AND is_deleted = 0');
    final args = <dynamic>[profileId];

    if (startDate != null) {
      final start = DateTime(startDate.year, startDate.month, startDate.day);
      where.write(' AND event_time >= ?');
      args.add(start.toIso8601String());
    }
    if (endDate != null) {
      final exclusiveEnd =
          DateTime(endDate.year, endDate.month, endDate.day + 1);
      where.write(' AND event_time < ?');
      args.add(exclusiveEnd.toIso8601String());
    }

    final trimmed = keyword.trim();
    if (trimmed.isNotEmpty) {
      final tokens = trimmed
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .take(5)
          .toList();
      for (final token in tokens) {
        final matchedTypes = _matchingTypeNamesForToken(token);
        final dateClause = _buildDateKeywordClause(token);
        final parts = <String>[
          'content LIKE ?',
          'structured LIKE ?',
          'tags LIKE ?',
          if (matchedTypes.isNotEmpty)
            'type IN (${matchedTypes.map((_) => '?').join(', ')})',
          if (dateClause != null) dateClause.$1,
        ];
        where.write(' AND (${parts.join(' OR ')})');
        args.add('%$token%');
        args.add('%$token%');
        args.add('%$token%');
        args.addAll(matchedTypes);
        if (dateClause != null) {
          args.addAll(dateClause.$2);
        }
      }
    }

    final rows = await db.query(
      'health_records',
      where: where.toString(),
      whereArgs: args,
      orderBy: 'event_time DESC, upload_time DESC',
      limit: limit,
      offset: offset,
    );
    return rows.map(HealthRecord.fromMap).toList();
  }

  List<String> _matchingTypeNamesForToken(String token) {
    final lower = token.toLowerCase();
    final result = <String>[];
    if (token.contains('检查') ||
        token.contains('报告') ||
        token.contains('化验') ||
        lower.contains('report') ||
        lower.contains('lab')) {
      result.add(RecordType.report.name);
    }
    if (token.contains('处方') ||
        token.contains('用药') ||
        lower.contains('rx') ||
        lower.contains('prescript') ||
        lower.contains('med')) {
      result.add(RecordType.prescription.name);
      result.add(RecordType.medication.name);
    }
    if (token.contains('病历') ||
        token.contains('门诊') ||
        token.contains('住院') ||
        lower.contains('note') ||
        lower.contains('clinic')) {
      result.add(RecordType.medicalNote.name);
    }
    if (token.contains('症状') ||
        token.contains('日记') ||
        lower.contains('symptom')) {
      result.add(RecordType.symptom.name);
    }
    if (lower.contains('ai') || token.contains('建议')) {
      result.add(RecordType.aiReply.name);
    }
    if (token.contains('其他') || lower.contains('other')) {
      result.add(RecordType.other.name);
    }
    return result;
  }

  (String, List<dynamic>)? _buildDateKeywordClause(String token) {
    final m = RegExp(r'^(\d{4})[-/.年](\d{1,2})(?:[-/.月](\d{1,2})日?)?$')
        .firstMatch(token);
    if (m == null) return null;
    final year = int.tryParse(m.group(1)!);
    final month = int.tryParse(m.group(2)!);
    final day = m.group(3) != null ? int.tryParse(m.group(3)!) : null;
    if (year == null || month == null || month < 1 || month > 12) return null;

    if (day == null) {
      final start = DateTime(year, month, 1);
      final end = DateTime(year, month + 1, 1);
      return (
        '(event_time >= ? AND event_time < ?)',
        [start.toIso8601String(), end.toIso8601String()],
      );
    }
    if (day < 1 || day > 31) return null;
    final start = DateTime(year, month, day);
    final end = DateTime(year, month, day + 1);
    return (
      '(event_time >= ? AND event_time < ?)',
      [start.toIso8601String(), end.toIso8601String()],
    );
  }

  Future<void> update(HealthRecord record) async {
    final db = await _dbHelper.database;
    await db.update(
      'health_records',
      record.toMap(),
      where: 'id = ?',
      whereArgs: [record.id],
    );
  }

  Future<void> softDelete(String id) async {
    final db = await _dbHelper.database;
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

  Future<List<HealthRecord>> getDeletedRecords(String profileId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 1',
      whereArgs: [profileId],
      orderBy: 'deleted_at DESC',
    );
    return rows.map(HealthRecord.fromMap).toList();
  }

  Future<void> restore(String id) async {
    final db = await _dbHelper.database;
    await db.update(
      'health_records',
      {'is_deleted': 0, 'deleted_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> permanentDelete(String id) async {
    final db = await _dbHelper.database;
    await db.delete(
      'health_records',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<HealthRecord>> exportAll(String profileId) async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'health_records',
      where: 'profile_id = ? AND is_deleted = 0',
      whereArgs: [profileId],
      orderBy: 'event_time DESC, upload_time DESC',
    );
    return rows.map(HealthRecord.fromMap).toList();
  }
}
