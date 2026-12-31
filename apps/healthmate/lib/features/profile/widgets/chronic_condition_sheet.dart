import 'package:flutter/material.dart';
import '../../../core/models/health_profile.dart';

const _zhStatuses = <String>[
  '控制良好',
  '治疗中',
  '随访观察',
  '轻度',
  '中度',
  '重度',
  '已缓解',
  '未控制',
];

const _enStatuses = <String>[
  'Well controlled',
  'In treatment',
  'Monitoring',
  'Mild',
  'Moderate',
  'Severe',
  'Resolved',
  'Uncontrolled',
];

Future<ChronicCondition?> showChronicConditionSheet({
  required BuildContext context,
  required bool isEnglish,
  ChronicCondition? initial,
  VoidCallback? onDelete,
}) {
  return showModalBottomSheet<ChronicCondition>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (context) => _ChronicConditionSheet(
      isEnglish: isEnglish,
      initial: initial,
      onDelete: onDelete,
    ),
  );
}

class _ChronicConditionSheet extends StatefulWidget {
  final bool isEnglish;
  final ChronicCondition? initial;
  final VoidCallback? onDelete;

  const _ChronicConditionSheet({
    required this.isEnglish,
    this.initial,
    this.onDelete,
  });

  @override
  State<_ChronicConditionSheet> createState() => _ChronicConditionSheetState();
}

class _ChronicConditionSheetState extends State<_ChronicConditionSheet> {
  final _formKey = GlobalKey<FormState>();

  late bool _isEditing;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _dateCtrl;
  late final TextEditingController _statusCtrl;
  late final TextEditingController _hospitalCtrl;
  late final TextEditingController _treatmentsCtrl;
  late final TextEditingController _recommendedCtrl;
  late final TextEditingController _notesCtrl;

  String _tr(String zh, String en) => widget.isEnglish ? en : zh;

