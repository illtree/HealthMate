import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthmate/core/database/providers.dart';
import 'package:healthmate/core/models/health_profile.dart';
import 'package:healthmate/core/models/health_record.dart';
import 'package:healthmate/core/services/ai_export_formatter.dart';
import 'package:healthmate/core/services/ai_vision_service.dart';
import 'package:healthmate/core/services/family_share_service.dart';
import 'package:healthmate/core/services/medical_text_extractor.dart';
import 'package:healthmate/core/services/privacy_scrubber.dart';
import 'package:image/image.dart' as img;

class _MemoryAppPrefsStore implements AppPrefsStore {
  final Map<String, String> _data = {};

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }
}

Uint8List _makeSyntheticReportJpg(int width, int height) {
  final canvas = img.Image(width: width, height: height);
  img.fill(canvas, color: img.ColorRgb8(248, 248, 248));
  return Uint8List.fromList(img.encodeJpg(canvas, quality: 85));
}

void main() {
  group('End-to-End Real-World Clinical Simulations', () {
    test('Sim-1: 6-page mixed capture with P0..P5 corner badges, 1-based AI reply, and 10^9 unit cleanup', () {
      final rawImages = List.generate(6, (_) => _makeSyntheticReportJpg(900, 1200));
      final stampedBytes = <Uint8List>[];
      for (var i = 0; i < rawImages.length; i++) {
        final stamped = PrivacyScrubber.compressImageBytesSync(
          rawImages[i],
          indexBadge: i,
        );
        expect(stamped, isNotNull);
        stampedBytes.add(stamped!);
        final decoded = img.decodeImage(stamped);
        expect(decoded, isNotNull);
        expect(decoded!.getPixel(18, 18).r.toInt(), lessThan(80));
      }

      final prompt = AiExportFormatter.buildBatchCapturePrompt(
        photoCount: 6,
        patientName: '患者甲',
        referenceDate: DateTime(2026, 12, 4),
      );
      expect(prompt, contains('2026-12-04'));
      expect(prompt, contains('P0'));
      expect(prompt, contains('P5'));

      const externalReply = '''
【HEALTHMATE_IMPORT】
{
  "reports": [
    {
      "date": "2026-10-26",
      "type": "report",
      "title": "血常规检验报告",
      "photo_indices": [1],
      "content": "患者姓名：患者甲；白细胞计数5.1910^9/L；中性粒细胞百分比64.3%"
    },
    {
      "date": "2026-10-26",
      "type": "medicalNote",
      "title": "神经内科汉密尔顿量表",
      "photo_indices": [2, 3, 4],
      "content": "汉密尔顿焦虑量表总分 14 分；抑郁量表总粗分 11 分"
    },
    {
      "date": "2026-10-26",
      "type": "report",
      "title": "凝血检验报告单",
      "photo_indices": [5, 6],
      "content": "凝血酶原时间活动度84%；凝血酶原时间13.4s"
    }
  ],
  "profile_suggestions": {"allergies": [], "conditions": [], "medications": []}
}
【/HEALTHMATE_IMPORT】
''';

      final parsed = AiExportFormatter.parseExternalAiResponse(externalReply);
      final normalized = AiExportFormatter.normalizeBatchReportIndices(
        parsed.reports,
        6,
      );
      expect(normalized.length, equals(3));
      expect(normalized[0].photoIndices, equals([0]));
      expect(normalized[1].photoIndices, equals([1, 2, 3]));
      expect(normalized[2].photoIndices, equals([4, 5]));

      final cleanCbc = PrivacyScrubber.stripIrrelevantReportFields(
        normalized[0].correctedContent,
        patientName: '患者甲',
      );
      expect(cleanCbc.contains('患者甲'), isFalse);
      expect(cleanCbc, contains('5.19×10^9/L'));
    });

    test('Sim-2: built-in multi-photo API sends P0..P1 tags, corrects uncalibrated monitor 2024 year, preserves 2024 hospital lab', () async {
      late String sentPayload;
      final svc = AiVisionService(
        transport: (uri, headers, body) async {
          sentPayload = body;
          return jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'reports': [
                      {
                        'date': '2024-12-04',
                        'type': 'other',
                        'title': '血压检测记录',
                        'photo_indices': [1],
                        'content': '设备显示年份：2024年；高压（收缩压）：132 mmHg；低压：90 mmHg'
                      },
                      {
                        'date': '2024-12-04',
                        'type': 'other',
                        'title': '血糖检测记录',
                        'photo_indices': [2],
                        'content': '检测时间：12月04日 5:13；血糖：9.9 mmol/L'
                      },
                      {
                        'date': '2024-10-26',
                        'type': 'report',
                        'title': '凝血检验报告单',
                        'photo_indices': [3],
                        'content': '某市中心医院检验科报告单；凝血酶原时间活动度84%；凝血酶原时间13.4s'
                      }
                    ],
                    'profile_suggestions': {
                      'allergies': [],
                      'conditions': ['脑血管病'],
                      'medications': ['阿司匹林肠溶片']
                    }
                  })
                }
              }
            ]
          });
        },
      );

      final today = DateTime(2026, 12, 4, 13, 30);
      final batch = await svc.analyzeMedicalPhotos(
        config: const AiConfig(
          preset: AiProviderPreset.deepseek,
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-flash',
          apiKey: 'sk-sim-key',
        ),
        jpegPhotos: [
          _makeSyntheticReportJpg(300, 300),
          _makeSyntheticReportJpg(300, 300),
          _makeSyntheticReportJpg(300, 300),
        ],
        referenceDate: today,
      );

      expect(sentPayload, contains('[Photo index 0 / P0]'));
      expect(sentPayload, contains('[Photo index 2 / P2]'));
      expect(sentPayload, contains('2026-12-04'));
      expect(batch.reports[0].photoIndices, equals([0]));
      expect(batch.reports[1].photoIndices, equals([1]));
      expect(batch.reports[2].photoIndices, equals([2]));

      final bpDate = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: batch.reports[0].eventDate,
        title: batch.reports[0].title,
        content: batch.reports[0].content,
        referenceDate: today,
      );
      final glucoseDate = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: batch.reports[1].eventDate,
        title: batch.reports[1].title,
        content: batch.reports[1].content,
        referenceDate: today,
      );
      final labDate = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: batch.reports[2].eventDate,
        title: batch.reports[2].title,
        content: batch.reports[2].content,
        referenceDate: today,
      );

      expect(bpDate.year, equals(2026));
      expect(glucoseDate.year, equals(2026));
      expect(labDate, equals(DateTime(2024, 10, 26)));
    });

    test('Sim-3: separate-session duplicate scan is flagged while distinct same-day BP reading passes', () {
      final archivedLab = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        eventTime: DateTime(2026, 10, 26),
        content: '凝血酶原时间活动度84%；凝血酶原时间13.4s；国际标准化比值1.12；纤维蛋白原3.21g/L',
        structured: const {HealthRecord.kStructuredCustomTitleKey: '凝血检验报告单'},
      );
      final archivedBpMorning = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.other,
        eventTime: DateTime(2026, 12, 4, 7, 30),
        content: '高压（收缩压）：132 mmHg；低压：90 mmHg；脉搏：74次/分',
        structured: const {HealthRecord.kStructuredCustomTitleKey: '血压检测记录'},
      );
      final existing = [archivedLab, archivedBpMorning];

      final rescanLab = MedicalTextExtractor.findDuplicateRecord(
        existingRecords: existing,
        eventDate: DateTime(2026, 10, 26),
        type: RecordType.report,
        title: '凝血检验报告',
        content: '凝血酶原活动度 84%，PT 13.4s，INR 1.12，FIB 3.21 g/L',
      );
      expect(rescanLab?.id, equals(archivedLab.id));

      final afternoonBp = MedicalTextExtractor.findDuplicateRecord(
        existingRecords: existing,
        eventDate: DateTime(2026, 12, 4, 16, 0),
        type: RecordType.other,
        title: '血压检测记录',
        content: '高压（收缩压）：121 mmHg；低压：79 mmHg；脉搏：68次/分',
      );
      expect(afternoonBp, isNull);
    });

    test('Sim-4: long-term oral aspirin note & HMAI1 share isolation work together safely', () {
      final info = MedicalTextExtractor.extractMedicalInfo(
        '临床诊断：脑血管病。医嘱：长期口服阿司匹林肠溶片 100mg qd，阿托伐他汀钙片 20mg qn。',
      );
      expect(info.allergies, isEmpty);
      expect(info.medications.map((m) => m.name), contains('阿司匹林肠溶片'));

      const cfg = AiConfig(
        preset: AiProviderPreset.deepseek,
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-flash',
        apiKey: 'sk-secret-do-not-export',
      );
      final token = cfg.encodeShareToken();
      expect(AiConfig.decodeShareToken(token).apiKey, equals('sk-secret-do-not-export'));

      final now = DateTime(2026, 12, 4);
      final bundle = FamilyShareService.buildBundleMap(
        profile: HealthProfile(
          id: 'p1',
          name: '测试档案',
          createdAt: now,
          updatedAt: now,
        ),
        records: const [],
        gender: '男',
        exportedAt: now,
      );
      final bundleJson = jsonEncode(bundle);
      expect(bundleJson.contains('sk-secret-do-not-export'), isFalse);
      expect(bundleJson.contains('HMAI1:'), isFalse);
    });

    test('Sim-5: SHA-256 pre-AI guard blocks identical photo re-upload at 0 API cost and clamps future year', () async {
      final samplePhoto = _makeSyntheticReportJpg(400, 500);
      final hash = PrivacyScrubber.computeBytesSha256(samplePhoto);
      final archived = HealthRecord.create(
        profileId: 'p1',
        source: RecordSource.photo,
        type: RecordType.report,
        content: '甘油三酯 1.8 mmol/L',
        structured: {
          HealthRecord.kStructuredPhotoHashesKey: [hash],
          HealthRecord.kStructuredCustomTitleKey: '血脂检查',
        },
      );

      final archivedHashes = await PrivacyScrubber.collectArchivedPhotoHashes([archived]);
      expect(archivedHashes.contains(hash), isTrue);

      var apiCallCount = 0;
      final svc = AiVisionService(
        transport: (_, __, ___) async {
          apiCallCount++;
          return '{}';
        },
      );
      if (!archivedHashes.contains(hash)) {
        await svc.analyzeMedicalPhotos(
          config: const AiConfig(
            preset: AiProviderPreset.deepseek,
            baseUrl: 'https://api.deepseek.com/v1',
            model: 'deepseek-flash',
            apiKey: 'sk-test',
          ),
          jpegPhotos: [samplePhoto],
        );
      }
      expect(apiCallCount, equals(0));

      final clamped = MedicalTextExtractor.normalizeCapturedRecordDate(
        parsedDate: DateTime(2029, 5, 10),
        title: '血压检测记录',
        content: '收缩压 126 mmHg，舒张压 78 mmHg',
        referenceDate: DateTime(2026, 12, 4, 10, 0),
      );
      expect(clamped.year, equals(2026));
      expect(clamped.month, equals(12));
      expect(clamped.day, equals(4));
    });

    test('Sim-6: cold-start container restart preserves API Key and active profile ID across disposal', () async {
      final backingStore = _MemoryAppPrefsStore();

      final session1 = ProviderContainer(
        overrides: [appPrefsStoreProvider.overrideWithValue(backingStore)],
      );
      const savedCfg = AiConfig(
        preset: AiProviderPreset.deepseek,
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-flash',
        apiKey: 'sk-cold-start-survivor',
      );
      await session1.read(aiConfigProvider.notifier).saveConfig(savedCfg);
      await savePersistedActiveProfileId('profile-elder-01', store: backingStore);
      session1.dispose();

      // 模拟系统杀死进程并冷启动后的新容器实例
      final session2 = ProviderContainer(
        overrides: [appPrefsStoreProvider.overrideWithValue(backingStore)],
      );
      addTearDown(session2.dispose);

      await session2.read(aiConfigProvider.notifier).ensureLoaded();
      final restored = session2.read(aiConfigProvider);
      expect(restored.isConfigured, isTrue);
      expect(restored.preset, equals(AiProviderPreset.deepseek));
      expect(restored.model, equals('deepseek-flash'));
      expect(restored.apiKey, equals('sk-cold-start-survivor'));

      final restoredProfileId = await loadPersistedActiveProfileId(store: backingStore);
      expect(restoredProfileId, equals('profile-elder-01'));
    });

    test('Sim-7: upside-down bottle rotation (180 deg) and medication dedup protect clinical accuracy', () {
      final upsideDown = _makeSyntheticReportJpg(160, 100);
      final rot90 = PrivacyScrubber.rotateImageBytes90CwSync(upsideDown);
      expect(rot90, isNotNull);
      final dec90 = img.decodeImage(rot90!);
      expect(dec90!.width, equals(100));
      expect(dec90.height, equals(160));

      final rot180 = PrivacyScrubber.rotateImageBytes90CwSync(rot90);
      expect(rot180, isNotNull);
      final dec180 = img.decodeImage(rot180!);
      expect(dec180!.width, equals(160));
      expect(dec180.height, equals(100));

      final cleanedMeds = MedicalTextExtractor.deduplicateMedications([
        Medication.create(name: '布瑞派唑（拟调整）'),
        Medication.create(name: '布瑞派唑'),
        Medication.create(name: '予奥氮平半片'),
      ]);
      expect(cleanedMeds.map((m) => m.name).toList(), equals(['布瑞派唑', '奥氮平半片']));
    });
  });
}
