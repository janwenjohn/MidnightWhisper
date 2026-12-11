

https://github.com/user-attachments/assets/b4cdb9ad-9795-4c74-98cc-4922eccf9e03

# 夜半私语 · Midnight Whisper

![Midnight Whisper Logo](MidnightWhisper/Assets.xcassets/AppIcon.appiconset/AppIcon.png)

**原生 iOS 17+ 端侧直连 AI 语音伴侣客户端**

无中转后端 · 本地大模型优先 · Fish Audio S3 / Drama 实时流式语音 · 全双工免提打断 · 端侧隐私锁

> **Platform:** iOS 17+ (SwiftUI) | **LLM:** Local LLM / OpenAI-Compatible API | **TTS:** Fish Audio S3 & Drama Only | **License:** Non-Commercial Only

---

## 简介

**夜半私语（Midnight Whisper）** 是一款面向深夜陪伴与沉浸式对话体验打造的纯原生 SwiftUI iOS 客户端。

项目采用**零中转后端架构**：iPhone 直接通过标准 OpenAI 兼容协议连接你的**本地大模型**（或第三方兼容 API），同时通过纯 Swift 实现的双向 MessagePack WebSocket 直连 **Fish Audio S3 / Drama** 语音流引擎。所有聊天记录、自定义角色人设、头像与本地语音留档 100% 保存在手机本地沙盒，不经过任何第三方中转服务器。

---

## 系统截图

| 暗夜隐私锁屏 | 图文流式语音 | 全双工实时通话 | 直连与语音设置 |
| :---: | :---: | :---: | :---: |
| ![暗夜隐私锁屏](docs/screenshots/01-lock-screen.png) | ![图文流式语音](docs/screenshots/02-voice-chat.png) | ![全双工实时通话](docs/screenshots/03-live-call.png) | ![直连与语音设置](docs/screenshots/04-settings.png) |
| 自设口令 + Face ID + 切后台隐匿 | 边吐字边播报 + 按住说话 | 硬件 AEC 免提打断 + 实时字幕 | 本地 LLM + S3 / Drama 管理 |

---

## 三种聊天模式

根据不同场景与角色设定，应用内置 **3 种核心聊天模式**，可随时无缝切换：

| 模式 | 适用场景 | 核心能力 |
| :--- | :--- | :--- |
| **1. 纯文字聊天模式** | 日常对话、长文本创作、代码与深度问答 | 关闭语音角色（或在语音角色顶部切至「纯文字」），**完全不调用 TTS 接口**；支持 Markdown 渲染、一键切换 `reasoning_effort`（`none` / `low` / `high` / `xhigh`）并折叠展示思考过程。 |
| **2. 图文流式语音模式** | 沉浸伴聊、微信式语音互动、随时回放 | 开启「自动播语音」后，LLM 流式吐字同时经由 `wss://api.fish.audio/v1/tts/live` 实时合成 44.1kHz PCM 边说边播；底部支持**键盘输入**与**按住说话**（端侧离线 `SFSpeechRecognizer`，上滑取消）；每条语音自动留档可点按回放，支持一键「隐藏 / 显示语气标签」。 |
| **3. 全双工实时语音通话模式** | 闭眼倾听、深夜连麦、免提自然对话 | 点击右上角绿色通话按钮进入全屏沉浸通话界面；基于 `AVAudioSession .voiceChat` 硬件级回声消除（AEC），**外放也能随时开口插话打断（Barge-in）**；支持自定义静音断句阈值（VAD `400ms–1200ms`）、锁屏/后台持续播放以及通话最小化悬浮条。 |

---

## 大模型对接指南（强烈推荐本地大模型）

应用内建标准 **OpenAI 兼容流式客户端**（`GET /v1/models` + `POST /v1/chat/completions` SSE），**既支持本地大模型，也支持任意第三方 OpenAI 兼容 API**。

> **为什么强烈推荐本地大模型？**
> 1. **数据隐私不出域**：对话内容全程留在局域网或个人私有隧道中，无需上传至任何云端厂商。
> 2. **人设与模型完全可控**：由你自主选择本地权重与角色提示词，角色风格连贯稳定，支持自由调优。
> 3. **零 Token 成本与低延迟**：搭配 Mac mini 或本地显卡主机，局域网首字延迟可低至十几毫秒，深夜长聊无额外账单压力。

### 方式 A：对接本地大模型（推荐）

支持所有提供 OpenAI 兼容接口的本地推理引擎：

| 本地推理框架 | 默认监听端口示例 | 填入 App 的 Base URL 示例 |
| :--- | :--- | :--- |
| **Splash / MLX-LM / vLLM / llama.cpp** | `8000` | `http://<LOCAL_IP>:8000/v1` |
| **LM Studio** | `1234` | `http://<LOCAL_IP>:1234/v1` |
| **Ollama** | `11434` | `http://<LOCAL_IP>:11434/v1` |

**配置步骤：**
1. **开启局域网监听**：启动本地推理服务时，确保监听全网卡地址（而非仅本机回环），以便手机能通过局域网访问。
2. **远程外网访问（可选）**：如果在外面用蜂窝网络也想直连家里的本地模型，推荐在电脑与 iPhone 上安装 Tailscale，直接填入主机对应的 Tailscale 私有地址（如 `http://<TAILSCALE_IP>:8000/v1`），无需公网 IP 与端口映射。
3. **在 App 中填入配置**：
   - 打开右上角 **设置** → **本地大模型直连**。
   - 填写 **Base URL**（未写 `/v1` 时客户端会自动补全）。
   - **API Key** 留空即可（若本地服务开启了鉴权则填写对应 Key）。
   - 点击 **「测试连通并拉取模型」**，连通后可直接从下拉菜单选择 `/v1/models` 返回的模型 ID。

