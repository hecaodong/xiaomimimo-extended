#!/bin/bash
# MiMo TTS - Text-to-Speech via MiMo API.
# 当前限时免费,共用 /v1/chat/completions endpoint。
#
# Usage: mimo-tts.sh "text" --out output.mp3 [options]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=_lib.sh
source "$SCRIPT_DIR/_lib.sh"

usage() {
  cat <<EOF
Usage: mimo-tts.sh "text to speak" --out output.{mp3|wav|pcm} [options]

Options:
  --out PATH             输出音频文件(必填,扩展名决定格式)
  --voice VOICE          内置音色(默认 mimo_default)
                          中文: mimo_default 冰糖 茉莉 苏打 白桦
                          英文: Mia Chloe Milo Dean
  --voice-clone FILE     使用本地音频(mp3/wav, ≤10MB)做音色克隆样本
                          (启用后忽略 --voice;模型自动切到 voiceclone)
  --voice-design DESC    用文字描述生成音色(模型自动切到 voicedesign)
  --model MODEL          覆盖默认模型(默认按上述自动选择)
  --format FMT           强制输出格式 wav|mp3|pcm|pcm16(默认按 --out 后缀)
  --temperature T        采样温度(0-1.5,默认 0.6)
  --max-tokens N         最大输出 token(默认 8192,TTS 上限 8192)
  --json                 不写音频,只把原始 JSON 打到 stdout(调试用)
  --quiet                不打印 Usage 段
  -h, --help             显示帮助
EOF
}

if [[ $# -eq 0 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage; exit 0
fi

TEXT="$1"; shift

OUT_PATH=""
VOICE="mimo_default"
VOICE_CLONE_FILE=""
VOICE_DESIGN_DESC=""
MODEL=""
FORMAT=""
TEMPERATURE=0.6
MAX_TOKENS=8192
OUT_JSON=false
QUIET=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT_PATH="$2"; shift 2 ;;
    --voice) VOICE="$2"; shift 2 ;;
    --voice-clone) VOICE_CLONE_FILE="$2"; shift 2 ;;
    --voice-design) VOICE_DESIGN_DESC="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --format) FORMAT="$2"; shift 2 ;;
    --temperature) TEMPERATURE="$2"; require_float_range "$TEMPERATURE" "--temperature" 0 1.5; shift 2 ;;
    --max-tokens)  MAX_TOKENS="$2"; require_int "$MAX_TOKENS" "--max-tokens" 1 8192; shift 2 ;;
    --json)  OUT_JSON=true; shift ;;
    --quiet) QUIET=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) unknown_arg "$1" ;;
  esac
done

if [[ "$OUT_JSON" == "false" && -z "$OUT_PATH" ]]; then
  echo "Error: 必须传 --out 输出路径(或用 --json 仅查看响应)" >&2; exit 2
fi

# 推断格式
if [[ -z "$FORMAT" && -n "$OUT_PATH" ]]; then
  case "${OUT_PATH##*.}" in
    mp3) FORMAT="mp3" ;;
    wav) FORMAT="wav" ;;
    pcm) FORMAT="pcm" ;;
    *)   FORMAT="wav" ;;
  esac
fi
[[ -z "$FORMAT" ]] && FORMAT="wav"

case "$FORMAT" in wav|mp3|pcm|pcm16) ;;
  *) echo "Error: --format 取值 wav|mp3|pcm|pcm16" >&2; exit 2 ;;
esac

# 决定模型与音色配置
declare -a MESSAGES=()
VOICE_JSON=""

if [[ -n "$VOICE_CLONE_FILE" ]]; then
  [[ -z "$MODEL" ]] && MODEL="mimo-v2.5-tts-voiceclone"
  [[ ! -f "$VOICE_CLONE_FILE" ]] && { echo "Error: 克隆样本文件不存在: $VOICE_CLONE_FILE" >&2; exit 1; }
  warn_if_large "$VOICE_CLONE_FILE" 10
  CLONE_B64=$(base64_file "$VOICE_CLONE_FILE")
  VOICE_JSON=$(jq -n --arg v "$CLONE_B64" '{voice:$v}')
  MESSAGES+=("$(jq -n --arg t "$TEXT" '{role:"assistant", content:$t}')")
elif [[ -n "$VOICE_DESIGN_DESC" ]]; then
  [[ -z "$MODEL" ]] && MODEL="mimo-v2.5-tts-voicedesign"
  VOICE_JSON='{}'
  MESSAGES+=("$(jq -n --arg d "$VOICE_DESIGN_DESC" '{role:"user", content:$d}')")
  MESSAGES+=("$(jq -n --arg t "$TEXT" '{role:"assistant", content:$t}')")
else
  [[ -z "$MODEL" ]] && MODEL="mimo-v2.5-tts"
  VOICE_JSON=$(jq -n --arg v "$VOICE" '{voice:$v}')
  MESSAGES+=("$(jq -n --arg t "$TEXT" '{role:"assistant", content:$t}')")
fi

# audio.format + audio.voice
AUDIO_JSON=$(echo "$VOICE_JSON" | jq --arg f "$FORMAT" '. + {format:$f}')

load_env

MESSAGES_JSON=$(printf '%s\n' "${MESSAGES[@]}" | jq -s .)

BODY_FILE=$(mktemp)
trap 'rm -f "$BODY_FILE"' EXIT

jq -n \
  --arg model "$MODEL" \
  --argjson messages "$MESSAGES_JSON" \
  --argjson audio "$AUDIO_JSON" \
  --argjson temp "$TEMPERATURE" \
  --argjson maxtok "$MAX_TOKENS" \
  '{
    model: $model,
    messages: $messages,
    audio: $audio,
    modalities: ["text", "audio"],
    max_completion_tokens: $maxtok,
    temperature: $temp,
    stream: false
  }' > "$BODY_FILE"

RESPONSE=$(call_mimo_api "$MIMO_BASE_URL" "$MIMO_API_KEY" "$BODY_FILE" false)

# DRY-RUN 时 RESPONSE 为空,直接退出
[[ "${MIMO_DRY_RUN:-0}" == "1" ]] && exit 0

if [[ "$OUT_JSON" == "true" ]]; then
  echo "$RESPONSE" | jq .
  exit 0
fi

# 提取 base64 音频并落盘
AUDIO_B64=$(echo "$RESPONSE" | jq -r '.choices[0].message.audio.data // empty')
if [[ -z "$AUDIO_B64" ]]; then
  echo "Error: 响应中未找到 audio.data 字段。" >&2
  echo "$RESPONSE" | jq . >&2
  exit 1
fi

# 跨平台 base64 解码
if base64 --help 2>&1 | grep -q -- '-D'; then
  # macOS: -D 解码
  echo -n "$AUDIO_B64" | base64 -D > "$OUT_PATH"
else
  # Linux: -d
  echo -n "$AUDIO_B64" | base64 -d > "$OUT_PATH"
fi

echo "音频已保存: $OUT_PATH ($(stat -f%z "$OUT_PATH" 2>/dev/null || stat -c%s "$OUT_PATH") bytes, format=$FORMAT)"

if [[ "$QUIET" == "false" ]]; then
  echo "$RESPONSE" | jq -r '
    "\n--- Usage ---",
    "Model: \(.model // "?")",
    "Tokens: \(.usage.total_tokens // 0) (prompt: \(.usage.prompt_tokens // 0), completion: \(.usage.completion_tokens // 0))"
  '
fi
