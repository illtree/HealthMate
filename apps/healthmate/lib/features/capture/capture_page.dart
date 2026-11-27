import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../../core/database/providers.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';
import '../../core/services/ai_vision_ocr_service.dart';
import '../../core/services/duplicate_detector.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../core/services/ocr_post_processor.dart';
import '../settings/settings_page.dart';

enum _DuplicateAction { cancel, replace, keepBoth }

/// 拍照 + OCR 录入页
class CapturePage extends ConsumerStatefulWidget {
  const CapturePage({super.key});

  @override
  ConsumerState<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends ConsumerState<CapturePage> {
  File? _imageFile;
  bool _isOcrRunning = false;
  bool _isAiOcrRunning = false;
  bool _isSaving = false;
  RecordType _selectedType = RecordType.report;
  DateTime _eventTime = DateTime.now();
  bool _isEventTimeAutoExtracted = false;
  bool _userEditedEventTime = false;
  final _textController = TextEditingController();

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pickFromCamera() async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (xFile == null) return;
    await _handleImage(File(xFile.path));
  }

  Future<void> _pickFromGallery() async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(source: ImageSource.gallery);
    if (xFile == null) return;
    await _handleImage(File(xFile.path));
  }

  Future<void> _handleImage(File file) async {
    setState(() {
      _imageFile = file;
      _textController.text = '';
      _isOcrRunning = true;
      _eventTime = DateTime.now();
      _isEventTimeAutoExtracted = false;
      _userEditedEventTime = false;
    });

    _runOcr(file);
  }

  Future<void> _runOcr(File file) async {
    String? enhancedPath;
    try {
      enhancedPath = await OcrPostProcessor.preprocessForOcr(file.path);
      final targetPath = enhancedPath ?? file.path;

      final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
      final inputImage = InputImage.fromFilePath(targetPath);
      final result = await recognizer.processImage(inputImage);
      await recognizer.close();

      final ocrLines = <OcrTextLine>[];
      for (final block in result.blocks) {
        for (final line in block.lines) {
          final box = line.boundingBox;
          ocrLines.add(OcrTextLine(
            text: line.text,
            left: box.left,
            top: box.top,
            right: box.right,
            bottom: box.bottom,
          ));
        }
      }

      final composed = ocrLines.isNotEmpty
          ? OcrPostProcessor.composeLines(ocrLines)
          : result.text.trim();
      final normalized = OcrPostProcessor.normalizeMedicalText(composed);
      final extractedTime = MedicalTextExtractor.extractEventTime(normalized);
      final text = OcrPostProcessor.stripIrrelevantReportFields(normalized);

      if (mounted) {
        setState(() {
          _isOcrRunning = false;
          _textController.text = text;
          if (!_userEditedEventTime && extractedTime != null) {
            _eventTime = extractedTime;
            _isEventTimeAutoExtracted = true;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isOcrRunning = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('离线 OCR 识别失败，可尝试右上角“AI 精准识图”或手动输入\n$e'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } finally {
      if (enhancedPath != null) {
        try {
          final tmp = File(enhancedPath);
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _runAiVisionOcr() async {
    final file = _imageFile;
    if (file == null || _isAiOcrRunning || _isSaving) return;

    var config = await AiVisionOcrService.loadConfig();
    if (!config.hasApiKey) {
      if (!mounted) return;
      final goConfig = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('尚未配置 AI 接口'),
          content: const Text(
            '使用“AI 精准识图”需要先填写 API Key（支持智谱 GLM 免费版、通义千问等）。是否现在配置？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('暂不'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('去配置'),
            ),
          ],
        ),
      );
      if (goConfig != true || !mounted) return;
      final saved = await showAiConfigDialog(context);
      if (!saved || !mounted) return;
      config = await AiVisionOcrService.loadConfig();
      if (!config.hasApiKey) return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认使用 AI 精准识图'),
        content: Text(
          '将把当前这张图片发送至你配置的模型（${config.model}）提取文字，不会上传你的健康档案等其他信息。\n是否继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('开始识别'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isAiOcrRunning = true);
    try {
      final rawText = await AiVisionOcrService.recognizeImage(file.path);
      final extractedTime = MedicalTextExtractor.extractEventTime(rawText);
      final cleanedText =
          OcrPostProcessor.stripIrrelevantReportFields(rawText);

      if (mounted) {
        setState(() {
          _textController.text = cleanedText;
          if (!_userEditedEventTime && extractedTime != null) {
            _eventTime = extractedTime;
            _isEventTimeAutoExtracted = true;
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ AI 精准识图完成，已精简无关表头并保留报告时间'),
            backgroundColor: Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isAiOcrRunning = false);
    }
  }

  Future<void> _pickEventDate() async {
    final now = DateTime.now();
    final lastDate = DateTime(now.year, now.month, now.day);
    final firstDate = DateTime(1990);
    var initialDate =
        DateTime(_eventTime.year, _eventTime.month, _eventTime.day);
    if (initialDate.isAfter(lastDate)) initialDate = lastDate;
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: '选择报告/检查产生日期',
    );
    if (picked == null || !mounted) return;

    final isToday = picked.year == now.year &&
        picked.month == now.month &&
        picked.day == now.day;
    setState(() {
      _eventTime = isToday
          ? DateTime(picked.year, picked.month, picked.day, now.hour, now.minute)
          : DateTime(picked.year, picked.month, picked.day);
      _userEditedEventTime = true;
      _isEventTimeAutoExtracted = false;
    });
  }

  Future<void> _saveRecord() async {
    final content = _textController.text.trim();
    if (_imageFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先拍照或选择图片')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final profileId = ref.read(currentProfileIdProvider);
      if (profileId == null) return;

      final dao = ref.read(recordDaoProvider);

      if (content.isNotEmpty) {
        final recent =
            await dao.getRecentRecords(profileId: profileId, days: 90);
        final dup = DuplicateDetector.findDuplicate(content, recent);
        if (dup != null && mounted) {
          final action = await _askDuplicateAction(dup);
          if (action == _DuplicateAction.cancel) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已取消，未重复保存')),
              );
              Navigator.of(context).pop();
            }
            return;
          }
          if (action == _DuplicateAction.replace) {
            await dao.softDelete(dup.existing.id);
            ref.read(timelineProvider.notifier).removeRecord(dup.existing.id);
          }
        }
      }

      DateTime finalEventTime = _eventTime;
      if (!_userEditedEventTime &&
          !_isEventTimeAutoExtracted &&
          content.isNotEmpty) {
        final fallbackTime = MedicalTextExtractor.extractEventTime(content);
        if (fallbackTime != null) {
          finalEventTime = fallbackTime;
        }
      }

      final savedPath = await _saveImageFile(_imageFile!);

      final record = HealthRecord.create(
        profileId: profileId,
        source: RecordSource.photo,
        type: _selectedType,
        content: content.isEmpty ? '（图片记录，OCR未识别到文字）' : content,
        eventTime: finalEventTime,
        rawFilePath: savedPath,
      );

      await dao.insert(record);
      await ref.read(timelineProvider.notifier).refresh();
      ref.invalidate(recentRecordsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('✅ 已保存到记录'),
            backgroundColor: Color(0xFF1A7A6E),
          ),
        );
        if (content.isNotEmpty) {
          await _maybePromptSyncProfile(content);
        }
        if (mounted) {
          Navigator.of(context).pop();
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<_DuplicateAction> _askDuplicateAction(DuplicateMatch match) async {
    final t = match.existing.eventTime;
    final dateStr =
        '${t.month}月${t.day}日 ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

    final res = await showDialog<_DuplicateAction>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('发现疑似重复记录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              match.reason,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Color(0xFFD32F2F),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '已有记录（$dateStr · ${match.existing.typeLabel}）：\n${match.existing.summary}',
              style: const TextStyle(
                fontSize: 15,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              '是否不需要重复保存，或替换原记录？',
              style: TextStyle(fontSize: 15, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _DuplicateAction.keepBoth),
            child: const Text('仍保留两份'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _DuplicateAction.replace),
            child: const Text('替换原记录'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, _DuplicateAction.cancel),
            child: const Text('不用保存'),
          ),
        ],
      ),
    );
    return res ?? _DuplicateAction.cancel;
  }

  Future<String> _saveImageFile(File source) async {
    final appDir = await getApplicationDocumentsDirectory();
    final imgDir = Directory(p.join(appDir.path, 'photos'));
    if (!await imgDir.exists()) await imgDir.create(recursive: true);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final dest = File(p.join(imgDir.path, 'photo_$timestamp.jpg'));
    await source.copy(dest.path);
    return dest.path;
  }

  Future<void> _maybePromptSyncProfile(String content) async {
    final profile = ref.read(currentProfileProvider).valueOrNull;
    if (profile == null) return;

    final raw = MedicalTextExtractor.extractMedicalInfo(content);
    final newAllergies =
        raw.allergies.where((a) => !profile.allergies.contains(a)).toList();
    final newConditions = raw.conditions
        .where((c) => !profile.conditions.any((e) => e.name == c.name))
        .toList();
    final newMeds = raw.medications
        .where((m) => !profile.currentMedications.any((e) => e.name == m.name))
        .toList();

    if (newAllergies.isEmpty && newConditions.isEmpty && newMeds.isEmpty) {
      return;
    }

    final selectedAllergies = Set<String>.from(newAllergies);
    final selectedConditions = Set<String>.from(newConditions.map((e) => e.name));
    final selectedMeds = Set<String>.from(newMeds.map((e) => e.id));

    final shouldSync = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '发现可同步到「${profile.name}」档案的信息',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                const Text(
                  '请核对勾选要加入健康档案的项目：',
                  style: TextStyle(fontSize: 15, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ...newAllergies.map((a) => CheckboxListTile(
                            value: selectedAllergies.contains(a),
                            title: Text('⚠️ 过敏原：$a',
                                style: const TextStyle(fontSize: 17)),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selectedAllergies.add(a);
                              } else {
                                selectedAllergies.remove(a);
                              }
                            }),
                          )),
                      ...newConditions.map((c) => CheckboxListTile(
                            value: selectedConditions.contains(c.name),
                            title: Text('🩺 慢性病：${c.name}',
                                style: const TextStyle(fontSize: 17)),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selectedConditions.add(c.name);
                              } else {
                                selectedConditions.remove(c.name);
                              }
                            }),
                          )),
                      ...newMeds.map((m) => CheckboxListTile(
                            value: selectedMeds.contains(m.id),
                            title: Text('💊 用药：${m.name}',
                                style: const TextStyle(fontSize: 17)),
                            subtitle: Text(
                              [m.dosage, m.frequency]
                                  .whereType<String>()
                                  .join(' · '),
                              style: const TextStyle(fontSize: 14),
                            ),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selectedMeds.add(m.id);
                              } else {
                                selectedMeds.remove(m.id);
                              }
                            }),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('跳过', style: TextStyle(fontSize: 18)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child:
                            const Text('同步到档案', style: TextStyle(fontSize: 18)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (shouldSync != true) return;

    final updated = HealthProfile(
      id: profile.id,
      name: profile.name,
      avatarPath: profile.avatarPath,
      birthDate: profile.birthDate,
      bloodType: profile.bloodType,
      allergies: [...profile.allergies, ...selectedAllergies],
      conditions: [
        ...profile.conditions,
        ...newConditions.where((c) => selectedConditions.contains(c.name)),
      ],
      currentMedications: [
        ...profile.currentMedications,
        ...newMeds.where((m) => selectedMeds.contains(m.id)),
      ],
      implants: profile.implants,
      emergencyContacts: profile.emergencyContacts,
      createdAt: profile.createdAt,
      updatedAt: DateTime.now(),
    );

    await ref.read(profileDaoProvider).updateProfile(updated);
    ref.invalidate(currentProfileProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('✅ 已同步到「${profile.name}」的健康档案')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('拍照记录'),
        actions: [
          if (_imageFile != null)
            TextButton(
              onPressed: (_isSaving || _isOcrRunning || _isAiOcrRunning)
                  ? null
                  : _saveRecord,
              child: _isSaving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('保存', style: TextStyle(fontSize: 18)),
            ),
        ],
      ),
      body: _imageFile == null
          ? _EmptyCapture(
              onCamera: _pickFromCamera,
              onGallery: _pickFromGallery,
            )
          : _CaptureForm(
              imageFile: _imageFile!,
              isOcrRunning: _isOcrRunning,
              isAiOcrRunning: _isAiOcrRunning,
              textController: _textController,
              selectedType: _selectedType,
              eventTime: _eventTime,
              isEventTimeAutoExtracted: _isEventTimeAutoExtracted,
              onTypeChanged: (t) => setState(() => _selectedType = t),
              onPickDate: _pickEventDate,
              onAiOcr: _runAiVisionOcr,
              onRetake: _pickFromCamera,
              onPickGallery: _pickFromGallery,
            ),
    );
  }
}

class _EmptyCapture extends StatelessWidget {
  final VoidCallback onCamera;
  final VoidCallback onGallery;
  const _EmptyCapture({required this.onCamera, required this.onGallery});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.document_scanner_outlined,
              size: 80, color: Colors.grey[400]),
          const SizedBox(height: 24),
          const Text('拍照保存医院报告、处方、病历',
              style: TextStyle(fontSize: 20), textAlign: TextAlign.center),
          const SizedBox(height: 40),
          ElevatedButton.icon(
            onPressed: onCamera,
            icon: const Icon(Icons.camera_alt, size: 28),
            label: const Text('拍 照', style: TextStyle(fontSize: 22)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A7A6E),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 68),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onGallery,
            icon: const Icon(Icons.photo_library, size: 28),
            label: const Text('从相册选择', style: TextStyle(fontSize: 20)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 60),
            ),
          ),
        ],
      ),
    );
  }
}

