import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../database/profile_dao.dart';
import '../database/record_dao.dart';
import '../models/health_profile.dart';
import '../models/health_record.dart';

class SharedRecordItem {
  final DateTime eventTime;
  final DateTime uploadTime;
  final RecordSource source;
  final RecordType type;
  final String content;
  final Map<String, dynamic> structured;
  final List<String> tags;
  final String? photoBase64;

  const SharedRecordItem({
    required this.eventTime,
    required this.uploadTime,
    required this.source,
    required this.type,
    required this.content,
    this.structured = const {},
    this.tags = const [],
    this.photoBase64,
  });
}

class SharedProfileBundle {
  final int schemaVersion;
  final DateTime exportedAt;
  final HealthProfile profile;
  final String? profileGender;
  final List<SharedRecordItem> records;

  const SharedProfileBundle({
    required this.schemaVersion,
    required this.exportedAt,
    required this.profile,
    this.profileGender,
    required this.records,
  });

  int get photoCount =>
      records.where((r) => r.photoBase64 != null && r.photoBase64!.isNotEmpty).length;
}

class FamilyImportResult {
  final String profileId;
  final String profileName;
  final int importedRecords;
  final int skippedDuplicates;
  final bool mergedIntoExisting;

  const FamilyImportResult({
    required this.profileId,
    required this.profileName,
    required this.importedRecords,
    required this.skippedDuplicates,
    required this.mergedIntoExisting,
  });
}

/// 档案与病历打包分享及本地导入重建服务
class FamilyShareService {
  static const int currentSchemaVersion = 1;
  static const _uuid = Uuid();

  /// 构建可序列化的分享包 Map（纯内存操作，便于单测）
  static Map<String, dynamic> buildBundleMap({
    required HealthProfile profile,
    required List<HealthRecord> records,
    String? gender,
    Map<String, String>? photoBase64ByRecordId,
    DateTime? exportedAt,
  }) {
    final now = exportedAt ?? DateTime.now();
    final cleanGender = (gender == '男' || gender == '女') ? gender : null;
    return {
      'app': 'healthmate',
      'schemaVersion': currentSchemaVersion,
      'exportedAt': now.toIso8601String(),
      'profile': {
        'name': profile.name,
        if (cleanGender != null) 'gender': cleanGender,
        'birthDate': profile.birthDate?.toIso8601String(),
        'bloodType': profile.bloodType,
        'allergies': profile.allergies,
        'conditions': profile.conditions
            .map((c) => {
                  'name': c.name,
                  'diagnosedYear': c.diagnosedYear,
                  'notes': c.notes,
                })
            .toList(),
        'currentMedications': profile.currentMedications
            .map((m) => {
                  'name': m.name,
                  'dosage': m.dosage,
                  'frequency': m.frequency,
                  'purpose': m.purpose,
                  'isActive': m.isActive,
                  'startDate': m.startDate?.toIso8601String(),
                })
            .toList(),
        'implants': profile.implants
            .map((i) => {
                  'name': i.name,
                  'brand': i.brand,
                  'implantDate': i.implantDate,
                  'notes': i.notes,
                })
            .toList(),
        'emergencyContacts': profile.emergencyContacts
            .map((e) => {
                  'name': e.name,
                  'phone': e.phone,
                  'relationship': e.relationship,
                })
            .toList(),
      },
      'records': records.map((r) {
        final photoB64 = photoBase64ByRecordId?[r.id];
        return {
          'eventTime': r.eventTime.toIso8601String(),
          'uploadTime': r.uploadTime.toIso8601String(),
          'source': r.source.name,
          'type': r.type.name,
          'content': r.content,
          'structured': r.structured,
          'tags': r.tags,
          if (photoB64 != null && photoB64.isNotEmpty) 'photoBase64': photoB64,
        };
      }).toList(),
    };
  }

  /// 解析分享包字节（UTF-8 JSON）
  static SharedProfileBundle parseBundleBytes(Uint8List bytes) {
    final text = utf8.decode(bytes);
    final dynamic decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic> || decoded['app'] != 'healthmate') {
      throw const FormatException('所选文件不是有效的「健康助手」档案分享包');
    }

