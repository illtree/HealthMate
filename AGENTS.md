# HealthMate — AGENTS.md
# AI 协作规范与项目知识库

> 所有参与本项目的 AI Agent 必须首先阅读本文件。
> 最后更新：2026-11-18

---

## 项目概览

**HealthMate** 是一款完全开源（MIT）的个人健康医疗助手 Android App。

**核心定位：** 个人健康数据的本地加密存储 + AI问询上下文生成器。
不是医疗诊断工具，不替代医生，只帮用户把散乱的健康数据整理好、方便与AI沟通。

**目标用户：** 中老年人（60岁以上）及其子女。

**技术栈：**
- 框架：Flutter (Dart)
- 平台：Android 8.0+（首先），iOS（未来）
- 本地数据库：SQLite + SQLCipher（加密）
- OCR：Google ML Kit Text Recognition（离线）
- STT：Google ML Kit Speech（离线）
- TTS：flutter_tts（系统TTS）
- 加密：SQLCipher + Flutter Secure Storage

---

## 目录结构

```
d:\healthy\
├── AGENTS.md                      ← 本文件，AI协作规范
├── README.md                      ← 用户/开发者说明
├── CHANGELOG.md                   ← 版本变更记录
├── docs/
│   ├── 业务逻辑链条.md             ← 数据流、状态机、防呆矩阵
│   ├── architecture.md            ← 架构决策记录
│   ├── data-model.md              ← 数据模型文档
│   └── sprints/
│       └── v0.1-sprint.md         ← 当前Sprint任务
├── apps/
│   └── healthmate/                ← Flutter主应用
│       ├── pubspec.yaml
│       ├── android/
│       ├── lib/
│       │   ├── main.dart
│       │   ├── core/
│       │   │   ├── models/        ← 数据模型（Dart类）
│       │   │   ├── database/      ← 数据库层（DAO + Migration）
│       │   │   ├── encryption/    ← 加密工具
│       │   │   └── constants.dart ← 全局常量
│       │   ├── features/
│       │   │   ├── timeline/      ← 时间轴（主页面）
│       │   │   ├── capture/       ← 拍照 + OCR
│       │   │   ├── voice/         ← 语音输入输出
│       │   │   ├── profile/       ← 健康档案（血型、慢病、用药）
│       │   │   ├── ai_export/     ← 结构化Prompt生成 + 一键复制
│       │   │   ├── emergency/     ← 紧急医疗卡
│       │   │   └── settings/      ← 设置（字号、API Key、档案管理）
│       │   └── shared/
│       │       ├── theme/         ← 大字主题、配色
│       │       └── widgets/       ← 公共UI组件
│       └── test/
│           ├── unit/
│           ├── widget/
│           └── integration/
└── packages/
    └── hm_core/                   ← 未来抽取的共享核心包
```

---

## 核心数据模型

### HealthRecord（所有记录的基类）

```dart
class HealthRecord {
  final String id;           // UUID
  final DateTime eventTime;  // 健康事件实际发生时间（用户指定或默认为录入时间）
  final DateTime uploadTime; // 录入App的时间（系统自动）
  final RecordSource source; // photo | voice | text | ai_response | device
  final RecordType type;     // report | prescription | symptom | medication | ai_reply | other
  final String profileId;    // 所属用户档案ID
  final String? rawFilePath; // 原始文件路径（照片/音频）
  final String content;      // 文字内容（OCR结果/STT结果/手动输入）
  final Map<String, dynamic> structured; // 结构化提取字段
  final List<String> tags;   // 用户标签
}
```

### HealthProfile（用户档案）

```dart
class HealthProfile {
  final String id;
  final String name;         // 显示名称
  final String? avatarPath;
  final DateTime? birthDate;
  final String? bloodType;   // A/B/AB/O + RH
  final List<String> allergies;
  final List<ChronicCondition> conditions;  // 慢性病
  final List<Medication> currentMedications;
  final List<MedicalImplant> implants;      // 植入设备（影响MRI等）
  final List<EmergencyContact> emergencyContacts;
}
```

---

## 关键业务规则