class _CaptureForm extends StatelessWidget {
  final File imageFile;
  final bool isOcrRunning;
  final bool isAiOcrRunning;
  final TextEditingController textController;
  final RecordType selectedType;
  final DateTime eventTime;
  final bool isEventTimeAutoExtracted;
  final ValueChanged<RecordType> onTypeChanged;
  final VoidCallback onPickDate;
  final VoidCallback onAiOcr;
  final VoidCallback onRetake;
  final VoidCallback onPickGallery;

  static const _typeOptions = [
    (RecordType.report, '检查报告'),
    (RecordType.prescription, '处方'),
    (RecordType.medicalNote, '病历'),
    (RecordType.other, '其他'),
  ];

  const _CaptureForm({
    required this.imageFile,
    required this.isOcrRunning,
    required this.isAiOcrRunning,
    required this.textController,
    required this.selectedType,
    required this.eventTime,
    required this.isEventTimeAutoExtracted,
    required this.onTypeChanged,
    required this.onPickDate,
    required this.onAiOcr,
    required this.onRetake,
    required this.onPickGallery,
  });

  @override
  Widget build(BuildContext context) {
    final dateText =
        '${eventTime.year}年${eventTime.month}月${eventTime.day}日'
        '${(eventTime.hour != 0 || eventTime.minute != 0) ? ' ${eventTime.hour.toString().padLeft(2, '0')}:${eventTime.minute.toString().padLeft(2, '0')}' : ''}';

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.file(imageFile, height: 220, fit: BoxFit.cover),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onRetake,
                icon: const Icon(Icons.camera_alt),
                label: const Text('重新拍照'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onPickGallery,
                icon: const Icon(Icons.photo_library),
                label: const Text('换一张'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text('文件类型：',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: _typeOptions.map((opt) {
            final (type, label) = opt;
            return ChoiceChip(
              label: Text(label, style: const TextStyle(fontSize: 16)),
              selected: selectedType == type,
              onSelected: (_) => onTypeChanged(type),
              selectedColor: const Color(0xFF1A7A6E),
              labelStyle: TextStyle(
                color: selectedType == type ? Colors.white : null,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 20),
        const Text('报告/检查日期：',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: onPickDate,
          icon: const Icon(Icons.event, color: Color(0xFF1A7A6E)),
          label: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                dateText,
                style: const TextStyle(
                  fontSize: 18,
                  color: Colors.black87,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                isEventTimeAutoExtracted ? '已自动识别 · 点此修改' : '点击修改',
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF1A7A6E),
                ),
              ),
            ],
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 56),
            alignment: Alignment.centerLeft,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Text('识别内容：',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            if (isOcrRunning) ...[
              const SizedBox(width: 8),
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 6),
              const Text('离线识别中...',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
            ],
            const Spacer(),
            FilledButton.tonalIcon(
              onPressed: (isOcrRunning || isAiOcrRunning) ? null : onAiOcr,
              icon: isAiOcrRunning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome, size: 18),
              label: Text(isAiOcrRunning ? 'AI 识图中...' : 'AI 精准识图'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFE0F2F1),
                foregroundColor: const Color(0xFF005046),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: textController,
          maxLines: 8,
          style: const TextStyle(fontSize: 16),
          decoration: const InputDecoration(
            hintText: 'OCR识别结果将显示在这里，可手动修改或点击“AI 精准识图”',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        const Text('提示：离线识别较快但专业词可能出错；若错字较多可点“AI 精准识图”核对',
            style: TextStyle(fontSize: 14, color: Colors.grey)),
      ],
    );
  }
}
