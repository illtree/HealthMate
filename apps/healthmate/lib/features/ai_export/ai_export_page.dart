import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/database/providers.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/health_profile.dart';
import '../../core/models/health_record.dart';
import '../../core/services/ai_export_formatter.dart';
import '../../core/services/ai_vision_service.dart';
import '../../core/services/external_share_service.dart';
import '../../core/services/medical_text_extractor.dart';
import '../../core/services/privacy_scrubber.dart';
import '../../shared/widgets/profile_switcher_button.dart';
import '../timeline/record_detail_page.dart';

enum _AiRangePreset { days90, year1, all, custom }

enum _ConsultPreset { trends, meds, followUp, custom }

enum _ExternalShareMode { imageAndText, imageOnly, textOnly }

class AiExportPage extends ConsumerStatefulWidget {
  const AiExportPage({super.key});

  @override
  ConsumerState<AiExportPage> createState() => _AiExportPageState();
}

class _AiExportPageState extends ConsumerState<AiExportPage> {
  _AiRangePreset _rangePreset = _AiRangePreset.days90;
  DateTime? _customStart;
  DateTime? _customEnd;
  bool _showContextPreview = false;

  // 综合问诊场景与外发核实选项
  _ConsultPreset _consultPreset = _ConsultPreset.trends;
  final _customQuestionController = TextEditingController();
  bool _attachPhotosForExternal = false;

  // 内置 AI 对话状态
  final _chatController = TextEditingController();
  final _chatScrollController = ScrollController();
  final List<AiChatTurn> _chatHistory = [];
  final List<_ChatPhotoAttachment> _pendingAttachments = [];
  bool _isSendingChat = false;
  bool _isImportingReply = false;
  List<String> _lastSharedPhotoPaths = const [];
  List<String> _lastSharedPendingRecordIds = const [];

  @override
  void dispose() {
    _customQuestionController.dispose();
    _chatController.dispose();
    _chatScrollController.dispose();
    super.dispose();
  }

  RecordRangeRequest _buildRangeRequest(String profileId) {
    switch (_rangePreset) {
      case _AiRangePreset.days90:
        return (
          profileId: profileId,
          days: 90,
          customStartIso: null,
          customEndIso: null,
        );
      case _AiRangePreset.year1:
        return (
          profileId: profileId,
          days: 365,
          customStartIso: null,
          customEndIso: null,
        );
      case _AiRangePreset.all:
        return (
          profileId: profileId,
          days: 0,
          customStartIso: null,
          customEndIso: null,
        );
      case _AiRangePreset.custom:
        return (
          profileId: profileId,
          days: 0,
          customStartIso: _customStart?.toIso8601String(),
          customEndIso: _customEnd?.toIso8601String(),
        );
    }
  }

  String _rangeLabel(AppStrings s) {
    switch (_rangePreset) {
      case _AiRangePreset.days90:
        return s.last90Days;
      case _AiRangePreset.year1:
        return s.last1Year;
      case _AiRangePreset.all:
        return s.allRecords;
      case _AiRangePreset.custom:
        if (_customStart != null && _customEnd != null) {
          return '${_customStart!.month}/${_customStart!.day}-${_customEnd!.month}/${_customEnd!.day}';
        }
        return s.customDateRange;
    }
  }