    final profileMap = decoded['profile'];
    final recordsList = decoded['records'];
    if (profileMap is! Map<String, dynamic> || recordsList is! List) {
      throw const FormatException('分享包数据结构不完整，无法导入');
    }

    final now = DateTime.now();
    final name = (profileMap['name']?.toString() ?? '').trim();
    if (name.isEmpty) {
      throw const FormatException('分享包中缺少档案姓名');
    }

    final birthStr = profileMap['birthDate']?.toString();
    final birthDate =
        (birthStr != null && birthStr.isNotEmpty) ? DateTime.tryParse(birthStr) : null;

    final allergies = (profileMap['allergies'] as List?)
            ?.map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList() ??
        <String>[];

    final conditions = (profileMap['conditions'] as List?)
            ?.whereType<Map>()
            .map((m) => ChronicCondition(
                  name: m['name']?.toString() ?? '',
                  diagnosedYear: m['diagnosedYear']?.toString(),
                  notes: m['notes']?.toString(),
                ))
            .where((c) => c.name.trim().isNotEmpty)
            .toList() ??
        <ChronicCondition>[];

    final medications = (profileMap['currentMedications'] as List?)
            ?.whereType<Map>()
            .map((m) {
              final startStr = m['startDate']?.toString();
              return Medication(
                id: _uuid.v4(),
                name: m['name']?.toString() ?? '',
                dosage: m['dosage']?.toString(),
                frequency: m['frequency']?.toString(),
                purpose: m['purpose']?.toString(),
                isActive: m['isActive'] != false,
                startDate: (startStr != null && startStr.isNotEmpty)
                    ? DateTime.tryParse(startStr)
                    : null,
              );
            })
            .where((m) => m.name.trim().isNotEmpty)
            .toList() ??
        <Medication>[];

    final implants = (profileMap['implants'] as List?)
            ?.whereType<Map>()
            .map((m) => MedicalImplant(
                  id: _uuid.v4(),
                  name: m['name']?.toString() ?? '',
                  brand: m['brand']?.toString(),
                  implantDate: m['implantDate']?.toString(),
                  notes: m['notes']?.toString(),
                ))
            .where((i) => i.name.trim().isNotEmpty)
            .toList() ??
        <MedicalImplant>[];

    final contacts = (profileMap['emergencyContacts'] as List?)
            ?.whereType<Map>()
            .map((m) => EmergencyContact(
                  name: m['name']?.toString() ?? '',
                  phone: m['phone']?.toString() ?? '',
                  relationship: m['relationship']?.toString(),
                ))
            .where((e) => e.name.trim().isNotEmpty && e.phone.trim().isNotEmpty)
            .toList() ??
        <EmergencyContact>[];

    final profile = HealthProfile(
      id: _uuid.v4(),
      name: name,
      birthDate: birthDate,
      bloodType: profileMap['bloodType']?.toString(),
      allergies: allergies,
      conditions: conditions,
      currentMedications: medications,
      implants: implants,
      emergencyContacts: contacts,
      createdAt: now,
      updatedAt: now,
    );

    final records = <SharedRecordItem>[];
    for (final raw in recordsList) {
      if (raw is! Map) continue;
      final eventTime =
          DateTime.tryParse(raw['eventTime']?.toString() ?? '') ?? now;
      final uploadTime =
          DateTime.tryParse(raw['uploadTime']?.toString() ?? '') ?? eventTime;
      final sourceName = raw['source']?.toString() ?? '';
      final typeName = raw['type']?.toString() ?? '';

      final source = RecordSource.values.firstWhere(
        (s) => s.name == sourceName,
        orElse: () => RecordSource.text,
      );
      final type = RecordType.values.firstWhere(
        (t) => t.name == typeName,
        orElse: () => RecordType.other,
      );

      final structuredRaw = raw['structured'];
      final structured = structuredRaw is Map
          ? Map<String, dynamic>.from(structuredRaw)
          : <String, dynamic>{};

      final tags = (raw['tags'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.isNotEmpty)
              .toList() ??
          <String>[];

      records.add(SharedRecordItem(
        eventTime: eventTime,
        uploadTime: uploadTime,
        source: source,
        type: type,
        content: raw['content']?.toString() ?? '',
        structured: structured,
        tags: tags,
        photoBase64: raw['photoBase64']?.toString(),
      ));
    }

    final exportedAt =
        DateTime.tryParse(decoded['exportedAt']?.toString() ?? '') ?? now;
    final rawGender = profileMap['gender']?.toString().trim();
    final profileGender =
        (rawGender == '男' || rawGender == '女') ? rawGender : null;

    return SharedProfileBundle(
      schemaVersion: (decoded['schemaVersion'] as num?)?.toInt() ?? 1,
      exportedAt: exportedAt,
      profile: profile,
      profileGender: profileGender,
      records: records,
    );
  }

