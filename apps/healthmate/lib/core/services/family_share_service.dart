import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../database/profile_dao.dart';
import '../database/record_dao.dart';
import '../models/health_profile.dart';
import '../models/health_record.dart';
import 'medical_text_extractor.dart';
import 'privacy_scrubber.dart';

class SharedRecordItem {
  final DateTime eventTime;
  final DateTime uploadTime;
  final RecordSource source;
  final RecordType type;
  final String content;
  final Map<String, dynamic> structured;
  final List<String> tags;
  final String? photoBase64;
  final List<String> photosBase64;

  const SharedRecordItem({
    required this.eventTime,
    required this.uploadTime,
    required this.source,
    required this.type,
    required this.content,
    this.structured = const {},
    this.tags = const [],
    this.photoBase64,
    this.photosBase64 = const [],
  });

  List<String> get allPhotosBase64 {
    if (photosBase64.isNotEmpty) {
      return photosBase64.where((e) => e.trim().isNotEmpty).toList(growable: false);
    }
    if (photoBase64 != null && photoBase64!.trim().isNotEmpty) {
      return [photoBase64!.trim()];
    }
    return const [];
  }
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
      records.fold<int>(0, (sum, r) => sum + r.allPhotosBase64.length);
}

enum ProfileConflictStrategy {
  keepLocal,
  overwriteWithIncoming,
}

class ProfileDiffSummary {
  final List<String> basicDiffs;
  final int newAllergiesCount;
  final int newConditionsCount;
  final int updatedConditionsCount;
  final int newMedicationsCount;
  final int updatedMedicationsCount;
  final int newImplantsCount;
  final int updatedImplantsCount;
  final int newContactsCount;
  final int newRecordsCount;
  final int duplicateRecordsCount;

  const ProfileDiffSummary({
    required this.basicDiffs,
    required this.newAllergiesCount,
    required this.newConditionsCount,
    required this.updatedConditionsCount,
    required this.newMedicationsCount,
    required this.updatedMedicationsCount,
    required this.newImplantsCount,
    required this.updatedImplantsCount,
    required this.newContactsCount,
    required this.newRecordsCount,
    required this.duplicateRecordsCount,
  });

  bool get hasConflicts =>
      basicDiffs.isNotEmpty ||
      updatedConditionsCount > 0 ||
      updatedMedicationsCount > 0 ||
      updatedImplantsCount > 0;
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

/// 档案与病历打包分享及本地导入重建服务（绝不携带或导出任何 AI API Key）
class FamilyShareService {
  static const int currentSchemaVersion = 1;
  static const _uuid = Uuid();

