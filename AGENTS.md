# 健康助手（HealthMate）项目专属协作规范 (AGENTS.md)

> 本文件位于仓库根目录 `D:\healthy\AGENTS.md`，只记录**健康助手**项目的架构边界、构建门禁与真实踩坑沉淀。通用协作习惯由全局通用版 `AGENTS.md` 负责。

---

## 一、项目定位与不可突破的边界

1. **命名统一**：应用展示名称统一为 **健康助手**（包名/Slug：`healthmate`），禁止回退使用旧称“健康伴侣”。
2. **纯离线与本地加密铁律**：
   - 运行目录：`D:\healthy\apps\healthmate`（Flutter 3.27.4 / Dart 3.6.2，SQLCipher 本地加密）。
   - 当前版本坚持 **100% 离线本地处理**，禁止擅自恢复或接入云端 AI 识图接口（`lib/core/services/ai_vision_ocr_service.dart` 已刻意删除）。
3. **服务对象去限制**：文案与数据结构不得限制仅限“家人”使用，必须兼容本人、家人及其他照护对象。

---

## 二、目录结构与交付工作台约定

- **Git 仓库根目录**：`D:\healthy`
- **Flutter 应用根目录**：`D:\healthy\apps\healthmate`
- **若通过 AI Studio Web 工作台生成 `update_healthmate.ps1`（`src/data/healthmatePatch.ts`）**：
  1. **JS 模板字符串内嵌 Dart 代码转义铁律**：
     - Dart 字符串插值必须写 `\$`（如 `\${value}`），防止被 JS 提前求值。
     - 非 raw Dart 字符串与拼接正则中禁止裸写 `\s` / `\d`，统一使用 Dart raw 字符串拼接（如 `RegExp(sec + r'\s*[:：]?')`）；当正则内包含单引号 `'` 时改用 `r"""..."""`。
     - 每次修改 `healthmatePatch.ts` 后，必须先通过 `npx tsx` 校验实际导出的 Dart 代码内容与正则，再执行 `npm run build` 与 lint 检查。
  2. **防浏览器误拦命令规则**：
     - 给用户的 PowerShell 执行命令禁止包含 `powershell -ExecutionPolicy Bypass`，统一使用 `Unblock-File "$HOME\Downloads\update_healthmate.ps1"; & "$HOME\Downloads\update_healthmate.ps1"`，避免触发 uBlock Origin ClickFix 拦截。

---

## 三、核心模块踩坑清单（改代码必检）

1. **离线 OCR 预处理与纠错 (`lib/core/services/ocr_post_processor.dart`)**：
   - 大图识别必须保留局部均光去阴影（`_buildEnhancedGrayscale`）+ 竖向重叠分块（`prepareOcrTiles`）+ 跨分块去重（`deduplicateLines`）。
   - `deduplicateLines` 必须同时判断**纵向接近 + 横向重叠**，禁止仅按行文字或 Y 坐标误删多栏检验单同行不同列数据。
   - `_medicalTypoMap` 替换顺序遵循**“误识标签纠偏优先于复合词条”**（例如 `上诉:` → `主诉:` 必须排在 `主诉:驾人` → `主诉:骂人` 之前）。
   - 表头清洗需持续覆盖 `现住址 / 住址 / 工作单位 / 电话 / 性别 / 年龄 / 姓名` 及 `科\s+室` 空格归一化。

2. **医疗结构化提取与标题生成 (`lib/core/services/medical_text_extractor.dart`)**：
   - `extractEventTime` 必须保证**主日期标签（报告/检查/检验）优先于次日期标签（就诊/诊断/采样/打印）**。
   - `buildTimelineTitle` 严禁回落到任意 OCR 原始首行；病历/处方优先识别主文书类型（避免门诊病历因含“辅助检查：血常规”被误标成“血常规 · 电话: 性别:男”）。
   - 慢病/过敏/用药三处提取同步防呆：
     - 慢病：清理引号/空格后再匹配，严控分句/句末否定词、家族史、`待排/疑似` 语境，避免“无‘冠心病’史”误提取；
     - 过敏：禁止跨到下一个 `[字段名]:`（如 `过敏史: 个人史: 无`）；
     - 用药：使用边界约束防止 `g/L`、`mg/L`、`ug/L`、升降箭头 `↑/↓` 及参考区间行被误判为 `g/mg` 药物剂量。

3. **适老化大字体 UI (`capture_page.dart` / `profile_page.dart` / `timeline_page.dart`)**：
   - 禁止在列表行、日期选择器、底部弹窗里用无收缩的固定宽度布局；统一使用 `Expanded` / `Flexible` / `Wrap` / `FittedBox`，确保系统大字体下不裁切、不溢出。

4. **版本同步检查**：
   - 每次升级补丁时，须同步核对 `pubspec.yaml`、`lib/features/settings/settings_page.dart` 展示版本号与工作台 `PATCH_VERSION` 三处一致。
5. **记录增删改联动刷新**：
   - 任何新增、修改正文/日期或删除记录操作后，必须同步刷新 `timelineProvider` 并调用 `invalidateRecordQueries(ref)`，保证“分享 -> 复制给 AI”页即时读取最新数据。
6. **AI 分享文本构造 (`lib/core/services/ai_export_formatter.dart` & `ai_export_page.dart`)**：
   - 统一由 `AiExportFormatter` 构造完整记录上下文（含基本信息性别/年龄/血型、过敏、植入设备、慢病、用药，及记录类型/完整年月日/正文），禁止在页面里手写仅含 `summary` 的截断拼接；“复制给 AI”默认近3个月且不再提供摘要截断开关；导出拍照记录正文前须先经过 `OcrPostProcessor.stripIrrelevantReportFields` 二次去噪，且不再追加“原始拍照记录”提示语；新增格式规则须同步补齐 `test/unit/ai_export_formatter_test.dart`。
7. **档案性别安全兼容与同名合并 (`profile_dao.dart` & `family_share_service.dart`)**：
   - 严禁盲改未纳入补丁清单的 `health_profile.dart` / `database_helper.dart`；`profiles.gender` 通过 `HealthProfileDao` 的幂等 `PRAGMA table_info` + `ALTER TABLE` 读写，保证不破坏本机 SQLCipher 数据库兼容。
   - 导入同名档案时须先展示差异摘要（基础字段、用药/慢病差异、新增与去重记录数）并支持“保留本机”或“覆盖同名差异项”，病历记录始终只增不删。
8. **时间轴检索 SQL 列安全边界 (`record_dao.dart`)**：
   - `health_records` 条件过滤仅允许引用已确认存在的列（`profile_id`、`is_deleted`、`type`、`content`、`event_time`），严禁猜测未补丁表的序列化列名。

---

## 四、本地验证门禁与 Git Hygiene

1. **交付前四步全绿缺一不可（在 `D:\healthy\apps\healthmate` 执行）**：
   - `flutter pub get`
   - `flutter analyze`（必须 `No issues found!`）
   - `flutter test`（必须 100% 通过）
   - `flutter build apk --release`
2. **严禁入库文件**：签名密钥（`*.jks`、`*.keystore`、`key.properties`）、本地导出文件（`healthy_bundle.txt`）、编译产物（`build/`、`*.apk`）及个人测试截图不得推送到公开 GitHub 仓库。
