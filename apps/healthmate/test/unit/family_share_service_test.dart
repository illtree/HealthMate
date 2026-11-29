import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/family_share_service.dart';

void main() {
  group('FamilyShareService', () {
    test('能完整序列化与解析档案和病历分享包', () {
      final profile = HealthProfile(
        id: 'p-1',
        name: '蓝爸',
        birthDate: DateTime(1945, 5, 12),
        bloodType: 'A+',
        allergies: const ['青霉素'],
        conditions: const [ChronicCondition(name: '脑梗死', diagnosedYear: '2022')],
        currentMedications: [
          Medication.create(name: '阿司匹林', dosage: '100mg', frequency: '每日一次'),
        ],
        implants: const [],
        emergencyContacts: const [
          EmergencyContact(name: '蓝小妹', phone: '13800138000', relationship: '女儿'),
        ],
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 10, 26),
      );

      final record = HealthRecord.create(
        profileId: 'p-1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: 'CT诊断报告单\n诊断意见：脑内多发腔隙性脑梗死',
        eventTime: DateTime(2026, 10, 26, 10, 52),
      );

      final map = FamilyShareService.buildBundleMap(
        profile: profile,
        records: [record],
        gender: '男',
        photoBase64ByRecordId: {record.id: 'AQID'},
      );
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(map)));
      final parsed = FamilyShareService.parseBundleBytes(bytes);

      expect(parsed.profile.name, equals('蓝爸'));
      expect(parsed.profileGender, equals('男'));
      expect(parsed.profile.bloodType, equals('A+'));
      expect(parsed.profile.allergies, contains('青霉素'));
      expect(parsed.profile.conditions.first.name, equals('脑梗死'));
      expect(parsed.profile.currentMedications.first.name, equals('阿司匹林'));
      expect(parsed.records.length, equals(1));
      expect(parsed.records.first.photoBase64, equals('AQID'));
      expect(parsed.records.first.eventTime, equals(DateTime(2026, 10, 26, 10, 52)));
    });

    test('合并同名档案时自动去重过敏、用药与同日同内容记录', () {
      final local = HealthProfile(
        id: 'local-1',
        name: '蓝爸',
        allergies: const ['青霉素'],
        conditions: const [ChronicCondition(name: '高血压')],
        currentMedications: [Medication.create(name: '阿司匹林')],
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      final incoming = HealthProfile(
        id: 'inc-1',
        name: '蓝爸',
        bloodType: 'O+',
        allergies: const ['青霉素', '海鲜'],
        conditions: const [ChronicCondition(name: '高血压'), ChronicCondition(name: '脑梗死')],
        currentMedications: [Medication.create(name: '阿司匹林'), Medication.create(name: '阿托伐他汀')],
        createdAt: DateTime(2026, 2, 1),
        updatedAt: DateTime(2026, 2, 1),
      );

      final merged = FamilyShareService.mergeProfiles(local, incoming);
      expect(merged.bloodType, equals('O+'));
      expect(merged.allergies, equals(['青霉素', '海鲜']));
      expect(merged.conditions.map((e) => e.name), equals(['高血压', '脑梗死']));
      expect(merged.currentMedications.map((e) => e.name), equals(['阿司匹林', '阿托伐他汀']));

      final existingRecord = HealthRecord.create(
        profileId: 'local-1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '总前列腺特异性抗原 4.000',
        eventTime: DateTime(2026, 10, 26, 10, 19),
      );
      final dupIncoming = SharedRecordItem(
        eventTime: DateTime(2026, 10, 26, 11, 0),
        uploadTime: DateTime(2026, 10, 26, 11, 0),
        source: RecordSource.photo,
        type: RecordType.report,
        content: '总前列腺特异性抗原 4.000',
      );
      expect(FamilyShareService.isDuplicateRecord(dupIncoming, [existingRecord]), isTrue);
    });

    test('同名档案存在内容差异时，可分析差异并支持保留本机或以收到档案更新', () {
      final local = HealthProfile(
        id: 'local-1',
        name: '蓝玉平',
        birthDate: DateTime(1945, 5, 12),
        bloodType: 'A+',
        allergies: const ['青霉素'],
        conditions: const [ChronicCondition(name: '高血压', notes: '轻度')],
        currentMedications: [
          Medication(id: 'm1', name: '阿司匹林', dosage: '100mg', isActive: true),
        ],
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      final incoming = HealthProfile(
        id: 'inc-1',
        name: '蓝玉平',
        birthDate: DateTime(1945, 5, 12),
        bloodType: 'O+',
        allergies: const ['青霉素'],
        conditions: const [ChronicCondition(name: '高血压', notes: '2级')],
        currentMedications: [
          Medication(id: 'm2', name: '阿司匹林', dosage: '50mg', isActive: false),
        ],
        createdAt: DateTime(2026, 2, 1),
        updatedAt: DateTime(2026, 2, 1),
      );
      final bundle = SharedProfileBundle(
        schemaVersion: 1,
        exportedAt: DateTime(2026, 10, 26),
        profile: incoming,
        profileGender: '男',
        records: const [],
      );

      final diff = FamilyShareService.analyzeMergeDiff(
        local: local,
        localGender: '女',
        existingRecords: const [],
        bundle: bundle,
      );
      expect(diff.hasConflicts, isTrue);
      expect(diff.basicDiffs.length, equals(2));
      expect(diff.updatedMedicationsCount, equals(1));
      expect(diff.updatedConditionsCount, equals(1));

      final keepLocalMerged = FamilyShareService.mergeProfiles(
        local,
        incoming,
        strategy: ProfileConflictStrategy.keepLocal,
      );
      expect(keepLocalMerged.bloodType, equals('A+'));
      expect(keepLocalMerged.currentMedications.first.dosage, equals('100mg'));

      final overwriteMerged = FamilyShareService.mergeProfiles(
        local,
        incoming,
        strategy: ProfileConflictStrategy.overwriteWithIncoming,
      );
      expect(overwriteMerged.bloodType, equals('O+'));
      expect(overwriteMerged.conditions.first.notes, equals('2级'));
      expect(overwriteMerged.currentMedications.first.dosage, equals('50mg'));
      expect(overwriteMerged.currentMedications.first.isActive, isFalse);
    });
  });
}
