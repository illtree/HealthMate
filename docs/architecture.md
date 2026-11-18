# HealthMate 架构决策记录

> Architecture Decision Records (ADR)
> 记录所有重要架构决策及其理由，AI Agent 修改架构前必须阅读。

---

## ADR-001：单机本地 App（非 Server-Client）

**决策**：采用纯本地 Flutter App 架构，不自建服务器。

**理由**：
- 医疗数据敏感，自建服务器带来隐私风险和《个保法》合规压力
- 开源项目不能依赖中心化服务器（社区 fork 后无法使用）
- 完全离线可用，适合老年用户网络环境
- 运营成本为零，项目可永续维护

**云同步方式**：用户自选 WebDAV 兼容云盘（v0.4 实现）

---

## ADR-002：MIT 开源许可证

**决策**：使用 MIT License。

**理由**：传播性最广，对社区贡献者和商业用户都友好，无附加义务。

---

## ADR-003：Flutter 跨平台框架

**决策**：使用 Flutter (Dart) 开发。

**理由**：
- 一套代码支持 Android（首先）和 iOS（v0.5）
- UI 完全自定义，老年人大字模式实现灵活
- Google ML Kit 有完整的 Flutter 插件
- 社区成熟，插件生态丰富

---

## ADR-004：双时间戳数据模型

**决策**：所有 HealthRecord 必须同时记录 `eventTime`（事件发生时间）和 `uploadTime`（录入时间）。

**理由**：
- 老人可能今天拍昨天、三天前的化验单
- 两个时间都有医疗价值
- `uploadTime` 由系统自动填写，不可更改
- `eventTime` 默认为当前时间，用户可修改

---

## ADR-005：AI 双模式（API Key + 一键复制）

**决策**：同时支持 App 内 AI 对话（需 API Key）和一键复制 Prompt 到剪贴板两种模式。

**理由**：
- 老年用户已有使用习惯的 AI 客户端（豆包、Kimi 等）
- 一键复制模式无需任何配置，零门槛
- API Key 模式给有需求的技术用户
- 两种模式下 AI 回复都可粘贴回 App 存为记录

---

## ADR-006：状态管理使用 Riverpod

**决策**：使用 Riverpod 进行状态管理。

**理由**：
- 比 Provider 更安全（编译时检查）
- 比 Bloc 更简洁，适合中型项目
- 对测试友好

---

## ADR-007：本地 OCR 和 STT（离线优先）

**决策**：OCR 和语音识别首选 Google ML Kit 离线方案。

**理由**：
- 完全离线，无网络需求
- 免费，零配置，无 API Key
- 医疗数据不经过第三方服务器
- 效果对于常见医疗文档已足够

**升级路径**：用户配置 API Key 后，可自动切换到 Whisper API 获得更好的 STT 效果。

---

## ADR-008：数据加密方案

**决策**：
- 数据库：SQLCipher（整库加密）
- 文件（照片/音频）：AES-256
- 密钥存储：Android Keystore（通过 Flutter Secure Storage）

**理由**：手机丢失或被盗时，医疗数据不可被读取。
