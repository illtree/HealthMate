import 'package:sqflite_sqlcipher/sqflite.dart';
import '../models/health_profile.dart';
import 'database_helper.dart';

/// HealthProfile 及关联数据（用药、慢性病、植入设备）的数据访问对象
class HealthProfileDao {
  Future<Database> get _db => DatabaseHelper.instance.database;

  // ─────────────────── Profile CRUD ───────────────────

  Future<String> insertProfile(HealthProfile profile) async {
    final db = await _db;
    await db.transaction((txn) async {
      // 插入主档案行
      await txn.insert('profiles', _profileToMap(profile),
          conflictAlgorithm: ConflictAlgorithm.replace);
      // 插入关联数据
      await _insertAssociated(txn, profile);
    });
    return profile.id;
  }

  Future<void> updateProfile(HealthProfile profile) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.update(
        'profiles',
        _profileToMap(profile),
        where: 'id = ?',
        whereArgs: [profile.id],
      );
      // 删除旧的关联数据，重新插入（简单策略）
      await _deleteAssociated(txn, profile.id);
      await _insertAssociated(txn, profile);
    });
  }

  Future<void> deleteProfile(String profileId) async {
    final db = await _db;
    await db.transaction((txn) async {
      await _deleteAssociated(txn, profileId);
      await txn.delete('profiles', where: 'id = ?', whereArgs: [profileId]);
      // 注：关联的 health_records 通过 profile_id 软删除，不级联删除
    });
  }

  Future<HealthProfile?> getProfile(String profileId) async {
    final db = await _db;
    final rows = await db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: [profileId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return await _buildProfile(db, rows.first);
  }

  Future<List<HealthProfile>> getAllProfiles() async {
    final db = await _db;
    final rows = await db.query('profiles', orderBy: 'created_at ASC');
    final profiles = <HealthProfile>[];
    for (final row in rows) {
      profiles.add(await _buildProfile(db, row));
    }
    return profiles;
  }

  // ─────────────────── 关联数据 ───────────────────

  Future<void> insertMedication(Medication med, String profileId) async {
    final db = await _db;
    await db.insert('medications', {
      'id': med.id,
      'profile_id': profileId,
      'name': med.name,
      'dosage': med.dosage,
      'frequency': med.frequency,
      'purpose': med.purpose,
      'is_active': med.isActive ? 1 : 0,
      'start_date': med.startDate?.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteMedication(String medicationId) async {
    final db = await _db;
    await db.delete('medications', where: 'id = ?', whereArgs: [medicationId]);
  }

  Future<void> insertImplant(MedicalImplant implant, String profileId) async {
    final db = await _db;
    await db.insert('implants', {
      'id': implant.id,
      'profile_id': profileId,
      'name': implant.name,
      'brand': implant.brand,
      'implant_date': implant.implantDate,
      'notes': implant.notes,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> insertCondition(
      ChronicCondition condition, String profileId) async {
    final db = await _db;
    await db.insert('conditions', {
      'id': _uuid(),
      'profile_id': profileId,
      'name': condition.name,
      'diagnosed_year': condition.diagnosedYear,
      'notes': condition.notes,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ─────────────────── 内部辅助 ───────────────────

  Future<void> _insertAssociated(
      DatabaseExecutor txn, HealthProfile profile) async {
    for (final med in profile.currentMedications) {
      await txn.insert('medications', {
        'id': med.id,
        'profile_id': profile.id,
        'name': med.name,
        'dosage': med.dosage,
        'frequency': med.frequency,
        'purpose': med.purpose,
        'is_active': med.isActive ? 1 : 0,
        'start_date': med.startDate?.toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final implant in profile.implants) {
      await txn.insert('implants', {
        'id': implant.id,
        'profile_id': profile.id,
        'name': implant.name,
        'brand': implant.brand,
        'implant_date': implant.implantDate,
        'notes': implant.notes,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final cond in profile.conditions) {
      await txn.insert('conditions', {
        'id': _uuid(),
        'profile_id': profile.id,
        'name': cond.name,
        'diagnosed_year': cond.diagnosedYear,
        'notes': cond.notes,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> _deleteAssociated(DatabaseExecutor txn, String profileId) async {
    await txn.delete('medications',
        where: 'profile_id = ?', whereArgs: [profileId]);
    await txn.delete('implants',
        where: 'profile_id = ?', whereArgs: [profileId]);
    await txn.delete('conditions',
        where: 'profile_id = ?', whereArgs: [profileId]);
  }

  Future<HealthProfile> _buildProfile(
      Database db, Map<String, dynamic> row) async {
    final profileId = row['id'] as String;

    final medRows = await db.query('medications',
        where: 'profile_id = ?', whereArgs: [profileId]);
    final implantRows = await db.query('implants',
        where: 'profile_id = ?', whereArgs: [profileId]);
    final condRows = await db.query('conditions',
        where: 'profile_id = ?', whereArgs: [profileId]);

    final allergies = row['allergies'] != null &&
            (row['allergies'] as String).isNotEmpty
        ? (row['allergies'] as String).split(',')
        : <String>[];

    return HealthProfile(
      id: profileId,
      name: row['name'] as String,
      avatarPath: row['avatar_path'] as String?,
      birthDate: row['birth_date'] != null
          ? DateTime.parse(row['birth_date'] as String)
          : null,
      bloodType: row['blood_type'] as String?,
      allergies: allergies,
      conditions: condRows.map((r) => ChronicCondition(
            name: r['name'] as String,
            diagnosedYear: r['diagnosed_year'] as String?,
            notes: r['notes'] as String?,
          )).toList(),
      currentMedications: medRows.map((r) => Medication(
            id: r['id'] as String,
            name: r['name'] as String,
            dosage: r['dosage'] as String?,
            frequency: r['frequency'] as String?,
            purpose: r['purpose'] as String?,
            isActive: r['is_active'] == 1,
            startDate: r['start_date'] != null
                ? DateTime.parse(r['start_date'] as String)
                : null,
          )).toList(),
      implants: implantRows.map((r) => MedicalImplant(
            id: r['id'] as String,
            name: r['name'] as String,
            brand: r['brand'] as String?,
            implantDate: r['implant_date'] as String?,
            notes: r['notes'] as String?,
          )).toList(),
      emergencyContacts: const [],
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }

  Map<String, dynamic> _profileToMap(HealthProfile p) => {
    'id': p.id,
    'name': p.name,
    'avatar_path': p.avatarPath,
    'birth_date': p.birthDate?.toIso8601String(),
    'blood_type': p.bloodType,
    'allergies': p.allergies.join(','),
    'created_at': p.createdAt.toIso8601String(),
    'updated_at': p.updatedAt.toIso8601String(),
  };

  /// 临时UUID生成（避免循环依赖uuid包）
  static int _uuidCounter = 0;
  static String _uuid() =>
      'cond-${DateTime.now().millisecondsSinceEpoch}-${++_uuidCounter}';
}