### 方式 B：对接第三方 OpenAI 兼容 API

如果暂时没有本地算力，也可以直接对接任意支持 OpenAI 协议的第三方平台（如 DeepSeek、OpenRouter、SiliconFlow 等）：
1. 在设置页将 **Base URL** 修改为服务商提供的地址（例如 `https://api.deepseek.com/v1` 或 `https://openrouter.ai/api/v1`）。
2. 在 **模型 ID** 中填写对应模型名（如 `deepseek-chat`）。
3. 在 **可选 API Key** 栏填入你的服务商密钥，点击测试连通即可使用。

---

## TTS 语音对接指南（仅支持 S3 / Drama）

> **重要说明**：本项目的语音引擎深度适配了 **Fish Audio** 的双向 MessagePack WebSocket 流式协议（`wss://api.fish.audio/v1/tts/live`，自动回退至 HTTP `POST /v1/tts`）及情感发声标签语法（如 `[轻笑]`、`[耳语]`、`[叹息]`、`<whisper>...</whisper>` 等），**目前仅支持对接 Fish Audio 的 S3 系列与 Drama 系列模型**，暂不支持其他 TTS 服务商或旧版模型。

### 支持的模型列表

| 模型标识（HTTP `model` Header） | 特点说明 | 低延迟参数（`latency: low`） |
| :--- | :--- | :--- |
| **`s3-pro-free`**（默认） | S3 Pro 免费同款，零余额门槛开箱体验 | 自动省略（使用 `balanced`） |
| **`s3-pro`** | S3 Pro 付费低延迟版，音质与呼吸感更细腻 | 支持开启 |
| **`drama-3`** | Drama 3 戏剧化模型，情绪起伏与角色演绎张力更强 | 支持开启 |

### 配置步骤
1. 前往 Fish Audio 官网注册账号并获取 **API Key**。
2. 打开 App **设置** → **Fish Audio 云端语音直连**，粘贴并保存你的 API Key。
3. 在 **音色 ID 维护** 中，可以直接使用默认预设，也可以从 Fish Audio 语音库复制任意 32 位 `Reference ID` 添加自定义音色。
4. 在 **角色编辑页** 为每个角色独立指定音色与 TTS 模型（`s3-pro-free` / `s3-pro` / `drama-3`）；如需微调语气标签生成规范，可在设置页直接编辑全局 **TTS Prompt**（仅开启语音的角色会自动拼接，纯文字角色不会附加）。

---

## 隐私与安全设计

- **100% 端侧本地存储**：会话记录、角色设定、自定义头像与 MP3 缓存均存储在 iPhone 本地沙盒，支持单窗口清空或一键彻底清空。
- **应用级隐私锁**：首次启动由用户自设私密口令（端侧加盐 SHA-256 哈希存储，无硬编码默认密码），支持 **Face ID** 生物识别解锁，切入后台自动隐匿锁定。
- **开箱即用的开源/私有配置隔离**：仓库中不包含任何真实密钥或个人签名信息，通过 `.gitignore` 严格隔离 `PrivateConfig/`。

---

## 编译与运行

### 环境要求
- macOS + Xcode 15.0 或更高版本
- iOS 17.0+ 真机（实时通话与端侧离线语音识别需在真机体验）

### 快速构建
1. 克隆仓库并用 Xcode 打开工程：
   ```bash
   git clone https://github.com/janwenjohn/MidnightWhisper.git
   cd MidnightWhisper
   open MidnightWhisper.xcodeproj
   ```
2. **配置个人签名（推荐，不污染 Git 记录）**：
   ```bash
   cp -r PrivateConfig.example PrivateConfig
   ```
   编辑 `PrivateConfig/Local.xcconfig`，填入你自己的 Apple `DEVELOPMENT_TEAM` 和 `APP_BUNDLE_IDENTIFIER`（`Config/Signing.xcconfig` 会通过 `#include? "../PrivateConfig/Local.xcconfig"` 自动加载，且 `PrivateConfig/` 已被 `.gitignore` 忽略）。
3. **可选预置配置**：如需编译时自动打包默认 Fish Audio Key 或默认本地模型地址，可将配置放入 `PrivateConfig/` 目录对应文件；不配置则完全以开源默认模式运行，进入 App 后在设置页填写即可。
4. 连接 iPhone，选择 `MidnightWhisper` Scheme，点击 **Run (⌘R)** 编译安装。

---

## 开源协议（License）

本项目采用 **非商业用途源码可用协议（Non-Commercial Source-Available License）**，完整条款请查看 [LICENSE](LICENSE)。

- **允许**：个人学习、研究、自用部署与非商业性质的二次修改。
- **禁止**：任何形式的商业使用、收费分发、上架 App Store 或作为付费服务/SaaS 运营。

---

## 联系方式

如有商业授权咨询、功能建议或合作意向，欢迎通过以下方式联系作者：

- **Email**：`janwenjohn@gmail.com`
- **GitHub**：`https://github.com/janwenjohn/MidnightWhisper`