  /// 将分享档案信息合并到本地已有同名档案（不覆盖已有条目，仅补全去重后的新项）
  static HealthProfile mergeProfiles(
      HealthProfile local, HealthProfile incoming) {
    final mergedAllergies = {...local.allergies, ...incoming.allergies}.toList();

    final condNames = local.conditions.map((c) => c.name.trim()).toSet();
    final mergedConditions = [
      ...local.conditions,
      ...incoming.conditions.where((c) => !condNames.contains(c.name.trim())),
    ];

    final medNames = local.currentMedications.map((m) => m.name.trim()).toSet();
    final mergedMeds = [
      ...local.currentMedications,
      ...incoming.currentMedications
          .where((m) => !medNames.contains(m.name.trim())),
    ];

    final implantNames = local.implants.map((i) => i.name.trim()).toSet();
    final mergedImplants = [
      ...local.implants,
      ...incoming.implants.where((i) => !implantNames.contains(i.name.trim())),
    ];

    final contactKeys = local.emergencyContacts
        .map((c) => '${c.name.trim()}|${c.phone.trim()}')
        .toSet();
    final mergedContacts = [
      ...local.emergencyContacts,
      ...incoming.emergencyContacts.where(
        (c) => !contactKeys.contains('${c.name.trim()}|${c.phone.trim()}'),
      ),
    ];

    return HealthProfile(
      id: local.id,
      name: local.name,
      avatarPath: local.avatarPath,
      birthDate: local.birthDate ?? incoming.birthDate,
      bloodType: local.bloodType ?? incoming.bloodType,
      allergies: mergedAllergies,
      conditions: mergedConditions,
      currentMedications: mergedMeds,
      implants: mergedImplants,
      emergencyContacts: mergedContacts,
      createdAt: local.createdAt,
      updatedAt: DateTime.now(),
    );
  }

  /// 判断待导入记录是否已在本地存在（同一天 + 同类型 + 相同正文视为重复）
  static bool isDuplicateRecord(
      SharedRecordItem item, List<HealthRecord> existing) {
    final trimmed = item.content.trim();
    return existing.any((r) =>
        r.type == item.type &&
        r.eventTime.year == item.eventTime.year &&
        r.eventTime.month == item.eventTime.month &&
        r.eventTime.day == item.eventTime.day &&
        r.content.trim() == trimmed);
  }

  /// 导出当前档案和病历到临时 JSON 文件，供系统分享/微信发送
  static Future<File> exportProfileToFile({
    required HealthProfile profile,
    required HealthRecordDao recordDao,
    String? gender,
    bool includePhotos = true,
  }) async {
    final records = await recordDao.exportAll(profile.id);
    final photoMap = <String, String>{};

    if (includePhotos) {
      for (final r in records) {
        final b64 = await _encodePhotoForShare(r.rawFilePath);
        if (b64 != null) {
          photoMap[r.id] = b64;
        }
      }
    }

    final bundleMap = buildBundleMap(
      profile: profile,
      records: records,
      gender: gender,
      photoBase64ByRecordId: photoMap,
    );

    final jsonStr = await Isolate.run(() => jsonEncode(bundleMap));
    final tempDir = await getTemporaryDirectory();
    final safeName = profile.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName =
        '${safeName.isEmpty ? '健康档案' : safeName}_健康分享_${DateTime.now().millisecondsSinceEpoch}.hmshare.json';
    final outFile = File(p.join(tempDir.path, fileName));
    await outFile.writeAsString(jsonStr, flush: true);
    return outFile;
  }

