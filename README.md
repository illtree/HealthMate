# HealthMate 健康伴侣

> 把散乱的医疗记录整理好，让 AI 真正了解你的健康状况。

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Platform](https://img.shields.io/badge/Platform-Android-green.svg)]()
[![Flutter](https://img.shields.io/badge/Flutter-3.x-blue.svg)]()

---

## 这是什么

HealthMate 是一款**完全免费、开源、数据存在你自己手机上**的个人健康档案助手。

专门为中老年人设计，解决一个真实的痛点：**去看病时，说不清楚自己的病史、用药、检查结果。**

## 核心功能（v0.1）

- 📷 **拍照存档**：拍下医院报告、处方，自动识别文字，按时间排好
- 🎙️ **语音记录**：说出今天的感受，自动转文字存档
- 🔊 **语音朗读**：让手机朗读你的记录，不用眯眼看小字
- 🤖 **一键复制给AI**：自动整理你的健康上下文，复制到任何AI助手对话框
- 🚨 **紧急医疗卡**：血型、过敏、植入设备，急救时一秒找到
- 👨‍👩‍👧 **多人档案**：老两口各有一个，一台手机搞定

## 设计原则

- **数据只在你的手机上**，不经过任何服务器
- **完全离线可用**，断网也能查记录、录入、提醒
- **大字、大按钮**，60岁以上老人也能轻松使用
- **AI建议仅供参考**，软件强调遵照医嘱

## 快速开始（开发者）

```bash
# 克隆项目
git clone https://github.com/[待定]/healthmate.git
cd healthmate/apps/healthmate

# 安装依赖
flutter pub get

# 运行
flutter run

# 测试
flutter test
flutter analyze
```

## 贡献

欢迎 PR！特别需要：
- 🩺 医疗从业者帮助审核建议内容的准确性
- 📱 适配更多蓝牙健康设备
- 🌐 英文翻译

请先阅读 [AGENTS.md](./AGENTS.md) 了解项目规范。

## 免责声明

HealthMate 提供的所有 AI 建议仅供参考，不构成医疗诊断。请遵照医嘱，在医生指导下做出医疗决策。

## 许可证

MIT License — 自由使用、修改、分发。
