import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/family_share_service.dart';

void main() {
  test('buildBundleMap excludes API keys and round-trips through parseBundleBytes', () {
    final now = DateTime(2026, 11, 20);
    final profile = HealthProfile(
      id: 'p1',
      name: 'Dad',
      birthDate: DateTime(1960, 5, 1),
      bloodType: 'O+',
      allergies: const ['Penicillin'],
      conditions: const [ChronicCondition(name: 'Hypertension')],
      currentMedications: [
        Medication(
          id: 'm1',
          name: 'Amlodipine',
          dosage: '5mg',
          frequency: 'QD',
          isActive: true,
        ),
      ],
      createdAt: now,
      updatedAt: now,
    );
    final rec = HealthRecord.create(
      profileId: 'p1',
      source: RecordSource.photo,
      type: RecordType.report,
      content: 'BP 130/80',
      eventTime: now,
    );

    final map = FamilyShareService.buildBundleMap(
      profile: profile,
      records: [rec],
      gender: 'Male',
      exportedAt: now,
    );
    final encodedStr = jsonEncode(map);
    expect(encodedStr.contains('apiKey'), isFalse);
    expect(encodedStr.contains('HMAI1:'), isFalse);

    final parsed = FamilyShareService.parseBundleBytes(
      Uint8List.fromList(utf8.encode(encodedStr)),
    );
    expect(parsed.profile.name, equals('Dad'));
    expect(parsed.profileGender, equals('男'));
    expect(parsed.records.length, equals(1));
  });

  test('analyzeMergeDiff and mergeProfiles handle overwriteWithIncoming', () {
    final now = DateTime(2026, 11, 20);
    final local = HealthProfile(
      id: 'local-1',
      name: 'Mom',
      bloodType: 'A+',
      allergies: const ['Seafood'],
      conditions: const [ChronicCondition(name: 'Diabetes', notes: 'old')],
      currentMedications: const [],
      createdAt: now,
      updatedAt: now,
    );
    final incoming = HealthProfile(
      id: 'inc-1',
      name: 'Mom',
      bloodType: 'B+',
      allergies: const ['Seafood', 'Sulfa'],
      conditions: const [ChronicCondition(name: 'Diabetes', notes: 'new')],
      currentMedications: [
        Medication(id: 'm2', name: 'Metformin', isActive: true),
      ],
      createdAt: now,
      updatedAt: now,
    );
    final bundle = SharedProfileBundle(
      schemaVersion: 1,
      exportedAt: now,
      profile: incoming,
      profileGender: '女',
      records: const [],
    );

    final diff = FamilyShareService.analyzeMergeDiff(
      local: local,
      localGender: '女',
      existingRecords: const [],
      bundle: bundle,
      isEnglish: true,
    );
    expect(diff.hasConflicts, isTrue);
    expect(diff.newAllergiesCount, equals(1));
    expect(diff.updatedConditionsCount, equals(1));

    final merged = FamilyShareService.mergeProfiles(
      local,
      incoming,
      strategy: ProfileConflictStrategy.overwriteWithIncoming,
    );
    expect(merged.bloodType, equals('B+'));
    expect(merged.allergies, containsAll(['Seafood', 'Sulfa']));
    expect(merged.conditions.first.notes, equals('new'));
    expect(merged.currentMedications.first.name, equals('Metformin'));
  });
}
