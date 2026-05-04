#!/bin/bash
# MiMo Audio/Video Understanding - Analyze audio or video via MiMo API.
#
# Usage: mimo-audio.sh "question" --file "URL or /path" [options]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=_lib.sh
source "$SCRIPT_DIR/_lib.sh"

usage() {
  cat <<EOF
Usage: mimo-audio.sh "question" --file "URL_or_path" [options]

Options:
  --file PATH_OR_URL     文件来源(必填,支持 URL 与本地文件)
  --type audio|video     强制指定类型(默认按扩展名推断)
  --model MODEL          模型(默认 mimo-v2.5,可选 mimo-v2-omni)
  --temperature T        采样温度(0-1.5,默认 0.3)
  --max-tokens N         最大输出 token(默认 4096)
  --thinking on|off      是否启用深度思考(默认 off)
  --fps N                视频抽帧率(0.1-10.0,默认 2)
  --resolution default|max  视频分辨率(默认 default)
  --mute                 视频静音处理(去 audio token)
  --stream               流式输出
  --json                 输出原始 JSON
  --quiet                不打印 Usage 段
  -h, --help             显示帮助

格式与限制:
  音频 MP3/WAV/FLAC/M4A/OGG, URL ≤ 100MB, base64 ≤ 50MB
  视频 MP4/MOV/AVI/WMV,    URL ≤ 300MB, base64 ≤ 50MB
  本地大文件强烈建议改传公网 URL。
EOF
}

if [[ $# -eq 0 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage; exit 0
fi

QUESTION="$1"; shift

FILE_INPUT=""
FILE_RAW=""
MEDIA_TYPE="auto"
MODEL="mimo-v2.5"
TEMPERATURE=0.3
MAX_TOKENS=4096
THINKING="disabled"
FPS=2
RESOLUTION="default"
MUTE=false
STREAM=false
OUT_JSON=false
QUIET=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --file)
      FILE_RAW="$2"
      if [[ "$FILE_RAW" =~ ^https?:// ]]; then
        FILE_INPUT="$FILE_RAW"
      elif [[ -f "$FILE_RAW" ]]; then
        # 大文件按音/视频上限提示
        case "$FILE_RAW" in
          *.mp4|*.mov|*.avi|*.wmv|*.mkv|*.webm) warn_if_large "$FILE_RAW" 50 ;;
          *) warn_if_large "$FILE_RAW" 50 ;;
        esac
        B64=$(base64_file "$FILE_RAW")
        MIME=$(detect_mime "$FILE_RAW")
        FILE_INPUT="data:$MIME;base64,$B64"
      else
        echo "Error: 文件不存在: $FILE_RAW" >&2; exit 1
      fi
      shift 2 ;;
    --type) MEDIA_TYPE="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --temperature) TEMPERATURE="$2"; require_float_range "$TEMPERATURE" "--temperature" 0 1.5; shift 2 ;;
    --max-tokens)  MAX_TOKENS="$2"; require_int "$MAX_TOKENS" "--max-tokens" 1 131072; shift 2 ;;
    --thinking)
      case "$2" in on|enabled|true) THINKING="enabled" ;; off|disabled|false) THINKING="disabled" ;;
        *) echo "Error: --thinking 取值 on|off" >&2; exit 2 ;; esac
      shift 2 ;;
    --fps) FPS="$2"; require_float_range "$FPS" "--fps" 0.1 10.0; shift 2 ;;
    --resolution)
      case "$2" in default|max) RESOLUTION="$2" ;;
        *) echo "Error: --resolution 取值 default|max" >&2; exit 2 ;; esac
      shift 2 ;;
    --mute)   MUTE=true; shift ;;
    --stream) STREAM=true; shift ;;
    --json)   OUT_JSON=true; shift ;;
    --quiet)  QUIET=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) unknown_arg "$1" ;;
  esac
done

if [[ -z "$FILE_INPUT" ]]; then
  echo "Error: 必须传 --file URL或路径" >&2; exit 2
fi

# 自动推断类型
if [[ "$MEDIA_TYPE" == "auto" ]]; then
  _file_lower=$(echo "$FILE_RAW" | tr '[:upper:]' '[:lower:]')
  case "$_file_lower" in
    *.mp4|*.mov|*.avi|*.wmv|*.mkv|*.webm) MEDIA_TYPE="video" ;;
    *.mp3|*.wav|*.flac|*.m4a|*.ogg|*.aac) MEDIA_TYPE="audio" ;;
    *)
      if [[ "$FILE_RAW" =~ ^https?:// ]]; then
        echo "Warning: 无法从 URL 推断类型,默认按 audio 处理。可用 --type 强制指定。" >&2
      fi
      MEDIA_TYPE="audio"
      ;;
  esac
fi

case "$MEDIA_TYPE" in
  audio)
    MEDIA_JSON=$(jq -n --arg d "$FILE_INPUT" '{type:"input_audio", input_audio:{data:$d}}')
    ;;
  video)
    MEDIA_JSON=$(jq -n --arg u "$FILE_INPUT" --argjson fps "$FPS" --arg res "$RESOLUTION" --argjson mute "$MUTE" '
      {type:"video_url", video_url:{url:$u}, fps:$fps, media_resolution:$res}
      + (if $mute then {mute:true} else {} end)
    ')
    ;;
  *) echo "Error: --type 取值 audio|video" >&2; exit 2 ;;
esac

load_env

CONTENT_JSON=$(jq -n --argjson m "$MEDIA_JSON" --arg q "$QUESTION" '[$m, {type:"text", text:$q}]')

BODY_FILE=$(mktemp)
trap 'rm -f "$BODY_FILE"' EXIT

jq -n \
  --arg model "$MODEL" \
  --argjson content "$CONTENT_JSON" \
  --argjson temp "$TEMPERATURE" \
  --argjson maxtok "$MAX_TOKENS" \
  --arg thinking "$THINKING" \
  --argjson stream "$STREAM" \
  '{
    model: $model,
    messages: [{role: "user", content: $content}],
    max_completion_tokens: $maxtok,
    temperature: $temp,
    top_p: 0.95,
    stream: $stream,
    thinking: {type: $thinking}
  }' > "$BODY_FILE"

# 视频默认 timeout 加大
export MIMO_TIMEOUT="${MIMO_TIMEOUT:-300}"

if [[ "$STREAM" == "true" ]]; then
  call_mimo_api "$MIMO_BASE_URL" "$MIMO_API_KEY" "$BODY_FILE" true
  exit 0
fi

RESPONSE=$(call_mimo_api "$MIMO_BASE_URL" "$MIMO_API_KEY" "$BODY_FILE" false)

if [[ "$OUT_JSON" == "true" ]]; then
  echo "$RESPONSE" | jq .
  exit 0
fi

echo "$RESPONSE" | jq -r '.choices[0].message.content // .choices[0].message.reasoning_content // "(no content)"'

if [[ "$QUIET" == "false" ]]; then
  echo "$RESPONSE" | jq -r '
    "\n--- Usage ---",
    "Tokens: \(.usage.total_tokens // 0) (prompt: \(.usage.prompt_tokens // 0), completion: \(.usage.completion_tokens // 0))",
    "Audio tokens: \(.usage.prompt_tokens_details.audio_tokens // 0)",
    "Video tokens: \(.usage.prompt_tokens_details.video_tokens // 0)"
  '
fi
