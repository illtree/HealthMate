import 'dart:convert';
import '../models/health_profile.dart';
import '../services/medical_text_extractor.dart';
import 'database_helper.dart';

/// 健康档案 DAO（本地加密数据库操作，兼容中英文 gender 列扩展与列命名适配）
class HealthProfileDao {
  final DatabaseHelper _dbHelper;
  HealthProfileDao(this._dbHelper);

  bool _schemaReady = false;
  Map<String, String> _colMap = {};
  String _avatarCol = 'avatar_path';
  String _birthDateCol = 'birth_date';
  String _bloodTypeCol = 'blood_type';
  String _allergiesCol = 'allergies';
  String _conditionsCol = 'conditions';
  String _medicationsCol = 'current_medications';
  String _implantsCol = 'implants';
  String _contactsCol = 'emergency_contacts';
  String _createdAtCol = 'created_at';
  String _updatedAtCol = 'updated_at';

  static String? normalizeGender(String? raw) {
    final v = raw?.trim();
    if (v == null || v.isEmpty) return null;
    final lower = v.toLowerCase();
    if (v == '男' || lower == 'male' || lower == 'm') return '男';
    if (v == '女' || lower == 'female' || lower == 'f') return '女';
    return null;
  }

  static String displayGender(String? raw, {required bool isEnglish}) {
    final norm = normalizeGender(raw);
    if (norm == '男') return isEnglish ? 'Male' : '男';
    if (norm == '女') return isEnglish ? 'Female' : '女';
    return raw?.trim() ?? '';
  }

  String _pickCol(List<String> candidates, String fallback) {
    for (final c in candidates) {
      final actual = _colMap[c.toLowerCase()];
      if (actual != null) return actual;
    }
    return fallback;
  }

  Future<void> _ensureColumn(dynamic db, String colName) async {
    final lower = colName.toLowerCase();
    if (_colMap.containsKey(lower)) return;
    await db.execute('ALTER TABLE profiles ADD COLUMN $colName TEXT');
    _colMap[lower] = colName;
  }

  Future<void> _ensureSchemaReady() async {
    if (_schemaReady) return;
    final db = await _dbHelper.database;
    final cols = await db.rawQuery('PRAGMA table_info(profiles)');
    final map = <String, String>{};
    for (final c in cols) {
      final rawName = c['name']?.toString().trim() ?? '';
      if (rawName.isNotEmpty) {
        map[rawName.toLowerCase()] = rawName;
      }
    }
    _colMap = map;

    _avatarCol = _pickCol(const ['avatar_path', 'avatarpath'], 'avatar_path');
    _birthDateCol =
        _pickCol(const ['birth_date', 'birthdate', 'birthday'], 'birth_date');
    _bloodTypeCol = _pickCol(const ['blood_type', 'bloodtype'], 'blood_type');
    _allergiesCol =
        _pickCol(const ['allergies', 'allergy_history'], 'allergies');
    _conditionsCol = _pickCol(
      const [
        'conditions',
        'chronic_conditions',
        'chronic_diseases',
        'diseases',
        'diagnoses',
      ],
      'conditions',
    );
    _medicationsCol = _pickCol(
      const [
        'current_medications',
        'medications',
        'current_meds',
        'meds',
        'medication_list',
      ],
      'current_medications',
    );
    _implantsCol =
        _pickCol(const ['implants', 'medical_implants'], 'implants');
    _contactsCol =
        _pickCol(const ['emergency_contacts', 'contacts'], 'emergency_contacts');
    _createdAtCol = _pickCol(const ['created_at', 'createdat'], 'created_at');
    _updatedAtCol = _pickCol(const ['updated_at', 'updatedat'], 'updated_at');

    // 若本地旧表缺少任一档案扩展列，幂等补齐列定义，绝不静默丢弃慢性病/用药/过敏史
    await _ensureColumn(db, 'gender');
    await _ensureColumn(db, _avatarCol);
    await _ensureColumn(db, _birthDateCol);
    await _ensureColumn(db, _bloodTypeCol);
    await _ensureColumn(db, _allergiesCol);
    await _ensureColumn(db, _conditionsCol);
    await _ensureColumn(db, _medicationsCol);
    await _ensureColumn(db, _implantsCol);
    await _ensureColumn(db, _contactsCol);
    await _ensureColumn(db, _createdAtCol);
    await _ensureColumn(db, _updatedAtCol);

    _schemaReady = true;
  }