  static Map<String, dynamic> buildBundleMap({
    required HealthProfile profile,
    required List<HealthRecord> records,
    String? gender,
    Map<String, String>? photoBase64ByRecordId,
    Map<String, List<String>>? photosBase64ByRecordId,
    DateTime? exportedAt,
  }) {
    final now = exportedAt ?? DateTime.now();
    final cleanGender = HealthProfileDao.normalizeGender(gender);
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
                  'status': c.status,
                  'hospital': c.hospital,
                  'treatments': c.treatments,
                  'recommendedTreatments': c.recommendedTreatments,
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
        final photoList = photosBase64ByRecordId?[r.id];
        final singleB64 = photoBase64ByRecordId?[r.id];
        final firstB64 = (photoList != null && photoList.isNotEmpty)
            ? photoList.first
            : singleB64;
        return {
          'eventTime': r.eventTime.toIso8601String(),
          'uploadTime': r.uploadTime.toIso8601String(),
          'source': r.source.name,
          'type': r.type.name,
          'content': r.content,
          'structured': r.structured,
          'tags': r.tags,
          if (firstB64 != null && firstB64.isNotEmpty) 'photoBase64': firstB64,
          if (photoList != null && photoList.length > 1) 'photosBase64': photoList,
        };
      }).toList(),
    };
  }

  static SharedProfileBundle parseBundleBytes(Uint8List bytes) {
    final text = utf8.decode(bytes);
    final dynamic decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic> || decoded['app'] != 'healthmate') {
      throw const FormatException('Invalid HealthMate archive file');
    }

    final profileMap = decoded['profile'];
    final recordsList = decoded['records'];
    if (profileMap is! Map<String, dynamic> || recordsList is! List) {
      throw const FormatException('Incomplete archive structure');
    }

    final now = DateTime.now();
    final name = (profileMap['name']?.toString() ?? '').trim();
    if (name.isEmpty) {
      throw const FormatException('Missing profile name in archive');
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
                  status: m['status']?.toString(),
                  hospital: m['hospital']?.toString(),
                  treatments: m['treatments']?.toString(),
                  recommendedTreatments:
                      m['recommendedTreatments']?.toString(),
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

      final photosList = (raw['photosBase64'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const <String>[];

      records.add(SharedRecordItem(
        eventTime: eventTime,
        uploadTime: uploadTime,
        source: source,
        type: type,
        content: raw['content']?.toString() ?? '',
        structured: structured,
        tags: tags,
        photoBase64: raw['photoBase64']?.toString(),
        photosBase64: photosList,
      ));
    }

    final exportedAt =
        DateTime.tryParse(decoded['exportedAt']?.toString() ?? '') ?? now;
    final profileGender =
        HealthProfileDao.normalizeGender(profileMap['gender']?.toString());

    return SharedProfileBundle(
      schemaVersion: (decoded['schemaVersion'] as num?)?.toInt() ?? 1,
      exportedAt: exportedAt,
      profile: profile,
      profileGender: profileGender,
      records: records,
    );
  }

  static Future<SharedProfileBundle> parseBundleInIsolate(Uint8List bytes) {
    return Isolate.run(() => parseBundleBytes(bytes));
  }

  static String _buildFingerprint(
    DateTime eventTime,
    RecordType type,
    String content,
  ) {
    final compact = content.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    return '${eventTime.toIso8601String()}|${type.name}|$compact';
  }

  static String _normKey(String raw) => raw.trim().toLowerCase();

  static ProfileDiffSummary analyzeMergeDiff({
    required HealthProfile local,
    String? localGender,
    required List<HealthRecord> existingRecords,
    required SharedProfileBundle bundle,
    bool isEnglish = false,
  }) {
    final incoming = bundle.profile;
    final basicDiffs = <String>[];

    final normLocalGender = HealthProfileDao.normalizeGender(localGender);
    final normIncomingGender =
        HealthProfileDao.normalizeGender(bundle.profileGender);
    if (normLocalGender != null &&
        normIncomingGender != null &&
        normLocalGender != normIncomingGender) {
      basicDiffs.add(isEnglish
          ? 'Gender: ${HealthProfileDao.displayGender(normLocalGender, isEnglish: true)} -> ${HealthProfileDao.displayGender(normIncomingGender, isEnglish: true)}'
          : '性别：$normLocalGender → $normIncomingGender');
    }

    if (local.birthDate != null &&
        incoming.birthDate != null &&
        (local.birthDate!.year != incoming.birthDate!.year ||
            local.birthDate!.month != incoming.birthDate!.month ||
            local.birthDate!.day != incoming.birthDate!.day)) {
      basicDiffs.add(isEnglish
          ? 'Birth Date: ${local.birthDate!.year}-${local.birthDate!.month}-${local.birthDate!.day} -> ${incoming.birthDate!.year}-${incoming.birthDate!.month}-${incoming.birthDate!.day}'
          : '出生日期：${local.birthDate!.year}-${local.birthDate!.month}-${local.birthDate!.day} → ${incoming.birthDate!.year}-${incoming.birthDate!.month}-${incoming.birthDate!.day}');
    }

    if ((local.bloodType ?? '').isNotEmpty &&
        (incoming.bloodType ?? '').isNotEmpty &&
        local.bloodType != incoming.bloodType) {
      basicDiffs.add(isEnglish
          ? 'Blood Type: ${local.bloodType} -> ${incoming.bloodType}'
          : '血型：${local.bloodType} → ${incoming.bloodType}');
    }

    final localAllergySet = local.allergies.map(_normKey).toSet();
    final newAllergies = incoming.allergies
        .where((a) => !localAllergySet.contains(_normKey(a)))
        .length;

    final localCondMap = {
      for (final c in local.conditions) _normKey(c.name): c,
    };
    var newConds = 0;
    var updatedConds = 0;
    for (final c in incoming.conditions) {
      final ex = localCondMap[_normKey(c.name)];
      if (ex == null) {
        newConds++;
      } else if ((c.diagnosedYear ?? '').isNotEmpty &&
              ex.diagnosedYear != c.diagnosedYear ||
          (c.status ?? '').isNotEmpty && ex.status != c.status ||
          (c.hospital ?? '').isNotEmpty && ex.hospital != c.hospital ||
          (c.treatments ?? '').isNotEmpty && ex.treatments != c.treatments ||
          (c.recommendedTreatments ?? '').isNotEmpty &&
              ex.recommendedTreatments != c.recommendedTreatments ||
          (c.notes ?? '').isNotEmpty && ex.notes != c.notes) {
        updatedConds++;
      }
    }

    final localMedMap = <String, Medication>{};
    for (final m in local.currentMedications) {
      final k = MedicalTextExtractor.medicationDedupKey(m.name);
      if (k.isNotEmpty) localMedMap.putIfAbsent(k, () => m);
    }
    final seenIncomingMedKeys = <String>{};
    var newMeds = 0;
    var updatedMeds = 0;
    for (final m in incoming.currentMedications) {
      final k = MedicalTextExtractor.medicationDedupKey(m.name);
      if (k.isEmpty || !seenIncomingMedKeys.add(k)) continue;
      final ex = localMedMap[k];
      if (ex == null) {
        newMeds++;
      } else if ((m.dosage ?? '').isNotEmpty && ex.dosage != m.dosage ||
          (m.frequency ?? '').isNotEmpty && ex.frequency != m.frequency ||
          ex.isActive != m.isActive) {
        updatedMeds++;
      }
    }

    final localImpMap = {
      for (final i in local.implants) _normKey(i.name): i,
    };
    var newImps = 0;
    var updatedImps = 0;
    for (final i in incoming.implants) {
      final ex = localImpMap[_normKey(i.name)];
      if (ex == null) {
        newImps++;
      } else if ((i.brand ?? '').isNotEmpty && ex.brand != i.brand ||
          (i.notes ?? '').isNotEmpty && ex.notes != i.notes) {
        updatedImps++;
      }
    }

    final localContactKeys = local.emergencyContacts
        .map((c) => '${_normKey(c.name)}|${c.phone.trim()}')
        .toSet();
    final newContacts = incoming.emergencyContacts
        .where(
          (c) => !localContactKeys
              .contains('${_normKey(c.name)}|${c.phone.trim()}'),
        )
        .length;

    final existingFps = existingRecords
        .map((r) => _buildFingerprint(r.eventTime, r.type, r.content))
        .toSet();
    final dedupPool = List<HealthRecord>.from(existingRecords);
    var newRecs = 0;
    var dupRecs = 0;
    for (final item in bundle.records) {
      final itemTitle = item.structured[HealthRecord.kStructuredCustomTitleKey]
              ?.toString()
              .trim() ??
          '';
      final normalizedTime = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: item.eventTime,
        title: itemTitle,
        content: item.content,
      );
      final fp = _buildFingerprint(normalizedTime, item.type, item.content);
      final rawFp = _buildFingerprint(item.eventTime, item.type, item.content);
      final isPending =
          item.structured[HealthRecord.kStructuredPendingAiKey] == true;
      final semanticDup = isPending
          ? null
          : MedicalTextExtractor.findDuplicateRecord(
              existingRecords: dedupPool,
              eventDate: normalizedTime,
              type: item.type,
              title: itemTitle,
              content: item.content,
            );
      if (existingFps.contains(fp) ||
          existingFps.contains(rawFp) ||
          semanticDup != null) {
        dupRecs++;
      } else {
        existingFps.add(fp);
        dedupPool.add(HealthRecord.create(
          profileId: local.id,
          source: item.source,
          type: item.type,
          content: item.content,
          eventTime: normalizedTime,
          structured: item.structured,
        ));
        newRecs++;
      }
    }

    return ProfileDiffSummary(
      basicDiffs: basicDiffs,
      newAllergiesCount: newAllergies,
      newConditionsCount: newConds,
      updatedConditionsCount: updatedConds,
      newMedicationsCount: newMeds,
      updatedMedicationsCount: updatedMeds,
      newImplantsCount: newImps,
      updatedImplantsCount: updatedImps,
      newContactsCount: newContacts,
      newRecordsCount: newRecs,
      duplicateRecordsCount: dupRecs,
    );
  }

  static HealthProfile mergeProfiles(
    HealthProfile local,
    HealthProfile incoming, {
    ProfileConflictStrategy strategy = ProfileConflictStrategy.keepLocal,
  }) {
    final overwrite = strategy == ProfileConflictStrategy.overwriteWithIncoming;

    final allergies = <String>[...local.allergies];
    final allergySet = local.allergies.map(_normKey).toSet();
    for (final a in incoming.allergies) {
      if (allergySet.add(_normKey(a))) allergies.add(a);
    }

    final conditions = <ChronicCondition>[...local.conditions];
    final condIdx = <String, int>{
      for (var i = 0; i < conditions.length; i++) _normKey(conditions[i].name): i,
    };
    for (final c in incoming.conditions) {
      final idx = condIdx[_normKey(c.name)];
      if (idx == null) {
        condIdx[_normKey(c.name)] = conditions.length;
        conditions.add(c);
      } else if (overwrite) {
        conditions[idx] = ChronicCondition(
          name: conditions[idx].name,
          diagnosedYear: c.diagnosedYear ?? conditions[idx].diagnosedYear,
          status: c.status ?? conditions[idx].status,
          hospital: c.hospital ?? conditions[idx].hospital,
          treatments: c.treatments ?? conditions[idx].treatments,
          recommendedTreatments: c.recommendedTreatments ??
              conditions[idx].recommendedTreatments,
          notes: c.notes ?? conditions[idx].notes,
        );
      }
    }

    final medications = List<Medication>.from(
      MedicalTextExtractor.deduplicateMedications(local.currentMedications),
    );
    final medIdx = <String, int>{
      for (var i = 0; i < medications.length; i++)
        MedicalTextExtractor.medicationDedupKey(medications[i].name): i,
    };
    for (final m in incoming.currentMedications) {
      final cleanName = MedicalTextExtractor.normalizeMedicationName(m.name);
      if (cleanName.isEmpty) continue;
      final key = MedicalTextExtractor.medicationDedupKey(cleanName);
      if (key.isEmpty) continue;
      final idx = medIdx[key];
      if (idx == null) {
        medIdx[key] = medications.length;
        medications.add(Medication(
          id: m.id,
          name: cleanName,
          dosage: m.dosage,
          frequency: m.frequency,
          purpose: m.purpose,
          isActive: m.isActive,
          startDate: m.startDate,
        ));
      } else if (overwrite) {
        medications[idx] = Medication(
          id: medications[idx].id,
          name: medications[idx].name,
          dosage: m.dosage ?? medications[idx].dosage,
          frequency: m.frequency ?? medications[idx].frequency,
          purpose: m.purpose ?? medications[idx].purpose,
          isActive: m.isActive,
          startDate: m.startDate ?? medications[idx].startDate,
        );
      }
    }

    final implants = <MedicalImplant>[...local.implants];
    final impIdx = <String, int>{
      for (var i = 0; i < implants.length; i++) _normKey(implants[i].name): i,
    };
    for (final i in incoming.implants) {
      final idx = impIdx[_normKey(i.name)];
      if (idx == null) {
        impIdx[_normKey(i.name)] = implants.length;
        implants.add(i);
      } else if (overwrite) {
        implants[idx] = MedicalImplant(
          id: implants[idx].id,
          name: implants[idx].name,
          brand: i.brand ?? implants[idx].brand,
          implantDate: i.implantDate ?? implants[idx].implantDate,
          notes: i.notes ?? implants[idx].notes,
        );
      }
    }

    final contacts = <EmergencyContact>[...local.emergencyContacts];
    final contactKeys = contacts
        .map((c) => '${_normKey(c.name)}|${c.phone.trim()}')
        .toSet();
    for (final c in incoming.emergencyContacts) {
      final key = '${_normKey(c.name)}|${c.phone.trim()}';
      if (contactKeys.add(key)) contacts.add(c);
    }

    return HealthProfile(
      id: local.id,
      name: local.name,
      avatarPath: local.avatarPath,
      birthDate: overwrite
          ? (incoming.birthDate ?? local.birthDate)
          : (local.birthDate ?? incoming.birthDate),
      bloodType: overwrite
          ? (incoming.bloodType ?? local.bloodType)
          : (local.bloodType ?? incoming.bloodType),
      allergies: allergies,
      conditions: conditions,
      currentMedications: medications,
      implants: implants,
      emergencyContacts: contacts,
      createdAt: local.createdAt,
      updatedAt: DateTime.now(),
    );
  }

  static Future<File> exportProfileToFile({
    required HealthProfile profile,
    required HealthRecordDao recordDao,
    String? gender,
    bool includePhotos = true,
    bool isEnglish = false,
  }) async {
    final records = await recordDao.exportAll(profile.id);
    final photosById = <String, List<String>>{};

    if (includePhotos) {
      for (final r in records) {
        final encodedList = <String>[];
        for (final path in r.photoPaths) {
          final compressed = await PrivacyScrubber.resizePhotoForAiIsolate(path);
          if (compressed != null && compressed.isNotEmpty) {
            encodedList.add(base64Encode(compressed));
          }
        }
        if (encodedList.isNotEmpty) {
          photosById[r.id] = encodedList;
        }
      }
    }

    final map = buildBundleMap(
      profile: profile,
      records: records,
      gender: gender,
      photosBase64ByRecordId: photosById,
    );

    final dir = await getTemporaryDirectory();
    final safeName = profile.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
        .trim();
    final fileName =
        'healthmate_${safeName.isEmpty ? 'profile' : safeName}_${DateTime.now().millisecondsSinceEpoch}.hmshare.json';
    final outFile = File(p.join(dir.path, fileName));
    await outFile.writeAsString(jsonEncode(map), flush: true);
    return outFile;
  }

  static Future<FamilyImportResult> importBundleToDatabase({
    required SharedProfileBundle bundle,
    required HealthProfileDao profileDao,
    required HealthRecordDao recordDao,
    HealthProfile? mergeTarget,
    ProfileConflictStrategy conflictStrategy = ProfileConflictStrategy.keepLocal,
    String? customNewName,
  }) async {
    final String targetProfileId;
    final String targetProfileName;
    final Set<String> existingFps = <String>{};
    final List<HealthRecord> dedupPool = <HealthRecord>[];
    final bool merged = mergeTarget != null;

    if (mergeTarget != null) {
      final updated = mergeProfiles(
        mergeTarget,
        bundle.profile,
        strategy: conflictStrategy,
      );
      await profileDao.updateProfile(updated);
      final incomingGender = HealthProfileDao.normalizeGender(bundle.profileGender);
      if (incomingGender != null) {
        final localGender = await profileDao.getProfileGender(mergeTarget.id);
        if (localGender == null ||
            conflictStrategy == ProfileConflictStrategy.overwriteWithIncoming) {
          await profileDao.updateProfileGender(mergeTarget.id, incomingGender);
        }
      }
      targetProfileId = updated.id;
      targetProfileName = updated.name;

      final existingRecords = await recordDao.exportAll(mergeTarget.id);
      dedupPool.addAll(existingRecords);
      for (final r in existingRecords) {
        existingFps.add(_buildFingerprint(r.eventTime, r.type, r.content));
      }
    } else {
      final newProfile = HealthProfile(
        id: _uuid.v4(),
        name: (customNewName != null && customNewName.trim().isNotEmpty)
            ? customNewName.trim()
            : bundle.profile.name,
        birthDate: bundle.profile.birthDate,
        bloodType: bundle.profile.bloodType,
        allergies: bundle.profile.allergies,
        conditions: bundle.profile.conditions,
        currentMedications: bundle.profile.currentMedications,
        implants: bundle.profile.implants,
        emergencyContacts: bundle.profile.emergencyContacts,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await profileDao.insertProfile(newProfile);
      final incomingGender = HealthProfileDao.normalizeGender(bundle.profileGender);
      if (incomingGender != null) {
        await profileDao.updateProfileGender(newProfile.id, incomingGender);
      }
      targetProfileId = newProfile.id;
      targetProfileName = newProfile.name;
    }

    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory(p.join(appDir.path, 'photos'));
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }

    var imported = 0;
    var skipped = 0;
    var imgSeq = 0;
    final stamp = DateTime.now().millisecondsSinceEpoch;

    for (final item in bundle.records) {
      final itemTitle = item.structured[HealthRecord.kStructuredCustomTitleKey]
              ?.toString()
              .trim() ??
          '';
      final normalizedTime = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: item.eventTime,
        title: itemTitle,
        content: item.content,
      );
      final fp = _buildFingerprint(normalizedTime, item.type, item.content);
      final rawFp = _buildFingerprint(item.eventTime, item.type, item.content);
      final isPending =
          item.structured[HealthRecord.kStructuredPendingAiKey] == true;
      final semanticDup = isPending
          ? null
          : MedicalTextExtractor.findDuplicateRecord(
              existingRecords: dedupPool,
              eventDate: normalizedTime,
              type: item.type,
              title: itemTitle,
              content: item.content,
            );
      if (existingFps.contains(fp) ||
          existingFps.contains(rawFp) ||
          semanticDup != null) {
        skipped++;
        continue;
      }
      existingFps.add(fp);

      final savedPhotoPaths = <String>[];
      final savedPhotoHashes = <String>[];
      for (final b64 in item.allPhotosBase64) {
        try {
          final rawBytes = base64Decode(b64);
          savedPhotoHashes.add(PrivacyScrubber.computeBytesSha256(rawBytes));
          final file = File(
            p.join(photosDir.path, 'share_${stamp}_${imgSeq++}.jpg'),
          );
          await file.writeAsBytes(rawBytes, flush: true);
          savedPhotoPaths.add(file.path);
        } catch (_) {}
      }

      final structured = Map<String, dynamic>.from(item.structured);
      if (savedPhotoPaths.length > 1) {
        structured[HealthRecord.kStructuredPhotoPathsKey] = savedPhotoPaths;
      } else {
        structured.remove(HealthRecord.kStructuredPhotoPathsKey);
      }
      if (savedPhotoHashes.isNotEmpty) {
        structured[HealthRecord.kStructuredPhotoHashesKey] = savedPhotoHashes;
      }

      final record = HealthRecord(
        id: _uuid.v4(),
        profileId: targetProfileId,
        eventTime: normalizedTime,
        uploadTime: item.uploadTime,
        source: item.source,
        type: item.type,
        content: item.content,
        rawFilePath: savedPhotoPaths.isNotEmpty ? savedPhotoPaths.first : null,
        structured: structured,
        tags: item.tags,
      );
      await recordDao.insert(record);
      dedupPool.add(record);
      imported++;
    }

    return FamilyImportResult(
      profileId: targetProfileId,
      profileName: targetProfileName,
      importedRecords: imported,
      skippedDuplicates: skipped,
      mergedIntoExisting: merged,
    );
  }
}