  @override
  void initState() {
    super.initState();
    final item = widget.initial;
    _isEditing = item == null;
    _nameCtrl = TextEditingController(text: item?.name ?? '');
    _dateCtrl = TextEditingController(text: item?.diagnosedYear ?? '');
    _statusCtrl = TextEditingController(text: item?.status ?? '');
    _hospitalCtrl = TextEditingController(text: item?.hospital ?? '');
    _treatmentsCtrl = TextEditingController(text: item?.treatments ?? '');
    _recommendedCtrl = TextEditingController(
      text: item?.recommendedTreatments ?? '',
    );
    _notesCtrl = TextEditingController(text: item?.notes ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dateCtrl.dispose();
    _statusCtrl.dispose();
    _hospitalCtrl.dispose();
    _treatmentsCtrl.dispose();
    _recommendedCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  String? _nullIfEmpty(TextEditingController ctrl) {
    final value = ctrl.text.trim();
    return value.isEmpty ? null : value;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final firstDate = DateTime(1900);
    final initialDate = _parseInitialDate(_dateCtrl.text, firstDate, now);
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    _dateCtrl.text =
        '${picked.year.toString().padLeft(4, '0')}-'
        '${picked.month.toString().padLeft(2, '0')}-'
        '${picked.day.toString().padLeft(2, '0')}';
  }

  DateTime _parseInitialDate(String raw, DateTime firstDate, DateTime lastDate) {
    final parts = raw.trim().split('-');
    final year = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
    if (year == null || year < firstDate.year || year > lastDate.year) {
      return lastDate;
    }
    final month = parts.length > 1 ? (int.tryParse(parts[1]) ?? 1).clamp(1, 12) : 1;
    final maxDay = DateUtils.getDaysInMonth(year, month);
    final day = parts.length > 2 ? (int.tryParse(parts[2]) ?? 1).clamp(1, maxDay) : 1;
    final candidate = DateTime(year, month, day);
    if (candidate.isBefore(firstDate)) return firstDate;
    if (candidate.isAfter(lastDate)) return lastDate;
    return candidate;
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      ChronicCondition(
        name: _nameCtrl.text.trim(),
        diagnosedYear: _nullIfEmpty(_dateCtrl),
        status: _nullIfEmpty(_statusCtrl),
        hospital: _nullIfEmpty(_hospitalCtrl),
        treatments: _nullIfEmpty(_treatmentsCtrl),
        recommendedTreatments: _nullIfEmpty(_recommendedCtrl),
        notes: _nullIfEmpty(_notesCtrl),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_tr('删除记录', 'Delete record')),
        content: Text(
          _tr(
            '确定要删除「${widget.initial?.name ?? ''}」吗？此操作无法撤销。',
            'Delete "${widget.initial?.name ?? ''}"? This action cannot be undone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_tr('取消', 'Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_tr('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    Navigator.of(context).pop();
    widget.onDelete?.call();
  }

  (Color, Color) _statusColors(String status, ColorScheme cs) {
    final s = status.trim().toLowerCase();
    if (s == '控制良好' || s == '已缓解' || s == 'well controlled' || s == 'resolved') {
      return (cs.primaryContainer, cs.onPrimaryContainer);
    }
    if (s == '未控制' || s == '重度' || s == 'uncontrolled' || s == 'severe') {
      return (cs.errorContainer, cs.onErrorContainer);
    }
    if (s == '治疗中' || s == '中度' || s == 'in treatment' || s == 'moderate') {
      return (cs.tertiaryContainer, cs.onTertiaryContainer);
    }
    return (cs.secondaryContainer, cs.onSecondaryContainer);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: _isEditing ? _buildEditView(context) : _buildDetailView(context),
    );
  }

  Widget _buildHeader(BuildContext context, {required String title, String? subtitle}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: _tr('关闭', 'Close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailView(BuildContext context) {
    final item = widget.initial!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasStatus = item.status?.trim().isNotEmpty ?? false;
    final badgeColors = hasStatus ? _statusColors(item.status!, cs) : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(
          context,
          title: item.name,
          subtitle: _tr('慢性病 / 诊断详情', 'Condition details'),
        ),
        if (hasStatus)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: badgeColors!.$1,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  item.status!.trim(),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: badgeColors.$2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Column(
                children: [
                  _DetailRow(
                    icon: Icons.event_outlined,
                    label: _tr('确诊时间', 'Diagnosed date'),
                    value: item.diagnosedYear,
                    emptyText: _tr('未填写', 'Not recorded'),
                  ),
                  _detailDivider(cs),
                  _DetailRow(
                    icon: Icons.local_hospital_outlined,
                    label: _tr('医院 / 科室', 'Hospital / department'),
                    value: item.hospital,
                    emptyText: _tr('未填写', 'Not recorded'),
                  ),
                  _detailDivider(cs),
                  _DetailRow(
                    icon: Icons.medication_outlined,
                    label: _tr('已采取的治疗手段', 'Current treatments'),
                    value: item.treatments,
                    emptyText: _tr('未填写', 'Not recorded'),
                  ),
                  _detailDivider(cs),
                  _DetailRow(
                    icon: Icons.medical_information_outlined,
                    label: _tr('建议治疗手段', 'Recommended treatments'),
                    value: item.recommendedTreatments,
                    emptyText: _tr('未填写', 'Not recorded'),
                  ),
                  _detailDivider(cs),
                  _DetailRow(
                    icon: Icons.notes_outlined,
                    label: _tr('备注 / 复查计划', 'Notes / follow-up plan'),
                    value: item.notes,
                    emptyText: _tr('未填写', 'Not recorded'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Row(
            children: [
              if (widget.onDelete != null) ...[
                OutlinedButton.icon(
                  onPressed: _confirmDelete,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.error,
                    side: BorderSide(color: cs.error.withValues(alpha: 0.6)),
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(_tr('删除', 'Delete')),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => setState(() => _isEditing = true),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(_tr('编辑', 'Edit')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _detailDivider(ColorScheme cs) =>
      Divider(height: 1, indent: 16, endIndent: 16, color: cs.outlineVariant);

  Widget _buildEditView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final isNew = widget.initial == null;
    final presets = widget.isEnglish ? _enStatuses : _zhStatuses;

    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(
            context,
            title: isNew
                ? _tr('新增慢性病 / 诊断', 'Add condition')
                : _tr('编辑慢性病 / 诊断', 'Edit condition'),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: _nameCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: _inputDecoration(
                      label: _tr('病名 / 诊断名称 *', 'Condition / diagnosis *'),
                      hint: _tr('例如：高血压、2型糖尿病', 'e.g. Hypertension, Type 2 diabetes'),
                    ),
                    validator: (value) => (value == null || value.trim().isEmpty)
                        ? _tr('请输入病名或诊断名称', 'Please enter a condition name')
                        : null,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _dateCtrl,
                    keyboardType: TextInputType.datetime,
                    textInputAction: TextInputAction.next,
                    decoration: _inputDecoration(
                      label: _tr('确诊时间', 'Diagnosed date'),
                      hint: _tr('YYYY / YYYY-MM / YYYY-MM-DD', 'YYYY / YYYY-MM / YYYY-MM-DD'),
                      suffixIcon: IconButton(
                        tooltip: _tr('选择日期', 'Pick date'),
                        icon: const Icon(Icons.calendar_today_outlined, size: 20),
                        onPressed: _pickDate,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _tr('目前状态', 'Current status'),
                    style: theme.textTheme.labelLarge?.copyWith(color: cs.onSurface),
                  ),
                  const SizedBox(height: 8),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _statusCtrl,
                    builder: (context, value, _) {
                      final current = value.text.trim();
                      return Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: presets.map((label) {
                          final selected = current == label;
                          return ChoiceChip(
                            label: Text(label),
                            selected: selected,
                            onSelected: (isSelected) {
                              _statusCtrl.text = isSelected ? label : '';
                              _statusCtrl.selection = TextSelection.collapsed(
                                offset: _statusCtrl.text.length,
                              );
                            },
                          );
                        }).toList(),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _statusCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: _inputDecoration(
                      label: _tr('自定义或补充状态', 'Custom or detailed status'),
                      hint: _tr('可选择上方标签或手动输入', 'Select a tag above or type custom status'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _hospitalCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: _inputDecoration(
                      label: _tr('医院 / 科室', 'Hospital / department'),
                      hint: _tr('确诊或随访医院、科室', 'Diagnosing or follow-up facility'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _treatmentsCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: _inputDecoration(
                      label: _tr('已采取的治疗手段', 'Current treatments'),
                      hint: _tr('用药、生活方式调整、手术等', 'Medications, lifestyle changes, procedures'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _recommendedCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: _inputDecoration(
                      label: _tr('建议治疗手段', 'Recommended treatments'),
                      hint: _tr('医生建议的后续治疗或检查方案', 'Recommended therapy or follow-up tests'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _notesCtrl,
                    minLines: 2,
                    maxLines: 4,
                    decoration: _inputDecoration(
                      label: _tr('备注 / 复查计划', 'Notes / follow-up plan'),
                      hint: _tr('复查周期、注意事项等', 'Follow-up schedule or additional notes'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Row(
              children: [
                if (!isNew && widget.onDelete != null) ...[
                  IconButton(
                    tooltip: _tr('删除', 'Delete'),
                    color: cs.error,
                    onPressed: _confirmDelete,
                    icon: const Icon(Icons.delete_outline),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      if (isNew) {
                        Navigator.of(context).pop();
                      } else {
                        setState(() => _isEditing = false);
                      }
                    },
                    child: Text(_tr('取消', 'Cancel')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _save,
                    child: Text(_tr('保存', 'Save')),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      suffixIcon: suffixIcon,
      alignLabelWithHint: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? value;
  final String emptyText;

  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.emptyText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final trimmed = value?.trim() ?? '';
    final isEmpty = trimmed.isEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: cs.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  isEmpty ? emptyText : trimmed,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: isEmpty ? cs.onSurfaceVariant : cs.onSurface,
                    fontStyle: isEmpty ? FontStyle.italic : FontStyle.normal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