  static List<dynamic> _decodeJsonList(dynamic raw) {
    if (raw is List) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) return decoded;
      } catch (_) {}
    }
    return const [];
  }

  Map<String, dynamic> _toDbMap(HealthProfile profile) {
    return <String, dynamic>{
      'id': profile.id,
      'name': profile.name,
      _avatarCol: profile.avatarPath,
      _birthDateCol: profile.birthDate?.toIso8601String(),
      _bloodTypeCol: profile.bloodType,
      _allergiesCol: jsonEncode(profile.allergies),
      _conditionsCol: jsonEncode(
        profile.conditions
            .map((c) => {
                  'name': c.name,
                  'diagnosedYear': c.diagnosedYear,
                  'status': c.status,
                  'hospital': c.hospital,
                  'treatments': c.treatments,
                  'recommendedTreatments': c.recommendedTreatments,
                  'notes': c.notes,
                })
            .toList(),
      ),
      _medicationsCol: jsonEncode(
        profile.currentMedications
            .map((m) => {
                  'id': m.id,
                  'name': m.name,
                  'dosage': m.dosage,
                  'frequency': m.frequency,
                  'purpose': m.purpose,
                  'isActive': m.isActive,
                  'startDate': m.startDate?.toIso8601String(),
                })
            .toList(),
      ),
      _implantsCol: jsonEncode(
        profile.implants
            .map((i) => {
                  'id': i.id,
                  'name': i.name,
                  'brand': i.brand,
                  'implantDate': i.implantDate,
                  'notes': i.notes,
                })
            .toList(),
      ),
      _contactsCol: jsonEncode(
        profile.emergencyContacts
            .map((e) => {
                  'name': e.name,
                  'phone': e.phone,
                  'relationship': e.relationship,
                })
            .toList(),
      ),
      _createdAtCol: profile.createdAt.toIso8601String(),
      _updatedAtCol: profile.updatedAt.toIso8601String(),
    };
  }

  dynamic _pickRowValue(Map<String, dynamic> lowerRow, List<String> keys) {
    for (final k in keys) {
      final val = lowerRow[k.toLowerCase()];
      if (val != null) return val;
    }
    return null;
  }

  HealthProfile _fromDbMap(Map<String, dynamic> row) {
    final now = DateTime.now();
    final lowerRow = <String, dynamic>{
      for (final e in row.entries) e.key.toLowerCase(): e.value,
    };

    final birthStr = _pickRowValue(
      lowerRow,
      [_birthDateCol, 'birth_date', 'birthdate', 'birthday'],
    )?.toString();
    final createdStr = _pickRowValue(
      lowerRow,
      [_createdAtCol, 'created_at', 'createdat'],
    )?.toString();
    final updatedStr = _pickRowValue(
      lowerRow,
      [_updatedAtCol, 'updated_at', 'updatedat'],
    )?.toString();

    final allergies = _decodeJsonList(
      _pickRowValue(lowerRow, [_allergiesCol, 'allergies', 'allergy_history']),
    )
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();

    final rawConds = _decodeJsonList(_pickRowValue(
      lowerRow,
      [
        _conditionsCol,
        'conditions',
        'chronic_conditions',
        'chronic_diseases',
        'diseases',
        'diagnoses',
      ],
    ));
    final conditions = rawConds
        .map((item) {
          if (item is Map) {
            return ChronicCondition(
              name: item['name']?.toString() ?? '',
              diagnosedYear: item['diagnosedYear']?.toString() ??
                  item['diagnosed_year']?.toString(),
              status: item['status']?.toString(),
              hospital: item['hospital']?.toString(),
              treatments: item['treatments']?.toString(),
              recommendedTreatments:
                  item['recommendedTreatments']?.toString() ??
                      item['recommended_treatments']?.toString(),
              notes: item['notes']?.toString(),
            );
          }
          if (item is String && item.trim().isNotEmpty) {
            return ChronicCondition(name: item.trim());
          }
          return null;
        })
        .whereType<ChronicCondition>()
        .where((c) => c.name.trim().isNotEmpty)
        .toList();

    final rawMeds = _decodeJsonList(_pickRowValue(
      lowerRow,
      [
        _medicationsCol,
        'current_medications',
        'medications',
        'current_meds',
        'meds',
        'medication_list',
      ],
    ));
    final medications = rawMeds
        .map((item) {
          if (item is Map) {
            final startStr =
                (item['startDate'] ?? item['start_date'])?.toString();
            return Medication(
              id: item['id']?.toString() ?? '',
              name: item['name']?.toString() ?? '',
              dosage: item['dosage']?.toString(),
              frequency: item['frequency']?.toString(),
              purpose: item['purpose']?.toString(),
              isActive: item['isActive'] != false && item['is_active'] != false,
              startDate: (startStr != null && startStr.isNotEmpty)
                  ? DateTime.tryParse(startStr)
                  : null,
            );
          }
          if (item is String && item.trim().isNotEmpty) {
            return Medication.create(name: item.trim());
          }
          return null;
        })
        .whereType<Medication>()
        .where((m) => m.name.trim().isNotEmpty)
        .toList();
    final dedupedMedications =
        MedicalTextExtractor.deduplicateMedications(medications);

    final rawImplants = _decodeJsonList(_pickRowValue(
      lowerRow,
      [_implantsCol, 'implants', 'medical_implants'],
    ));
    final implants = rawImplants
        .whereType<Map>()
        .map((m) => MedicalImplant(
              id: m['id']?.toString() ?? '',
              name: m['name']?.toString() ?? '',
              brand: m['brand']?.toString(),
              implantDate: (m['implantDate'] ?? m['implant_date'])?.toString(),
              notes: m['notes']?.toString(),
            ))
        .where((i) => i.name.trim().isNotEmpty)
        .toList();

    final rawContacts = _decodeJsonList(_pickRowValue(
      lowerRow,
      [_contactsCol, 'emergency_contacts', 'contacts'],
    ));
    final contacts = rawContacts
        .whereType<Map>()
        .map((m) => EmergencyContact(
              name: m['name']?.toString() ?? '',
              phone: m['phone']?.toString() ?? '',
              relationship: m['relationship']?.toString(),
            ))
        .where((e) => e.name.trim().isNotEmpty && e.phone.trim().isNotEmpty)
        .toList();

    return HealthProfile(
      id: lowerRow['id']?.toString() ?? '',
      name: lowerRow['name']?.toString() ?? '',
      avatarPath: _pickRowValue(
        lowerRow,
        [_avatarCol, 'avatar_path', 'avatarpath'],
      )?.toString(),
      birthDate: (birthStr != null && birthStr.isNotEmpty)
          ? DateTime.tryParse(birthStr)
          : null,
      bloodType: _pickRowValue(
        lowerRow,
        [_bloodTypeCol, 'blood_type', 'bloodtype'],
      )?.toString(),
      allergies: allergies,
      conditions: conditions,
      currentMedications: dedupedMedications,
      implants: implants,
      emergencyContacts: contacts,
      createdAt: (createdStr != null && createdStr.isNotEmpty)
          ? (DateTime.tryParse(createdStr) ?? now)
          : now,
      updatedAt: (updatedStr != null && updatedStr.isNotEmpty)
          ? (DateTime.tryParse(updatedStr) ?? now)
          : now,
    );
  }

  Future<void> insertProfile(HealthProfile profile) async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    await db.insert('profiles', _toDbMap(profile));
  }

  Future<List<HealthProfile>> getAllProfiles() async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    final rows = await db.query('profiles', orderBy: '$_createdAtCol ASC');
    return rows.map(_fromDbMap).toList();
  }

  Future<HealthProfile?> getProfileById(String id) async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    final rows = await db.query(
      'profiles',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _fromDbMap(rows.first);
  }

  Future<String?> getProfileGender(String id) async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    final rows = await db.query(
      'profiles',
      columns: ['gender'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return normalizeGender(rows.first['gender']?.toString());
  }

  Future<void> updateProfileGender(String id, String? gender) async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    await db.update(
      'profiles',
      {'gender': normalizeGender(gender)},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateProfile(HealthProfile profile) async {
    await _ensureSchemaReady();
    final db = await _dbHelper.database;
    final data = _toDbMap(profile);
    final updatedCount = await db.update(
      'profiles',
      data,
      where: 'id = ?',
      whereArgs: [profile.id],
    );
    if (updatedCount == 0) {
      await db.insert('profiles', data);
    }
  }

  Future<List<String>> _getUserTables(dynamic txn) async {
    final rows = await txn.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%'",
    ) as List<Map<String, Object?>>;
    return rows
        .map((r) => r['name']?.toString() ?? '')
        .where((n) => n.isNotEmpty)
        .toList(growable: false);
  }

  Future<Set<String>> _getTableColumns(dynamic txn, String table) async {
    final safeTable = table.replaceAll('"', '""');
    final cols = await txn.rawQuery('PRAGMA table_info("$safeTable")')
        as List<Map<String, Object?>>;
    return cols
        .map((c) => c['name']?.toString().toLowerCase() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet();
  }

  Future<void> deleteProfile(String id) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final tables = await _getUserTables(txn);
      for (final table in tables) {
        if (table == 'profiles') continue;
        final cols = await _getTableColumns(txn, table);
        if (cols.contains('profile_id')) {
          await txn.delete(
            table,
            where: 'profile_id = ?',
            whereArgs: [id],
          );
        }
      }
      if (tables.contains('profiles')) {
        await txn.delete(
          'profiles',
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
  }

  Future<bool> hasAnyProfile() async {
    final db = await _dbHelper.database;
    final res = await db.rawQuery('SELECT COUNT(*) as cnt FROM profiles');
    final cnt = (res.first['cnt'] as num?)?.toInt() ?? 0;
    return cnt > 0;
  }

  Future<void> deleteAllData() async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final tables = await _getUserTables(txn);
      for (final table in tables) {
        if (table == 'profiles') continue;
        await txn.delete(table);
      }
      if (tables.contains('profiles')) {
        await txn.delete('profiles');
      }
    });
  }
}
