# xiaomimimo-extended

Claude Code skill — 解锁小米 MiMo Coding Plan 的隐藏能力：联网搜索、图片理解、音频理解、视频理解。

> **本 skill 需要配置两个 API Key。**
> - **Token Plan Key** (`tp-xxx`) — 图片/音频/视频理解（走 Credits）
> - **按量付费 Key** (`sk-xxx`) — 联网搜索（单独计费，¥25/1000次）
>
> 两个 Key 对应 MiMo 平台两套不同的计费系统。Token Plan 不支持联网搜索插件。
> 使用联网搜索前，必须先在[插件管理](https://platform.xiaomimimo.com/#/console/plugin)页面开通 Web Search 插件。

## 功能一览

| 工具 | 说明 | 计费方式 |
|------|------|----------|
| **联网搜索** | 实时互联网搜索，支持地区定向、强制搜索、关键词数量控制 | 按量付费（¥25/1000次） |
| **图片理解** | 分析图片、截图、设计稿、文档照片，支持 OCR | Token Plan Credits |
| **音频理解** | 会议录音转写、播客总结、语音备忘结构化 | Token Plan Credits |
| **视频理解** | 教程步骤提取、产品演示分析、Bug 复现定位 | Token Plan Credits |

## 前置条件

1. 拥有小米 MiMo API 账号：[platform.xiaomimimo.com](https://platform.xiaomimimo.com)
2. **Token Plan** 订阅（用于图片/音频/视频）— 在[订阅管理](https://platform.xiaomimimo.com/#/console/plan-manage)获取 Key
3. **按量付费** API Key（用于联网搜索）— 在 [API Keys](https://platform.xiaomimimo.com/#/console/api-keys) 获取 Key，并在[插件管理](https://platform.xiaomimimo.com/#/console/plugin)开通 Web Search 插件

## 安装

```bash
# 克隆到 Claude Code skills 目录
git clone https://github.com/YOUR_USERNAME/xiaomimimo-extended.git ~/.claude/skills/xiaomimimo-extended

# 复制配置模板
cp ~/.claude/skills/xiaomimimo-extended/.env.example ~/.claude/skills/xiaomimimo-extended/.env

# 填入你的 API Key
nano ~/.claude/skills/xiaomimimo-extended/.env

# 限制文件权限（保护 Key 安全）
chmod 600 ~/.claude/skills/xiaomimimo-extended/.env
```

## 配置

编辑 `.env` 填入你的 Key：

```bash
# Token Plan（图片/音频/视频 — 走 Credits）
MIMO_API_KEY=tp-your-token-plan-key
MIMO_BASE_URL=https://token-plan-cn.xiaomimimo.com/v1

# 按量付费（联网搜索 — 单独计费）
MIMO_SEARCH_KEY=sk-your-pay-as-you-go-key
MIMO_SEARCH_URL=https://api.xiaomimimo.com/v1
```

> **为什么要两个 Key？** Token Plan 不支持联网搜索插件。联网搜索必须用按量付费的 Key，并且要在插件管理页面手动开通。

## 使用方式

在 Claude Code 中用自然语言调用，或直接执行脚本：

```bash
# 联网搜索
"用 mimo 搜索一下 React 19 的新特性"
bash ~/.claude/skills/xiaomimimo-extended/scripts/mimo-search.sh "React 19 新特性" --force

# 图片理解
"分析这张截图"（附带图片）
bash ~/.claude/skills/xiaomimimo-extended/scripts/mimo-vision.sh "描述图片内容" --image "/path/to/image.png"

# 音频理解
bash ~/.claude/skills/xiaomimimo-extended/scripts/mimo-audio.sh "总结会议要点" --file "/path/to/meeting.mp3"

# 视频理解
bash ~/.claude/skills/xiaomimimo-extended/scripts/mimo-audio.sh "提取操作步骤" --file "/path/to/tutorial.mp4"
```

### 脚本参数

**mimo-search.sh（联网搜索）**
- `--max-keyword N` — 最大并发关键词数（默认 3，范围 1-50）
- `--force` — 强制搜索，不让模型跳过
- `--region "国家,地区,城市"` — 指定搜索地区，如 `"China,Hubei,Wuhan"`
- `--model MODEL` — 指定模型（默认 `mimo-v2.5-pro`）

**mimo-vision.sh（图片理解）**
- `--image "URL或本地路径"` — 图片来源（支持 URL 和本地文件，本地文件自动 base64）
- `--base64 "base64字符串"` — 直接传 base64 编码的图片
- `--model MODEL` — 指定模型（默认 `mimo-v2.5`）

**mimo-audio.sh（音频/视频理解）**
- `--file "URL或本地路径"` — 文件来源（自动根据扩展名判断音频/视频）
- `--type audio|video` — 强制指定类型
- `--model MODEL` — 指定模型（默认 `mimo-v2.5`）
- `--fps N` — 视频抽帧率（默认 2，仅视频有效）

## 支持的模型（Token Plan）

| 模型 | 能力 |
|------|------|
| `mimo-v2.5-pro` | 文本生成、深度思考、函数调用、联网搜索 |
| `mimo-v2.5` | 全模态（文本/图片/音频/视频）、深度思考 |
| `mimo-v2-pro` | 文本生成、函数调用 |
| `mimo-v2-omni` | 全模态理解 |
| `mimo-v2.5-tts` | 语音合成（限时免费） |

## 安全说明

- API Key 存储在 `.env` 文件中，权限设为 `600`（仅所有者可读写）
- `.env` 已被 `.gitignore` 排除，不会被提交到 Git
- 切勿将 `.env` 文件提交到公开仓库

## License

MIT
