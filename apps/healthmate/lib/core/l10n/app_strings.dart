enum AppLanguage { system, zh, en }

class AppStrings {
  final bool isEnglish;

  const AppStrings({required this.isEnglish});

  String get appTitle => isEnglish ? 'HealthMate' : '健康助手';
  String get recordsTab => isEnglish ? 'Records' : '记录';
  String get profileTab => isEnglish ? 'Profile' : '档案';
  String get aiTab => 'AI';
  String get settingsTab => isEnglish ? 'Settings' : '设置';

  String get askAiTabLabel => 'AI';
  String get shareTabLabel => isEnglish ? 'Share' : '分享';
  String get emergencyCard => isEnglish ? 'Emergency Card' : '紧急医疗卡';
  String get medReminders => isEnglish ? 'Med Reminders' : '用药提醒';
  String get shareArchive =>
      isEnglish ? 'Share / Import Archive' : '分享 / 导入档案';

  String get confirm => isEnglish ? 'OK' : '确定';
  String get cancel => isEnglish ? 'Cancel' : '取消';
  String get save => isEnglish ? 'Save' : '保存';
  String get saved => isEnglish ? 'Saved' : '已保存';
  String get saveFailed => isEnglish ? 'Save failed' : '保存失败';
  String get shareFailed => isEnglish ? 'Share failed' : '分享失败';
  String get importFailed => isEnglish ? 'Import failed' : '导入失败';
  String get loadFailed => isEnglish ? 'Load failed' : '加载失败';
  String get retry => isEnglish ? 'Retry' : '重试';
  String get skip => isEnglish ? 'Skip' : '跳过';
  String get delete => isEnglish ? 'Delete' : '删除';
  String get edit => isEnglish ? 'Edit' : '编辑';
  String get copy => isEnglish ? 'Copy' : '复制';
  String get copiedText => isEnglish ? 'Copied' : '已复制';
  String get confirmDelete => isEnglish ? 'Delete' : '确认删除';
  String get applyNow => isEnglish ? 'Apply' : '确认导入';

  String get customDateRange => isEnglish ? 'Custom' : '自定义';
  String get allTime => isEnglish ? 'All' : '全部';
  String get allRecords => isEnglish ? 'All' : '全部';
  String get last90Days => isEnglish ? '3M' : '3个月';
  String get last1Year => isEnglish ? '1Y' : '1年';
  String get customRange => isEnglish ? 'Custom' : '自定义';

  String get searchHint =>
      isEnglish ? 'Search diagnosis, meds, date...' : '搜报告名称、药名、诊断或日期';
  String get resetFilters => isEnglish ? 'All' : '查看全部';
  String get noMatchTitle =>
      isEnglish ? 'No matching records' : '未找到匹配的记录';
  String get noMatchHint =>
      isEnglish ? 'Try another keyword or date range' : '换个关键词或时间范围试试';
  String get noRecordsTitle => isEnglish ? 'No records yet' : '暂无健康记录';
  String get noRecordsHint => isEnglish
      ? 'Tap the camera button below to capture and organize reports'
      : '点击下方 📷 拍照，AI 会自动为您分类和排序';
  String get allLoaded => isEnglish ? 'End of list' : '已到底部';

  String get basicInfo => isEnglish ? 'Basic Info' : '基本信息';
  String get allergies => isEnglish ? 'Allergies' : '过敏史';
  String get implants => isEnglish ? 'Implants' : '体内植入物';
  String get conditions => isEnglish ? 'Conditions' : '慢性病/诊断';
  String get medications => isEnglish ? 'Medications' : '正在用药';
  String get healthRecords => isEnglish ? 'Records' : '健康记录';

  String get hidePreview => isEnglish ? 'Hide context preview' : '收起发送内容';
  String get showPreview =>
      isEnglish ? 'Preview scrubbed context' : '查看将发给 AI 的脱敏全文';
  String get savedToTimeline => isEnglish ? 'Saved to timeline' : '已保存到记录';
  String get clipboardEmptyHint => isEnglish
      ? 'Clipboard is empty. Copy the AI reply first.'
      : '剪贴板里还没有文字，请先全选复制 AI 回复';
  String get aiErrorPrefix => isEnglish ? 'AI request failed' : 'AI 请求失败';
  String get aiThinking => isEnglish ? 'AI is thinking...' : 'AI 正在思考…';
  String get saveReplyToTimeline =>
      isEnglish ? 'Save to Records' : '存为 AI 建议记录';
  String get askAiHint =>
      isEnglish ? 'Ask about your reports or symptoms...' : '输入想问医生的健康问题…';

  String get confirmImportArchive =>
      isEnglish ? 'Confirm Import' : '确认导入档案';
  String get archiveNameLabel => isEnglish ? 'Archive Name' : '档案姓名';
  String get confirmImport => isEnglish ? 'Import' : '确认导入';

  String get moveToTrashTitle => isEnglish ? 'Move to Trash' : '移入回收站';
  String get moveToTrashDesc => isEnglish
      ? 'This record will be moved to Trash and removed from your timeline.'
      : '确定将此记录移入回收站？';
  String get speakFailed => isEnglish ? 'Readout failed' : '朗读失败';
  String get stopSpeaking => isEnglish ? 'Stop readout' : '停止朗读';
  String get readAloud => isEnglish ? 'Read aloud' : '语音朗读';
  String get quickNote => isEnglish ? 'Quick Note' : '记一条';
  String get takePhoto => isEnglish ? 'Take Photo' : '拍照记录';
  String get pendingAiLabel => isEnglish ? 'Pending AI' : '待 AI 整理';

  String get pickRecordDate => isEnglish ? 'Pick record date' : '选择记录日期';
  String get contentCannotBeEmpty =>
      isEnglish ? 'Content cannot be empty' : '内容不能为空';
  String get changeDate => isEnglish ? 'Change date' : '修改日期';
  String get tapPhotoToZoom =>
      isEnglish ? 'Tap photo to zoom' : '点击图片可放大查看';
  String get recordContent => isEnglish ? 'Record Details' : '记录内容';
  String get titleLabel => isEnglish ? 'Title' : '名称';
}
