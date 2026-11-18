import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/models/health_profile.dart';

void main() {
  group('HealthRecord', () {
    test('create() 自动生成 ID 和 uploadTime', () {
      final record = HealthRecord.create(
        profileId: 'profile-1',
        source: RecordSource.voice,
        type: RecordType.symptom,
        content: '今天膝盖有点酸',
      );

      expect(record.id, isNotEmpty);
      expect(record.uploadTime, isA<DateTime>());
      expect(record.eventTime, isA<DateTime>());
      // 默认 eventTime ≈ uploadTime（允许1秒误差）
      expect(
        record.eventTime.difference(record.uploadTime).inSeconds.abs(),
        lessThan(2),
      );
    });

    test('create() 允许自定义 eventTime（三天前的化验单）', () {
      final threeDaysAgo = DateTime.now().subtract(const Duration(days: 3));
      final record = HealthRecord.create(
        profileId: 'profile-1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '血常规检验报告',
        eventTime: threeDaysAgo,
      );

      expect(record.eventTime.day, equals(threeDaysAgo.day));
      // uploadTime 仍然是今天
      expect(record.uploadTime.day, equals(DateTime.now().day));
    });

    test('summary 超过50字自动截断并加省略号', () {
      final longContent = '这是一段很长的健康记录，描述了患者今天的详细症状，包括头晕、乏力、膝盖酸痛，同时血压偏高，建议及时就医。';
      final record = HealthRecord.create(
        profileId: 'profile-1',
        source: RecordSource.text,
        type: RecordType.symptom,
        content: longContent,
      );

      expect(record.summary.length, lessThanOrEqualTo(53)); // 50字 + '...'
      expect(record.summary.endsWith('...'), isTrue);
    });

    test('summary 不超过50字不截断', () {
      const shortContent = '今天感觉不错';
      final record = HealthRecord.create(
        profileId: 'profile-1',
        source: RecordSource.voice,
        type: RecordType.symptom,
        content: shortContent,
      );

      expect(record.summary, equals(shortContent));
    });

    test('sourceLabel 返回正确的中文标签', () {
      final photoRecord = HealthRecord.create(
        profileId: 'p1', source: RecordSource.photo,
        type: RecordType.report, content: '报告',
      );
      expect(photoRecord.sourceLabel, contains('拍照'));

      final voiceRecord = HealthRecord.create(
        profileId: 'p1', source: RecordSource.voice,
        type: RecordType.symptom, content: '头疼',
      );
      expect(voiceRecord.sourceLabel, contains('语音'));

      final aiRecord = HealthRecord.create(
        profileId: 'p1', source: RecordSource.aiResponse,
        type: RecordType.aiReply, content: 'AI建议多喝水',
      );
      expect(aiRecord.sourceLabel, contains('AI'));
    });

    test('toMap/fromMap 序列化往返一致', () {
      final original = HealthRecord.create(
        profileId: 'profile-1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '血常规正常',
        rawFilePath: '/data/files/report.jpg',
        tags: ['血常规', '正常'],
      );

      final map = original.toMap();
      final restored = HealthRecord.fromMap(map);

      expect(restored.id, equals(original.id));
      expect(restored.profileId, equals(original.profileId));
      expect(restored.source, equals(original.source));
      expect(restored.type, equals(original.type));
      expect(restored.content, equals(original.content));
      expect(restored.rawFilePath, equals(original.rawFilePath));
      expect(restored.tags, equals(original.tags));
    });

    test('软删除：isDeleted 默认为 false', () {
      final record = HealthRecord.create(
        profileId: 'p1', source: RecordSource.text,
        type: RecordType.other, content: '测试',
      );
      expect(record.isDeleted, isFalse);
      expect(record.isArchived, isFalse);
    });

    test('copyWith 只更新指定字段，其他字段不变', () {
      final original = HealthRecord.create(
        profileId: 'p1', source: RecordSource.text,
        type: RecordType.symptom, content: '原内容',
      );
      final updated = original.copyWith(content: '新内容', isDeleted: true);

      expect(updated.id, equals(original.id));
      expect(updated.profileId, equals(original.profileId));
      expect(updated.content, equals('新内容'));
      expect(updated.isDeleted, isTrue);
      expect(updated.source, equals(original.source)); // 未变
    });
  });

  group('HealthProfile', () {
    test('create() 自动生成 ID 和时间戳', () {
      final profile = HealthProfile.create(name: '张建国');
      expect(profile.id, isNotEmpty);
      expect(profile.name, equals('张建国'));
      expect(profile.createdAt, isA<DateTime>());
    });

    test('age 计算正确', () {
      final profile = HealthProfile(
        id: 'p1',
        name: '测试',
        birthDate: DateTime(1958, 6, 15), // 68岁
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      // 允许±1岁误差（取决于测试运行时间）
      expect(profile.age, greaterThanOrEqualTo(67));
      expect(profile.age, lessThanOrEqualTo(69));
    });

    test('age 未填写生日时返回 null', () {
      final profile = HealthProfile.create(name: '未填写');
      expect(profile.age, isNull);
    });

    test('toAiContext 包含过敏信息和免责声明', () {
      final profile = HealthProfile(
        id: 'p1',
        name: '张建国',
        bloodType: 'A+',
        allergies: const ['青霉素', '花粉'],
        conditions: const [ChronicCondition(name: '高血压')],
        currentMedications: const [
          Medication(id: 'm1', name: '拜阿司匹林', dosage: '100mg', frequency: '每日一次'),
        ],
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final context = profile.toAiContext();

      expect(context, contains('青霉素'));       // 过敏史
      expect(context, contains('高血压'));       // 慢性病
      expect(context, contains('拜阿司匹林'));   // 用药
      expect(context, contains('遵照医嘱'));     // 免责声明必须有
      expect(context, isNot(contains('张建国'))); // 真实姓名不应出现（脱敏）
    });
  });
}