  /// 解析用户选择的分享文件
  static Future<SharedProfileBundle> parseBundleInIsolate(
      Uint8List bytes) async {
    return Isolate.run(() => parseBundleBytes(bytes));
  }

  /// 将分享包写入本地 SQLCipher 数据库（支持新建独立档案或合并到同名档案）
  static Future<FamilyImportResult> importBundleToDatabase({
    required SharedProfileBundle bundle,
    required HealthProfileDao profileDao,
    required HealthRecordDao recordDao,
    HealthProfile? mergeTarget,
    String? customNewName,
  }) async {
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory(p.join(appDir.path, 'photos'));
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }

    late final String targetProfileId;
    late final String targetProfileName;
    List<HealthRecord> existingRecords = const [];

    if (mergeTarget != null) {
      final merged = mergeProfiles(mergeTarget, bundle.profile);
      await profileDao.updateProfile(merged);
      if (bundle.profileGender != null) {
        final existingGender = await profileDao.getProfileGender(merged.id);
        if (existingGender == null) {
          await profileDao.updateProfileGender(merged.id, bundle.profileGender);
        }
      }
      targetProfileId = merged.id;
      targetProfileName = merged.name;
      existingRecords = await recordDao.exportAll(merged.id);
    } else {
      final incoming = bundle.profile;
      final created = HealthProfile(
        id: _uuid.v4(),
        name: (customNewName != null && customNewName.trim().isNotEmpty)
            ? customNewName.trim()
            : incoming.name,
        birthDate: incoming.birthDate,
        bloodType: incoming.bloodType,
        allergies: incoming.allergies,
        conditions: incoming.conditions,
        currentMedications: incoming.currentMedications,
        implants: incoming.implants,
        emergencyContacts: incoming.emergencyContacts,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await profileDao.insertProfile(created);
      if (bundle.profileGender != null) {
        await profileDao.updateProfileGender(created.id, bundle.profileGender);
      }
      targetProfileId = created.id;
      targetProfileName = created.name;
    }

    final toInsert = <HealthRecord>[];
    int skipped = 0;

    for (var i = 0; i < bundle.records.length; i++) {
      final item = bundle.records[i];
      if (mergeTarget != null && isDuplicateRecord(item, existingRecords)) {
        skipped++;
        continue;
      }

      String? savedPhotoPath;
      final b64 = item.photoBase64;
      if (b64 != null && b64.isNotEmpty) {
        try {
          final imgBytes = await Isolate.run(() => base64Decode(b64));
          final ts = DateTime.now().millisecondsSinceEpoch;
          final outPhoto = File(p.join(photosDir.path, 'shared_${ts}_$i.jpg'));
          await outPhoto.writeAsBytes(imgBytes, flush: true);
          savedPhotoPath = outPhoto.path;
        } catch (_) {
          savedPhotoPath = null;
        }
      }

      toInsert.add(HealthRecord(
        id: _uuid.v4(),
        profileId: targetProfileId,
        eventTime: item.eventTime,
        uploadTime: item.uploadTime,
        source: item.source,
        type: item.type,
        content: item.content,
        rawFilePath: savedPhotoPath,
        structured: item.structured,
        tags: item.tags,
      ));
    }

    if (toInsert.isNotEmpty) {
      await recordDao.insertBatch(toInsert);
    }

    return FamilyImportResult(
      profileId: targetProfileId,
      profileName: targetProfileName,
      importedRecords: toInsert.length,
      skippedDuplicates: skipped,
      mergedIntoExisting: mergeTarget != null,
    );
  }

  static Future<String?> _encodePhotoForShare(String? path) async {
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;

    return Isolate.run(() {
      if (bytes.length <= 1200 * 1024) {
        return base64Encode(bytes);
      }
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return base64Encode(bytes);
      final baked = img.bakeOrientation(decoded);
      final maxDim = math.max(baked.width, baked.height);
      final resized = maxDim > 1600
          ? img.copyResize(
              baked,
              width: baked.width >= baked.height ? 1600 : null,
              height: baked.height > baked.width ? 1600 : null,
            )
          : baked;
      return base64Encode(img.encodeJpg(resized, quality: 84));
    });
  }
}
