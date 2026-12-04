# 健康助手（HealthMate）项目专属协作规范 (AGENTS.md)

> 本文件位于仓库根目录 `D:\healthy\AGENTS.md`，只记录**健康助手**项目的架构边界、构建门禁与真实踩坑沉淀。通用协作习惯由全局通用版 `AGENTS.md` 负责。

---

## 一、项目定位与不可突破的边界

1. **命名与极简 UI 铁律**：应用展示名称统一为 **健康助手 / HealthMate**（包名/Slug：`healthmate`），禁止回退使用旧称“健康伴侣”，所有用户可见界面文案严禁出现“家人”或“家庭成员”（应保持对象中性，如“共享”“对方”）；底部第 3 栏统一精简为 **`AI`** 且 `AiExportPage` 内部禁止再叠放 `AI | 分享` 重复开关（档案打包分享/导入统一放在 `档案` 页与 `设置 -> 档案管理`），`档案` 页移除顶部与下方重复的 `紧急医疗卡` 与 `用药提醒` 快捷卡，直接呈现 `基本信息`、`过敏史`、`慢性病/诊断`、`正在用药`、`体内植入物` 与 `紧急联系人`；时间轴悬浮操作按钮只保留纯图标（键盘输入 + 相机拍照，不带文字），时间筛选条保持单行且使用最简词（`全部`/`3个月`/`1年`/`自定义`），设置页 SegmentedButton 单独成行防止标题竖排挤压。
2. **数据本地加密 + AI 双引擎极简架构（`v0.5.0+`）**：
   - 运行目录：`D:\healthy\apps\healthmate`（Flutter 3.50.1 / Dart 3.14.0，Android SDK 36 / `minSdk >= 26`，SQLCipher 本地加密 + `FlutterSecureStorage`）。
   - **已彻底移除所有离线 OCR 依赖**（`paddle_ocr_native`、`google_mlkit_text_recognition` 及 `id_card_scan_helper.dart` 均已清理），仅保留纯 Dart `image: ^4.3.0` 在后台 Isolate 中完成方向修正与 JPEG 压缩，避免原生 `.so` 体积膨胀与识别乱码。
   - **底层双引擎、界面零切换**：
     - **配置了 API Key（内置 AI 直连）**：拍照后一键“保存并由 AI 整理”，多图直传视觉大模型自动分报告/多页排序/提取日期/生成标题与脱敏正文/建议同步档案条目；“AI”页直接应用内对话；断网或调用失败时照片兜底保存为 `pending_ai` 记录，联网后可一键批量整理。
     - **未配置 API Key（免费外部 AI 模式）**：拍照后一键“保存并发给 AI 整理”，先永久保存照片与 `pending_ai` 记录，同时复制统一的多报告提示词并拉起系统分享发给外部 AI；切回 App 时通过剪贴板监听自动识别 `【HEALTHMATE_IMPORT】...【/HEALTHMATE_IMPORT】`（兼容旧 `【报告校对：...】`），一键建档/拆分/替换待整理记录并保留原图。
   - **中英双语国际化**：所有页面、标签与 AI 提示词统一通过 `lib/core/l10n/app_strings.dart`（支持跟随系统 / 中文 / English）。
   - **网络交由用户自决**：`AndroidManifest.xml` 声明 `android.permission.INTERNET`；AI 服务商预设（OpenAI / Gemini / Claude / 通义千问 / DeepSeek / 自定义兼容端点）均支持用户自定义 Base URL、模型与 Key，不硬编码代理。
3. **Key 安全与独立口令授权**：
   - 普通健康档案导出包（`.hmshare.json`，`FamilyShareService`）**严禁携带或导出任何 AI API Key**。
   - 共享额度通过 设置 -> AI 服务 内的 `HMAI1:` 独立口令按需手动导出与导入，提醒用户优先创建限额子 Key。

---

## 二、目录结构与交付工作台约定

- **Git 仓库根目录**：`D:\healthy`
- **Flutter 应用根目录**：`D:\healthy\apps\healthmate`
- **通过 AI Studio Web 工作台生成 `update_healthmate.ps1`（`src/data/healthmatePatch.ts`）**：
  1. **JS 模板字符串内嵌 Dart 代码转义铁律**：
     - Dart 字符串插值必须写 `\$`（如 `\${value}`），防止被 JS 提前求值。
     - 非 raw Dart 字符串与拼接正则中禁止裸写 `\s` / `\d`，统一使用 Dart raw 字符串（`r'\\s+'` 在 JS 模板字符串内写为 `r'\\\\s+'`）并由 `verifyPatch.ts` 自动扫描 `[object Object]` 与断链引用。
  2. **防浏览器误拦命令规则**：
     - 给用户的 PowerShell 执行命令禁止包含 `powershell -ExecutionPolicy Bypass`，统一使用 `Unblock-File "$HOME\Downloads\update_healthmate.ps1"; & "$HOME\Downloads\update_healthmate.ps1"`。

---

## 三、核心模块踩坑清单（改代码必检）

1. **隐私脱敏与图片后台压缩 (`lib/core/services/privacy_scrubber.dart`)**：
   - 任何对外输出给内置或外部 AI 的文本与上下文，必须经过 `PrivacyScrubber.stripIrrelevantReportFields(..., patientName: profile?.name)` 抹除姓名、住址、电话、工作单位、卡号与医院广告页脚。
   - 大图上传与分享前统一走 `Isolate.run` 方向烘焙与 `<=1600px` JPEG 压缩，禁止在 UI 主线程解码大图。