  Future<void> _selectRangePreset(_AiRangePreset preset) async {
    if (preset == _AiRangePreset.custom) {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1990),
        lastDate: DateTime(now.year, now.month, now.day),
        initialDateRange: _customStart != null && _customEnd != null
            ? DateTimeRange(start: _customStart!, end: _customEnd!)
            : DateTimeRange(
                start: now.subtract(const Duration(days: 90)),
                end: now,
              ),
      );
      if (picked == null || !mounted) return;
      setState(() {
        _rangePreset = _AiRangePreset.custom;
        _customStart = picked.start;
        _customEnd = picked.end;
      });
      return;
    }
    setState(() => _rangePreset = preset);
  }

  String _buildContext(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AppStrings s,
  ) {
    return AiExportFormatter.buildFullPrompt(
      profile: profile,
      records: records,
      gender: gender,
      isEnglish: s.isEnglish,
    );
  }

  Future<void> _pickChatAttachments() async {
    final picker = ImagePicker();
    final xFiles = await picker.pickMultiImage();
    if (xFiles.isEmpty || !mounted) return;
    final added = <_ChatPhotoAttachment>[];
    for (final xfile in xFiles) {
      final bytes = await PrivacyScrubber.resizePhotoForAiIsolate(xfile.path);
      if (bytes != null) {
        added.add(_ChatPhotoAttachment(path: xfile.path, jpegBytes: bytes));
      }
    }
    if (added.isNotEmpty && mounted) {
      setState(() => _pendingAttachments.addAll(added));
    }
  }

  Future<void> _sendChatMessage(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AiConfig config,
    AppStrings s,
  ) async {
    final userMsg = _chatController.text.trim();
    if ((userMsg.isEmpty && _pendingAttachments.isEmpty) || _isSendingChat) {
      return;
    }
    final question = userMsg.isNotEmpty
        ? userMsg
        : (s.isEnglish
            ? 'Please explain these attached medical photos.'
            : '请结合我的档案解释这些附带的检查照片。');

    final attachments = _pendingAttachments
        .map((e) => e.jpegBytes)
        .toList(growable: false);
    final historyCopy = List<AiChatTurn>.from(_chatHistory);

    setState(() {
      _chatHistory.add(AiChatTurn(isUser: true, text: question));
      _chatController.clear();
      _pendingAttachments.clear();
      _isSendingChat = true;
    });
    _scrollChatToBottom();

    try {
      final contextPrompt = _buildContext(profile, records, gender, s);
      final reply = await AiVisionService().chatWithContext(
        config: config,
        contextPrompt: contextPrompt,
        history: historyCopy,
        userMessage: question,
        attachedPhotos: attachments,
        isEnglish: s.isEnglish,
      );
      if (!mounted) return;
      setState(() {
        _chatHistory.add(AiChatTurn(isUser: false, text: reply));
      });
      _scrollChatToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.aiErrorPrefix}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingChat = false);
    }
  }

  void _scrollChatToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _saveAiReplyToTimeline(String replyText, AppStrings s) async {
    if (replyText.trim().isEmpty) return;
    final profileId = await ensureActiveProfileId(context, ref);
    if (profileId == null || !mounted) return;

    await ref.read(recordDaoProvider).insert(
          HealthRecord.create(
            profileId: profileId,
            source: RecordSource.aiResponse,
            type: RecordType.aiReply,
            content: replyText.trim(),
          ),
        );
    await ref.read(timelineProvider.notifier).refresh();
    invalidateRecordQueries(ref);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(s.savedToTimeline),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }
  }

  String _presetChipLabel(_ConsultPreset preset, AppStrings s) {
    switch (preset) {
      case _ConsultPreset.trends:
        return s.isEnglish ? 'Abnormal Trends' : '异常指标串讲';
      case _ConsultPreset.meds:
        return s.isEnglish ? 'Med Safety' : '用药安全排查';
      case _ConsultPreset.followUp:
        return s.isEnglish ? 'Doctor Questions' : '复诊提问清单';
      case _ConsultPreset.custom:
        return s.isEnglish ? 'Custom' : '自定义问题';
    }
  }

  String _presetQuestionPrompt(_ConsultPreset preset, AppStrings s) {
    switch (preset) {
      case _ConsultPreset.trends:
        return s.isEnglish
            ? 'Please review the anonymized health summary and records above, explain abnormal indicators and trends over time, and highlight what needs close attention.'
            : '请结合以上已脱敏个人健康摘要与记录，帮我梳理近期异常指标的变化趋势，并通俗解释需要重点注意的地方。';
      case _ConsultPreset.meds:
        return s.isEnglish
            ? 'Based on my allergies, chronic conditions, and recent records above, please check whether my current medications have any duplications, interactions, or precautions.'
            : '请结合我的过敏史、慢性病与近期病历，帮我排查当前用药之间是否存在重复、冲突或服药注意事项。';
      case _ConsultPreset.followUp:
        return s.isEnglish
            ? 'I am preparing for a follow-up visit. Based on the anonymized summary above, please list 3-5 concise questions I should ask my doctor.'
            : '我准备近期去医院复诊，请结合以上脱敏病历帮我列出 3-5 个最关键、方便当面直接问医生的问题清单。';
      case _ConsultPreset.custom:
        final typed = _customQuestionController.text.trim();
        if (typed.isNotEmpty) return typed;
        return s.isEnglish
            ? 'Please review the anonymized summary above and give plain-language health insights and next steps.'
            : '请结合以上已脱敏个人健康摘要与记录，帮我通俗分析目前健康状况与就诊注意事项。';
    }
  }

  Future<void> _copyAndShareToExternalAi(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AppStrings s, {
    String? builtInReply,
    String? relatedUserQuestion,
    bool forceIncludePhotos = false,
  }) async {
    final prompt = _buildContext(profile, records, gender, s);
    final String question;
    if (builtInReply != null && builtInReply.trim().isNotEmpty) {
      final qLine = (relatedUserQuestion != null &&
              relatedUserQuestion.trim().isNotEmpty)
          ? (s.isEnglish
              ? 'Question: ${relatedUserQuestion.trim()}\n'
              : '提问：${relatedUserQuestion.trim()}\n')
          : '';
      question = s.isEnglish
          ? '\n\n=== Cross-Check Request ===\n$qLine'
              'Another AI answered:\n${builtInReply.trim()}\n\n'
              'Please independently verify this answer against the anonymized records above, point out anything missing or risky, and explain clearly.'
          : '\n\n=== 交叉核实请求 ===\n$qLine'
              '另一个 AI 的初步分析如下：\n${builtInReply.trim()}\n\n'
              '请对照以上已脱敏健康记录帮我独立核实：这个判断是否严谨？有没有遗漏、过度解读或需要补充提醒的注意事项？';
    } else {
      final draftChat = _chatController.text.trim();
      final selectedAsk = draftChat.isNotEmpty
          ? draftChat
          : _presetQuestionPrompt(_consultPreset, s);
      question = '\n\n$selectedAsk';
    }

    final fullText = '$prompt$question';
    await Clipboard.setData(ClipboardData(text: fullText));

    final photos = (forceIncludePhotos || _attachPhotosForExternal)
        ? AiExportFormatter.collectExistingPhotoPaths(records, maxCount: 9)
        : const <String>[];

    if (!mounted) return;
    if (photos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isEnglish
                ? 'Anonymized summary & question copied. Opening share sheet...'
                : '脱敏摘要与问题已复制，如外部客户端未自动带入文字可直接粘贴',
          ),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }

    await ExternalShareService.shareFiles(
      filePaths: photos,
      text: fullText,
      chooserTitle: builtInReply != null
          ? (s.isEnglish ? 'Verify with Other AI' : '发给其他 AI 提问')
          : (s.isEnglish ? 'Share to External AI' : '发给其他 AI 提问'),
    );
  }

  Future<void> _showExternalAiShareSheet(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AppStrings s,
  ) async {
    final timelineItems =
        ref.read(timelineProvider).valueOrNull ?? const <HealthRecord>[];
    final pendingRecords =
        timelineItems.where((r) => r.isPendingAi).toList(growable: false);

    // 收集候选照片：当前输入框附件 > 待AI整理记录照片 > 区间内现有记录照片
    final candidateOrder = <String>[];
    final seenPaths = <String>{};
    final pathToPendingId = <String, String>{};
    final pickedExtraPaths = <String>[];

    void addCandidate(String path, {String? pendingRecordId}) {
      if (path.trim().isEmpty || !File(path).existsSync()) return;
      if (seenPaths.add(path)) {
        candidateOrder.add(path);
      }
      if (pendingRecordId != null) {
        pathToPendingId[path] = pendingRecordId;
      }
    }

    for (final att in _pendingAttachments) {
      addCandidate(att.path);
    }
    for (final pr in pendingRecords) {
      for (final p in pr.photoPaths) {
        addCandidate(p, pendingRecordId: pr.id);
      }
    }
    for (final p in AiExportFormatter.collectExistingPhotoPaths(
      records,
      maxCount: 24,
    )) {
      addCandidate(p);
    }

    final selectedPaths = <String>{
      for (final att in _pendingAttachments)
        if (File(att.path).existsSync()) att.path,
      for (final pr in pendingRecords)
        for (final p in pr.photoPaths)
          if (File(p).existsSync()) p,
    };
    if (selectedPaths.length > 9) {
      final kept = selectedPaths.take(9).toSet();
      selectedPaths
        ..clear()
        ..addAll(kept);
    }

    var mode = candidateOrder.isNotEmpty
        ? _ExternalShareMode.imageAndText
        : _ExternalShareMode.textOnly;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final includePhotos = mode != _ExternalShareMode.textOnly;
            final canSend = mode != _ExternalShareMode.imageOnly ||
                selectedPaths.isNotEmpty;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  4,
                  16,
                  16 + MediaQuery.viewInsetsOf(ctx).bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.isEnglish ? 'Ask Other AI' : '发给其他 AI 提问',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<_ExternalShareMode>(
                      segments: [
                        ButtonSegment(
                          value: _ExternalShareMode.imageAndText,
                          icon: const Icon(Icons.perm_media_outlined, size: 16),
                          label: Text(
                            s.isEnglish ? 'Img+Text' : '图片+文字',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        ButtonSegment(
                          value: _ExternalShareMode.imageOnly,
                          icon: const Icon(Icons.image_outlined, size: 16),
                          label: Text(
                            s.isEnglish ? 'Image' : '仅图片',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        ButtonSegment(
                          value: _ExternalShareMode.textOnly,
                          icon: const Icon(Icons.text_fields, size: 16),
                          label: Text(
                            s.isEnglish ? 'Text' : '仅文字',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (sel) {
                        setSheetState(() => mode = sel.first);
                      },
                    ),
                    if (includePhotos) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.isEnglish
                                  ? 'Select photos (${selectedPaths.length}/9)'
                                  : '选择要发送的图片（已选 ${selectedPaths.length}/9）',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              final picker = ImagePicker();
                              final picked = await picker.pickMultiImage(
                                imageQuality: 92,
                              );
                              if (picked.isEmpty) return;
                              setSheetState(() {
                                for (final x in picked) {
                                  if (seenPaths.add(x.path)) {
                                    candidateOrder.insert(0, x.path);
                                    pickedExtraPaths.add(x.path);
                                  }
                                  if (selectedPaths.length < 9) {
                                    selectedPaths.add(x.path);
                                  }
                                }
                              });
                            },
                            icon: const Icon(Icons.add_photo_alternate_outlined,
                                size: 16),
                            label: Text(
                              s.isEnglish ? 'Pick New' : '选新图',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      if (candidateOrder.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            s.isEnglish
                                ? 'No report photos yet. Tap "Pick New" above or switch to Text only.'
                                : '暂无可选图片，可点击右上角“选新图”或切换为“仅文字”。',
                            style: TextStyle(
                              fontSize: 13,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        SizedBox(
                          height: 96,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: candidateOrder.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: 8),
                            itemBuilder: (_, idx) {
                              final path = candidateOrder[idx];
                              final isSelected = selectedPaths.contains(path);
                              final isPending =
                                  pathToPendingId.containsKey(path);
                              return GestureDetector(
                                onTap: () {
                                  setSheetState(() {
                                    if (isSelected) {
                                      selectedPaths.remove(path);
                                    } else if (selectedPaths.length < 9) {
                                      selectedPaths.add(path);
                                    }
                                  });
                                },
                                child: Stack(
                                  children: [
                                    Container(
                                      width: 84,
                                      height: 96,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: isSelected
                                              ? const Color(0xFF1A7A6E)
                                              : colorScheme.outlineVariant,
                                          width: isSelected ? 2.5 : 1,
                                        ),
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.file(
                                          File(path),
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: Container(
                                        width: 20,
                                        height: 20,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isSelected
                                              ? const Color(0xFF1A7A6E)
                                              : Colors.black45,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: isSelected
                                            ? const Icon(
                                                Icons.check,
                                                size: 13,
                                                color: Colors.white,
                                              )
                                            : null,
                                      ),
                                    ),
                                    if (isPending)
                                      Positioned(
                                        left: 4,
                                        bottom: 4,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.amber.shade700,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            s.isEnglish ? 'New' : '待整理',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: canSend ? () => Navigator.pop(ctx, true) : null,
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: Text(
                        s.isEnglish ? 'Send to Other AI' : '立即发送给其他 AI',
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final finalPhotos = mode == _ExternalShareMode.textOnly
        ? const <String>[]
        : candidateOrder
            .where((p) => selectedPaths.contains(p))
            .toList(growable: false);

    _lastSharedPhotoPaths = finalPhotos;
    _lastSharedPendingRecordIds = finalPhotos
        .map((p) => pathToPendingId[p])
        .whereType<String>()
        .toSet()
        .toList(growable: false);

    String? fullText;
    if (mode != _ExternalShareMode.imageOnly) {
      final prompt = _buildContext(profile, records, gender, s);
      final draftChat = _chatController.text.trim();
      final selectedAsk = draftChat.isNotEmpty
          ? draftChat
          : _presetQuestionPrompt(_consultPreset, s);
      fullText = '$prompt\n\n$selectedAsk';
      await Clipboard.setData(ClipboardData(text: fullText));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.isEnglish
                ? 'Anonymized summary & question copied. Opening share sheet...'
                : '脱敏摘要与问题已复制，如外部客户端未自动带入文字可直接粘贴',
          ),
          backgroundColor: const Color(0xFF1A7A6E),
        ),
      );
    }

    await ExternalShareService.shareFiles(
      filePaths: finalPhotos,
      text: fullText,
      chooserTitle: s.isEnglish ? 'Ask Other AI' : '发给其他 AI 提问',
    );
  }

  Future<void> _pasteAndImportExternalReply(AppStrings s) async {
    if (_isImportingReply) return;
    _isImportingReply = true;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(s.clipboardEmptyHint)),
          );
        }
        return;
      }

      final profileId = await ensureActiveProfileId(context, ref);
      if (profileId == null || !mounted) return;
      final profile = ref.read(currentProfileProvider).valueOrNull ??
          await ref.read(profileDaoProvider).getProfileById(profileId);

      final parsed = AiExportFormatter.parseExternalAiResponse(text);
      final dao = ref.read(recordDaoProvider);
      final existingRecords = await dao.exportAll(profileId);
      ref.read(lastImportedClipboardProvider.notifier).state = text;

      var importedCount = 0;
      var fusedCount = 0;

      // 优先准备可融合的“待 AI 整理”记录（优先匹配刚发送给外部 AI 的照片所在记录）
      final pendingCandidates = <HealthRecord>[];
      final seenPendingIds = <String>{};
      for (final id in _lastSharedPendingRecordIds) {
        for (final rec in existingRecords) {
          if (rec.id == id && rec.isPendingAi && seenPendingIds.add(rec.id)) {
            pendingCandidates.add(rec);
          }
        }
      }
      if (_lastSharedPhotoPaths.isNotEmpty) {
        final sharedSet = _lastSharedPhotoPaths.toSet();
        for (final rec in existingRecords) {
          if (rec.isPendingAi &&
              seenPendingIds.add(rec.id) &&
              rec.photoPaths.any(sharedSet.contains)) {
            pendingCandidates.add(rec);
          }
        }
      }
      for (final rec in existingRecords) {
        if (rec.isPendingAi && seenPendingIds.add(rec.id)) {
          pendingCandidates.add(rec);
        }
      }
      final consumedPendingIds = <String>{};

      for (final block in parsed.reports) {
        final scrubbed = PrivacyScrubber.stripIrrelevantReportFields(
          block.correctedContent,
          patientName: profile?.name,
        );
        final finalContent =
            scrubbed.isEmpty ? block.correctedContent : scrubbed;
        final targetDate = block.parsedDate ?? DateTime.now();
        final normContent = AiExportFormatter.normalizeForDedup(finalContent);

        // 查找可融合的待整理照片记录
        HealthRecord? pendingTarget;
        for (final cand in pendingCandidates) {
          if (consumedPendingIds.contains(cand.id)) continue;
          final sameDay = cand.eventTime.year == targetDate.year &&
              cand.eventTime.month == targetDate.month &&
              cand.eventTime.day == targetDate.day;
          if (sameDay ||
              _lastSharedPendingRecordIds.contains(cand.id) ||
              parsed.reports.length == 1) {
            pendingTarget = cand;
            break;
          }
        }

        if (pendingTarget != null) {
          consumedPendingIds.add(pendingTarget.id);
          final updatedStructured =
              Map<String, dynamic>.from(pendingTarget.structured);
          updatedStructured[HealthRecord.kStructuredPendingAiKey] = false;
          if (block.title.trim().isNotEmpty) {
            updatedStructured[HealthRecord.kStructuredCustomTitleKey] =
                block.title.trim();
          }
          final updated = pendingTarget.copyWith(
            content: finalContent,
            eventTime: block.parsedDate ?? pendingTarget.eventTime,
            type: block.type ??
                MedicalTextExtractor.inferRecordType(block.correctedContent),
            structured: updatedStructured,
          );
          await dao.update(updated);
          final idx =
              existingRecords.indexWhere((e) => e.id == pendingTarget!.id);
          if (idx >= 0) existingRecords[idx] = updated;
          fusedCount++;
          continue;
        }

        final isDup = existingRecords.any((e) =>
            !e.isPendingAi &&
            e.eventTime.year == targetDate.year &&
            e.eventTime.month == targetDate.month &&
            e.eventTime.day == targetDate.day &&
            AiExportFormatter.normalizeForDedup(e.content) == normContent);
        if (isDup) continue;

        final unlinkedPhotos = (parsed.reports.length == 1 &&
                _lastSharedPhotoPaths.isNotEmpty)
            ? _lastSharedPhotoPaths
                .where((p) =>
                    File(p).existsSync() &&
                    !existingRecords.any((e) => e.photoPaths.contains(p)))
                .toList(growable: false)
            : const <String>[];

        final rec = HealthRecord.create(
          profileId: profileId,
          source: RecordSource.text,
          type: block.type ??
              MedicalTextExtractor.inferRecordType(block.correctedContent),
          content: finalContent,
          eventTime: targetDate,
          rawFilePath: unlinkedPhotos.isNotEmpty ? unlinkedPhotos.first : null,
          structured: {
            if (block.title.trim().isNotEmpty)
              HealthRecord.kStructuredCustomTitleKey: block.title.trim(),
            if (unlinkedPhotos.isNotEmpty)
              HealthRecord.kStructuredPhotoPathsKey: unlinkedPhotos,
          },
        );
        await dao.insert(rec);
        existingRecords.add(rec);
        importedCount++;
      }

      if (parsed.hasAdvice || !parsed.hasReports) {
        final adviceBody =
            parsed.hasAdvice ? parsed.remainingAdvice : text;
        final normAdvice = AiExportFormatter.normalizeForDedup(adviceBody);
        final adviceDup = existingRecords.any((e) =>
            e.type == RecordType.aiReply &&
            AiExportFormatter.normalizeForDedup(e.content) == normAdvice);
        if (!adviceDup && normAdvice.isNotEmpty) {
          final adviceRec = HealthRecord.create(
            profileId: profileId,
            source: RecordSource.aiResponse,
            type: RecordType.aiReply,
            content: adviceBody,
          );
          await dao.insert(adviceRec);
          importedCount++;
        }
      }

      await ref.read(timelineProvider.notifier).refresh();
      invalidateRecordQueries(ref);

      final mergedSuggestions = AiExportFormatter.mergeProfileSuggestions(
        fromAi: parsed.profileSuggestions,
        parsedReports: parsed.reports,
      );

      if (mounted) {
        final String statusMsg;
        if (fusedCount > 0 && importedCount > 0) {
          statusMsg = s.isEnglish
              ? 'Merged $fusedCount pending record(s) and added $importedCount new.'
              : '已融合更新 $fusedCount 条待整理记录，并新增 $importedCount 条记录';
        } else if (fusedCount > 0) {
          statusMsg = s.isEnglish
              ? 'Merged into $fusedCount existing photo record(s).'
              : '已将识别结果融合更新到 $fusedCount 条待整理记录';
        } else if (importedCount == 0) {
          statusMsg = s.isEnglish
              ? 'Already imported earlier (skipped duplicates)'
              : '该内容已导入过，未重复添加';
        } else {
          statusMsg = s.savedToTimeline;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(statusMsg),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
        if (mergedSuggestions.isNotEmpty && profile != null) {
          await _promptApplySuggestions(profile, mergedSuggestions, s);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.importFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      _isImportingReply = false;
    }
  }

  Future<void> _promptApplySuggestions(
    HealthProfile profile,
    AiProfileSuggestions suggestions,
    AppStrings s,
  ) async {
    final newAllergies = suggestions.allergies
        .where((a) => !profile.allergies
            .any((e) => e.trim().toLowerCase() == a.trim().toLowerCase()))
        .toList();
    final newConditions = suggestions.conditions
        .where((c) => !profile.conditions
            .any((e) => e.name.trim().toLowerCase() == c.trim().toLowerCase()))
        .toList();
    final newMeds = suggestions.medications
        .map(MedicalTextExtractor.normalizeMedicationName)
        .where((m) => m.isNotEmpty)
        .where((m) => !profile.currentMedications
            .any((e) => MedicalTextExtractor.isSameMedicationName(e.name, m)))
        .toList();

    if (newAllergies.isEmpty && newConditions.isEmpty && newMeds.isEmpty) {
      return;
    }

    final selAllergies = Set<String>.from(newAllergies);
    final selConditions = Set<String>.from(newConditions);
    final selMeds = Set<String>.from(newMeds);

    final ok = await showModalBottomSheet<bool>(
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
                  s.isEnglish
                      ? 'Sync to "${profile.name}" Profile?'
                      : '发现可加入「${profile.name}」档案的信息',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ...newAllergies.map((a) => CheckboxListTile(
                            value: selAllergies.contains(a),
                            title: Text('⚠️ ${s.allergies}: $a'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selAllergies.add(a);
                              } else {
                                selAllergies.remove(a);
                              }
                            }),
                          )),
                      ...newConditions.map((c) => CheckboxListTile(
                            value: selConditions.contains(c),
                            title: Text('🩺 ${s.conditions}: $c'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selConditions.add(c);
                              } else {
                                selConditions.remove(c);
                              }
                            }),
                          )),
                      ...newMeds.map((m) => CheckboxListTile(
                            value: selMeds.contains(m),
                            title: Text('💊 ${s.medications}: $m'),
                            onChanged: (v) => setSheetState(() {
                              if (v == true) {
                                selMeds.add(m);
                              } else {
                                selMeds.remove(m);
                              }
                            }),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: Text(s.skip),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text(s.applyNow),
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

    if (ok != true) return;
    if (selAllergies.isEmpty && selConditions.isEmpty && selMeds.isEmpty) {
      return;
    }

    try {
      final dao = ref.read(profileDaoProvider);
      final latest = await dao.getProfileById(profile.id) ?? profile;
      final mergedAllergies = [...latest.allergies];
      for (final a in selAllergies) {
        if (!mergedAllergies
            .any((e) => e.trim().toLowerCase() == a.trim().toLowerCase())) {
          mergedAllergies.add(a);
        }
      }
      final mergedConditions = [...latest.conditions];
      for (final c in selConditions) {
        if (!mergedConditions
            .any((e) => e.name.trim().toLowerCase() == c.trim().toLowerCase())) {
          mergedConditions.add(ChronicCondition(name: c));
        }
      }
      final mergedMeds = List<Medication>.from(
        MedicalTextExtractor.deduplicateMedications(latest.currentMedications),
      );
      for (final m in selMeds) {
        final clean = MedicalTextExtractor.normalizeMedicationName(m);
        if (clean.isEmpty) continue;
        if (!mergedMeds.any(
            (e) => MedicalTextExtractor.isSameMedicationName(e.name, clean))) {
          mergedMeds.add(Medication.create(name: clean));
        }
      }

      final updated = HealthProfile(
        id: latest.id,
        name: latest.name,
        avatarPath: latest.avatarPath,
        birthDate: latest.birthDate,
        bloodType: latest.bloodType,
        allergies: mergedAllergies,
        conditions: mergedConditions,
        currentMedications: mergedMeds,
        implants: latest.implants,
        emergencyContacts: latest.emergencyContacts,
        createdAt: latest.createdAt,
        updatedAt: DateTime.now(),
      );
      await dao.updateProfile(updated);
      invalidateProfileQueries(ref);
      final addedCount =
          selAllergies.length + selConditions.length + selMeds.length;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(s.isEnglish
                ? 'Synced $addedCount item(s) to "${latest.name}"'
                : '已同步 $addedCount 项到「${latest.name}」档案'),
            backgroundColor: const Color(0xFF1A7A6E),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${s.saveFailed}: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final aiConfig = ref.watch(aiConfigProvider);
    final profileAsync = ref.watch(currentProfileProvider);
    final gender = ref.watch(currentProfileGenderProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Text(s.aiTab),
        actions: const [ProfileSwitcherButton()],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('${s.loadFailed}: $e')),
        data: (profile) {
          if (profile == null) {
            return Center(
              child: Text(s.isEnglish ? 'No active profile' : '请先建立健康档案'),
            );
          }

          final recordsAsync =
              ref.watch(recordsInRangeProvider(_buildRangeRequest(profile.id)));
          final records = recordsAsync.valueOrNull ?? const <HealthRecord>[];

          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _buildAskAiTab(profile, records, gender, aiConfig, s),
          );
        },
      ),
    );
  }

  Widget _buildAskAiTab(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AiConfig aiConfig,
    AppStrings s,
  ) {
    final contextText = _buildContext(profile, records, gender, s);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (var idx = 0;
                      idx < _AiRangePreset.values.length;
                      idx++) ...[
                    if (idx > 0) const SizedBox(width: 6),
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final p = _AiRangePreset.values[idx];
                          final selected = _rangePreset == p;
                          final label = switch (p) {
                            _AiRangePreset.days90 => s.last90Days,
                            _AiRangePreset.year1 => s.last1Year,
                            _AiRangePreset.all => s.allRecords,
                            _AiRangePreset.custom => p == _rangePreset
                                ? _rangeLabel(s)
                                : s.customDateRange,
                          };
                          return Material(
                            color: selected
                                ? const Color(0xFF1A7A6E)
                                : const Color(0xFFF3F8F7),
                            borderRadius: BorderRadius.circular(10),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => _selectRangePreset(p),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: selected
                                        ? const Color(0xFF1A7A6E)
                                        : Colors.grey.shade300,
                                  ),
                                ),
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        color: selected
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
              Row(
                children: [
                  Text(
                    s.isEnglish
                        ? '${records.length} scrubbed record(s) ready'
                        : '已脱敏装载 ${records.length} 条记录',
                    style: const TextStyle(fontSize: 13, color: Colors.grey),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () =>
                        setState(() => _showContextPreview = !_showContextPreview),
                    child: Text(
                      _showContextPreview ? s.hidePreview : s.showPreview,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
              if (_showContextPreview)
                Container(
                  constraints: const BoxConstraints(maxHeight: 150),
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      contextText,
                      style: const TextStyle(fontSize: 12, height: 1.4),
                    ),
                  ),
                ),
              if (aiConfig.isConfigured)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _showExternalAiShareSheet(
                            profile,
                            records,
                            gender,
                            s,
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(Icons.ios_share, size: 15),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              s.isEnglish ? 'Ask Other AI' : '发给其他 AI 提问',
                              maxLines: 1,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _pasteAndImportExternalReply(s),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(Icons.content_paste_go, size: 15),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              s.isEnglish ? 'Import Reply' : '导入他处回复',
                              maxLines: 1,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: aiConfig.isConfigured
              ? _buildInAppChat(profile, records, gender, aiConfig, s)
              : _buildExternalAiPanel(profile, records, gender, s),
        ),
      ],
    );
  }

  Widget _buildInAppChat(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AiConfig aiConfig,
    AppStrings s,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = colorScheme.brightness == Brightness.dark;
    final quickPresets = [
      _ConsultPreset.trends,
      _ConsultPreset.meds,
      _ConsultPreset.followUp,
    ];

    return Column(
      children: [
        Expanded(
          child: _chatHistory.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          s.isEnglish
                              ? 'Ask questions directly with your anonymized profile & selected records attached, or tap a topic below:'
                              : '已自动装载脱敏档案与所选区间病历，可直接提问或点击下方常用问诊场景：',
                          textAlign: TextAlign.center,
                          style:
                              const TextStyle(fontSize: 14, color: Colors.grey),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: quickPresets
                              .map(
                                (p) => ActionChip(
                                  avatar: const Icon(
                                    Icons.auto_awesome,
                                    size: 16,
                                    color: Color(0xFF1A7A6E),
                                  ),
                                  label: Text(_presetChipLabel(p, s)),
                                  onPressed: _isSendingChat
                                      ? null
                                      : () {
                                          _chatController.text =
                                              _presetQuestionPrompt(p, s);
                                          _sendChatMessage(
                                            profile,
                                            records,
                                            gender,
                                            aiConfig,
                                            s,
                                          );
                                        },
                                ),
                              )
                              .toList(growable: false),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _chatScrollController,
                  padding: const EdgeInsets.all(16),
                  itemCount: _chatHistory.length + (_isSendingChat ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (i == _chatHistory.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 10),
                            Text(s.aiThinking),
                          ],
                        ),
                      );
                    }
                    final turn = _chatHistory[i];
                    final prevUserQuestion =
                        (i > 0 && _chatHistory[i - 1].isUser)
                            ? _chatHistory[i - 1].text
                            : null;
                    return Align(
                      alignment: turn.isUser
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        constraints: const BoxConstraints(maxWidth: 320),
                        decoration: BoxDecoration(
                          color: turn.isUser
                              ? const Color(0xFF1A7A6E)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              turn.text,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.5,
                                color: turn.isUser
                                    ? Colors.white
                                    : Colors.black87,
                              ),
                            ),
                            if (!turn.isUser) ...[
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 4,
                                children: [
                                  TextButton.icon(
                                    onPressed: () =>
                                        _saveAiReplyToTimeline(turn.text, s),
                                    icon: const Icon(Icons.bookmark_add_outlined,
                                        size: 16),
                                    label: Text(s.saveReplyToTimeline,
                                        style: const TextStyle(fontSize: 12)),
                                  ),
                                  TextButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                          ClipboardData(text: turn.text));
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(content: Text(s.copiedText)),
                                        );
                                      }
                                    },
                                    icon: const Icon(Icons.copy, size: 15),
                                    label: Text(s.copy,
                                        style: const TextStyle(fontSize: 12)),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _copyAndShareToExternalAi(
                                      profile,
                                      records,
                                      gender,
                                      s,
                                      builtInReply: turn.text,
                                      relatedUserQuestion: prevUserQuestion,
                                    ),
                                    icon: const Icon(Icons.ios_share, size: 15),
                                    label: Text(
                                      s.isEnglish ? 'Cross-Check' : '问其他 AI 核实',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_pendingAttachments.isNotEmpty)
          SizedBox(
            height: 64,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _pendingAttachments.length,
              itemBuilder: (_, idx) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(_pendingAttachments[idx].path),
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: -4,
                      right: -4,
                      child: GestureDetector(
                        onTap: () =>
                            setState(() => _pendingAttachments.removeAt(idx)),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          padding: const EdgeInsets.all(2),
                          child: const Icon(
                            Icons.close,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          decoration: BoxDecoration(
            color: isDark ? colorScheme.surface : Colors.white,
            border: Border(
              top: BorderSide(
                color: isDark
                    ? colorScheme.outlineVariant
                    : Colors.grey.shade200,
              ),
            ),
          ),
          child: Row(
            children: [
              IconButton(
                onPressed: _isSendingChat ? null : _pickChatAttachments,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                tooltip: s.isEnglish ? 'Attach photos' : '附带照片',
              ),
              Expanded(
                child: TextField(
                  controller: _chatController,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    hintText: s.askAiHint,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              CircleAvatar(
                backgroundColor: const Color(0xFF1A7A6E),
                child: IconButton(
                  onPressed: _isSendingChat
                      ? null
                      : () => _sendChatMessage(
                          profile, records, gender, aiConfig, s),
                  icon: const Icon(Icons.send, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildExternalAiPanel(
    HealthProfile profile,
    List<HealthRecord> records,
    String? gender,
    AppStrings s,
  ) {
    final allTimeline =
        ref.watch(timelineProvider).valueOrNull ?? const <HealthRecord>[];
    final savedAdvice = allTimeline
        .where((r) => !r.isDeleted && r.type == RecordType.aiReply)
        .take(5)
        .toList(growable: false);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          s.isEnglish ? 'Choose Question Topic' : '选择问诊目的',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: _ConsultPreset.values.map((preset) {
            final selected = _consultPreset == preset;
            return ChoiceChip(
              label: Text(_presetChipLabel(preset, s)),
              selected: selected,
              selectedColor: const Color(0xFF1A7A6E),
              labelStyle: TextStyle(
                color: selected
                    ? Colors.white
                    : Theme.of(context).colorScheme.onSurface,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
              onSelected: (_) => setState(() => _consultPreset = preset),
            );
          }).toList(growable: false),
        ),
        if (_consultPreset == _ConsultPreset.custom) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _customQuestionController,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: s.isEnglish
                  ? 'Type your symptoms or question for the AI...'
                  : '输入想问 AI 的症状、疑惑或需要重点对比的问题…',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ] else ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8F7),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _presetQuestionPrompt(_consultPreset, s),
              style: const TextStyle(
                fontSize: 13,
                color: Colors.black87,
                height: 1.4,
              ),
            ),
          ),
        ],
        CheckboxListTile(
          value: _attachPhotosForExternal,
          onChanged: (v) =>
              setState(() => _attachPhotosForExternal = v == true),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            s.isEnglish
                ? 'Also attach recent report photos (up to 9)'
                : '同时附带近期报告照片（最多 9 张，默认仅发脱敏文字）',
            style: const TextStyle(fontSize: 13, color: Colors.black87),
          ),
        ),
        const SizedBox(height: 6),
        ElevatedButton.icon(
          onPressed: () =>
              _copyAndShareToExternalAi(profile, records, gender, s),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1A7A6E),
            foregroundColor: Colors.white,
            minimumSize: const Size(double.infinity, 54),
          ),
          icon: const Icon(Icons.ios_share),
          label: Text(
            s.isEnglish ? 'Send to External AI' : '发给外部 AI 问诊',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _pasteAndImportExternalReply(s),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 50),
          ),
          icon: const Icon(Icons.content_paste_go),
          label: Text(
            s.isEnglish ? 'Import AI Reply' : '导入 AI 回复',
            style: const TextStyle(fontSize: 17),
          ),
        ),
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 14),
        Text(
          s.isEnglish ? 'Saved AI Consultations' : '最近保存的 AI 建议（可点开对比/朗读）',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        if (savedAdvice.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              s.isEnglish
                  ? 'No saved AI replies yet. After consulting an external AI, copy its reply and tap "Import AI Reply" above.'
                  : '暂无保存的 AI 建议。在豆包/千问问完后复制回复，点击上方「导入 AI 回复」即可归档到这里方便对照查看。',
              style: const TextStyle(fontSize: 13, color: Colors.grey, height: 1.5),
            ),
          )
        else
          ...savedAdvice.map((advice) {
            final t = advice.eventTime;
            final dateLabel =
                '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Colors.grey.shade200),
              ),
              child: ListTile(
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFE8F5F3),
                  child: Icon(
                    Icons.auto_awesome,
                    size: 18,
                    color: Color(0xFF1A7A6E),
                  ),
                ),
                title: Text(
                  advice.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15),
                ),
                subtitle: Text(
                  dateLabel,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RecordDetailPage(record: advice),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _ChatPhotoAttachment {
  final String path;
  final Uint8List jpegBytes;
  const _ChatPhotoAttachment({required this.path, required this.jpegBytes});
}
