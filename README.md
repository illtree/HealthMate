# HealthMate（健康助手）v1.0.1

> 本地加密个人健康档案与双引擎 AI 病历整理助手（Flutter / Android，MIT License）

HealthMate 是一款**隐私优先（Local-First）**的个人健康记录与病历管理工具。所有档案、检验报告、处方用药与病历照片均通过 **SQLCipher** 加密保存在手机本地，无任何后台追踪、无云端强制同步，也无需内置高体积离线 OCR 引擎。

---

## 核心特性

### 1. 本地加密存储与多档案管理
- 使用 `sqflite_sqlcipher` 对本地数据库进行 AES 加密，数据库密钥与 API Key 均存放于系统安全存储（`flutter_secure_storage`）。
- 支持多份独立健康档案一键切换（姓名、性别、出生日期、血型、过敏史、慢性病/诊断、正在用药、体内植入物、紧急联系人）。
- 内置离线**紧急医疗卡**，关键时刻可免解锁快速展示核心医疗信息。

### 2. 双引擎 AI 整理与交叉核实（BYOK + 免费外部 AI）
- **内置 AI 直连模式（BYOK）**：支持用户自行配置 OpenAI、Google Gemini、Anthropic Claude、通义千问（Qwen）、DeepSeek 或任意兼容 OpenAI 接口的端点、模型与 API Key；支持多图直接识别、自动拆分报告、生成时间轴标题与同步档案建议，并支持 `AI` 综合问诊与多模型交叉核实。
- **免费外部 AI 协作模式**：无需 API Key，拍照后自动在后台完成方向修正、安全缩放与隐私脱敏（`PrivacyScrubber` 剔除姓名、电话、住址与医院推广页脚），通过独立任务栈分享给外部 AI；复制外部 AI 返回的 `【HEALTHMATE_IMPORT】...【/HEALTHMATE_IMPORT】` 结构化结果切回 App 即可一键导入时间轴并合并档案建议。
- **独立 `HMAI1:` 共享口令**：档案导出包（`.hmshare.json`）严格不包含任何 API Key；若需在多台设备间授权共享 API 额度，可通过设置页中的 `HMAI1:` 口令手动导入导出（建议配合限额子 Key 使用）。

### 3. 中英双语与适老化可读性
- 支持跟随系统、简体中文与 English 界面及 AI 提示词切换，提供标准 / 较大 / 超大字体档位与本地语音播报（TTS）。

---

## 目录结构

```text
HealthMate/
├── apps/healthmate          # Flutter 应用主工程
│   ├── lib/core             # 模型、SQLCipher DAO、隐私脱敏、双引擎 AI 与分享服务
│   ├── lib/features         # 时间轴、拍照录入、档案、AI 问诊台、紧急卡与设置页面
│   └── test/unit            # 单元测试
├── AGENTS.md                # 项目工程规范与架构边界
├── LICENSE                  # MIT 开源协议
└── README.md
```

---

## 本地编译与测试

### 环境要求
- Flutter SDK `>= 3.44.0`（推荐 `3.50.x`）
- Dart SDK `>= 3.12.0`
- Android SDK（`minSdk >= 26`，默认构建 `arm64-v8a`）

### 常用命令

```bash
cd apps/healthmate
flutter pub get
flutter analyze --no-fatal-infos
flutter test
flutter build apk --release
```

---

## 隐私与开源安全说明

- 仓库默认 `.gitignore` 已屏蔽签名证书（`*.jks`、`*.keystore`、`key.properties`）、环境变量（`.env*`）、个人导出档案（`*.hmshare.json`、`healthy_bundle.txt`）以及构建产物（`build/`、`*.apk`、`*.aab`）。
- 切勿在提交记录中写入个人真实 API Key、医疗照片或导出的健康档案文件。

---

## 免责声明

HealthMate 仅用于个人健康记录整理、检索与信息辅助整理，**不构成任何医疗诊断、处方或临床治疗建议**。AI 解析结果可能存在误差，任何检查判读与用药调整请务必遵从执业医师指导。

---

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源。