1. **双时间戳必填**：所有记录必须有 `eventTime` 和 `uploadTime`，缺一不可。
2. **原始文件保留**：拍照保存原图，语音保存原始音频，不可删除（只可归档）。
3. **来源标注**：每条记录必须标注 `source`，AI回复也是一条记录，来源为 `ai_response`。
4. **免责声明强制**：所有AI建议展示时，必须附带免责声明文字，不可由用户关闭。
5. **加密优先**：数据库默认加密，密钥存储在 Flutter Secure Storage。
6. **离线优先**：核心功能（查看、录入、提醒）不依赖网络。

---

## 核心设计优先级

> **功能完整 > 数据安全 > 流畅性能**
> 所有 AI Agent 在做技术取舍时必须遵循此顺序。

### 功能完整（最高优先级）
- 所有计划功能必须可用，不可静默裁剪
- 任何异常（OCR失败、录音被占用、网络断开）必须有明确的用户可见提示
- 边界情况必须处理：老人可能输入空内容、反复点击、切换到其他App再回来

### 数据安全（第二优先级）
- 数据库必须加密（SQLCipher），无论如何不能跳过
- 所有加密/解密操作必须在后台 Isolate 执行，绝不阻塞 UI 主线程
- AI 调用前必须脱敏（真实姓名→"用户"，不发送身份证号）
- 文件（照片/音频）加密存储，密钥存 Android Keystore

### 流畅性能（第三优先级，老年用户体验关键）
目标设备：Android 8.0+，包括 2GB RAM 的中低端机。

**强制性能规范（所有 Agent 编写代码时必须遵守）：**

```dart
// ✅ 正确：ListView.builder 懒加载
ListView.builder(itemBuilder: (ctx, i) => RecordCard(records[i]))

// ❌ 错误：一次性渲染所有子项
ListView(children: records.map((r) => RecordCard(r)).toList())

// ✅ 正确：数据库操作在 Isolate
final records = await compute(queryRecords, profileId);

// ❌ 错误：在主线程做数据库/加密
final records = db.querySync(profileId); // 阻塞UI

// ✅ 正确：能用 const 就用 const
const SizedBox(height: 16)
const Text('健康记录')

// ✅ 正确：OCR异步，先显示图片再识别
// 1. 立即显示原图（用户不等待）
// 2. 后台跑 OCR
// 3. OCR 完成后更新文字区域
```

**关键响应时间要求：**
- 页面切换：< 100ms
- 语音按下即录：< 50ms（提前初始化录音引擎）
- 时间轴滚动：稳定 60fps
- OCR 识别：后台执行，不阻塞用户操作

## AI Agent 工作规范

### 接手任务时必读
1. 本文件（AGENTS.md）
2. `docs/业务逻辑链条.md`（理解数据流）
3. 当前 Sprint 文件（`docs/sprints/v0.1-sprint.md`）

### 编码规范
- Dart 代码遵循 `flutter analyze` 零警告
- 所有公共方法必须有文档注释
- 数据库操作使用 DAO 模式，不在UI层直接操作DB
- 状态管理：使用 Riverpod（Provider的升级版）
- 错误处理：所有异步操作必须有 try-catch，错误需要用户可见的提示

### 提交规范
```
feat: 新功能
fix: 修复Bug
refactor: 重构（无功能变化）
docs: 文档
test: 测试
chore: 构建/依赖
```

### 验证标准
每次提交前必须通过：
```bash
flutter analyze    # 零警告
flutter test       # 全部通过
flutter build apk  # 构建成功
```

---

## 版本路线图

| 版本 | 主题 | 核心功能 |
|------|------|---------|
| **v0.1** | 存+说 | 拍照OCR、语音输入输出、时间轴、一键复制AI Prompt、紧急医疗卡、多档案 |
| v0.2 | 问 | App内AI对话（API Key模式）、AI回复存入时间轴 |
| v0.3 | 比 | 多AI并行对比、就诊备忘单生成、药品扫码 |
| v0.4 | 接 | 华为/小米健康接入、蓝牙血糖仪、WebDAV云同步 |
| v0.5 | 离线 | 本地Whisper模型、iOS发布 |

---

## 联系与贡献

- GitHub: https://github.com/[待定]/healthmate
- License: MIT
- 语言: 中文优先，计划双语（中/英）