2. **AI 视觉整理与外部回写协议 (`lib/core/services/ai_vision_service.dart` & `ai_export_formatter.dart`)**：
   - `AiVisionService` 使用标准 `dart:io` `HttpClient`，同时兼容 OpenAI `/chat/completions`、Gemini `/models/{model}:generateContent` 与 Anthropic `/messages`，且必须通过 `photo_indices` 安全兜底确保**任何已拍原图都不会因 AI 漏标索引而丢失**。
   - `AiExportFormatter.parseExternalAiResponse` 同时支持 `【HEALTHMATE_IMPORT】JSON【/HEALTHMATE_IMPORT】` 与旧版 `【报告校对：YYYY-MM-DD 名称】...【/报告校对】`，并将正文与 `remainingAdvice` 干净分离；任何回写替换待整理记录的操作必须保留全部 `rawFilePath` / `photo_paths` 并调用 `invalidateRecordQueries(ref)`。
3. **适老化大字体 UI 与极简交互**：
   - 拍照录入与详情页严禁堆砌“继续加页”“手动拆分”“识别正文编辑墙”等多余按钮；日期筛选使用单行 `Row` + `Expanded` + `FittedBox` 防止折行或横向裁剪；深色全屏看图页（`_FullScreenPhotoPage`）必须显式指定白色 `titleTextStyle` 与图标色。
4. **版本同步检查**：
   - 每次修改补丁并构建发布后，版本号统一递增 `+0.0.1`，须同步核对 `pubspec.yaml`、`lib/features/settings/settings_page.dart` 展示版本号、脚本提示与工作台 `PATCH_VERSION` 一致。
5. **档案性别兼容与检索安全边界**：
   - `profiles.gender` 通过 `HealthProfileDao` 幂等 `PRAGMA table_info` + `ALTER TABLE` 读写，兼容 `男/女/Male/Female`；时间轴 SQL 过滤仅允许引用已确认存在的列名（`profile_id`、`is_deleted`、`type`、`content`、`event_time`）。

---

## 四、防反复 Bug 工程流程与模拟测试门禁

1. **双引擎同权同步（Dual-Engine Parity）**：
   - 任何涉及日期纠偏（`normalizeCapturedRecordDate`）、多图编号角标（`prepareIndexedShareFilesIsolate`）、重复报告拦截（`findDuplicateRecord`）、隐私脱敏（`stripIrrelevantReportFields`）及档案建议同步的改动，必须同步检查并覆盖「内置 AI 直连（`capture_page.dart` / `timeline_page._batchOrganizePendingWithApi`）」与「外部 AI 剪贴板导入（`timeline_page._importFromClipboard`）」两条路径，严禁只修一边。
2. **跨文件 Dart 静态自检前置（`npm test` 门禁）**：
   - Web 工作台生成 `update_healthmate.ps1` 前，必须由 `scripts/verifyPatch.ts` 对全部 `.dart` 文件执行跨文件 `import` 校验（覆盖 `MedicalTextExtractor`、`PrivacyScrubber`、`AiVisionService`、`AiExportFormatter`、`ExternalShareService`、`FamilyShareService`、`providers` 与路由页面）、跨文件命名参数契约校验、`()`/`{}` 括号平衡与 JS 模板 `$` 转义扫描，拦截缺失引用等低级编译错误。
3. **多图物理编号与批次隔离**：
   - 多图发送必须生成带 `P0..Pn` 左上角角标的临时压缩副本（不改动相册原图），并在内置 API 中逐张插入 `[Photo index X / PX]` 标签；外部 AI 分享绑定 `lastExternalShareBatchProvider` 防止历史待整理图串号，解析侧自动兼容 `1..N` 起始偏移。
4. **家用仪器时钟纠偏、全球防未来日期与全入口去重**：
   - 提示词必须注入当日真实日期，并对家用血压计/血糖仪等设备屏幕读数自动纠正过时年份（不影响历史医院纸质报告），同时拦截误设的未来日期（`> 参考日 + 1 天`）避免置顶霸占时间线；
   - **识图前 SHA-256 零消耗拦重**：在 `CapturePage` 队列添加与发起 AI 识别前，计算原图 SHA-256 并比对 `photo_hashes`，对完全相同的已入库原图直接提示取消，省掉无谓 API Token 与时间；
   - 识别回写与 `FamilyShareService` 档案包合并均结合同日标题与临床数值指纹自动跳过重复报告（同时放行同日多次测量的不同数值）。
5. **配置双写持久化与冷启动状态校验**：
   - API Key、语言、当前档案与引导偏好通过可注入 `AppPrefsStore` 同时双写到本地 SQLCipher 加密库 `app_preferences` 表与 `FlutterSecureStorage`（开启 `encryptedSharedPreferences`），并在启动及编辑前 `ensureLoaded()`，杜绝 Android 重启后配置丢失。
6. **端到端场景与状态层模拟测试（`test/unit/end_to_end_simulation_test.dart`）**：
   - 每次发布构建前必须通过全套单元测试 + 6 项核心场景/状态模拟测试（覆盖 6 页混拍乱序、家用设备时钟滞后、跨次重复扫码、药物误判过敏与 Key 隔离、SHA-256 零消耗拦重+防未来日期、冷启动容器重启 Key 保活）。

---

## 五、本地验证门禁与 Git Hygiene

1. **交付前四步全绿缺一不可（在 `D:\healthy\apps\healthmate` 执行）**：
   - `flutter pub get`
   - `flutter analyze --no-fatal-infos`
   - `flutter test`（必须 100% 通过）
   - `flutter build apk --release`
2. **严禁入库文件**：签名密钥（`*.jks`、`*.keystore`、`key.properties`）、本地导出文件（`healthy_bundle.txt`）、编译产物（`build/`、`*.apk`）及个人测试截图不得推送到公开 GitHub 仓库。
