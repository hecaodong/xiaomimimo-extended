#!/bin/bash
# MiMo Vision - Image understanding via MiMo API.
#
# Usage: mimo-vision.sh "question" --image "URL or /path/to/file" [options]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=_lib.sh
source "$SCRIPT_DIR/_lib.sh"

usage() {
  cat <<EOF
Usage: mimo-vision.sh "question" --image "URL_or_path" [options]
       mimo-vision.sh "question" --base64 "b64string" [--mime image/jpeg] [options]

可重复使用 --image 传入多张图。

Options:
  --image PATH_OR_URL    图片来源(可重复;本地文件自动 base64;支持 URL)
  --base64 STRING        直接传 base64 字符串(默认 mime image/png)
  --mime TYPE            搭配 --base64 使用,如 image/jpeg
  --model MODEL          模型(默认 mimo-v2.5,可选 mimo-v2-omni)
  --temperature T        采样温度(0-1.5,默认 0.3,适合 OCR/抠字)
  --max-tokens N         最大输出 token(默认 4096)
  --thinking on|off      是否启用深度思考(默认 off)
  --stream               流式输出
  --json                 输出原始 JSON
  --quiet                不打印 Usage 段
  -h, --help             显示帮助

支持格式: JPEG / PNG / GIF / WebP / BMP
单图 URL ≤ 50MB,base64 编码后 ≤ 50MB。
EOF
}

if [[ $# -eq 0 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage; exit 0
fi

QUESTION="$1"; shift

declare -a IMAGE_PARTS=()
MODEL="mimo-v2.5"
TEMPERATURE=0.3
MAX_TOKENS=4096
THINKING="disabled"
STREAM=false
OUT_JSON=false
QUIET=false
DEFAULT_MIME="image/png"

push_image_url() {
  local url="$1"
  IMAGE_PARTS+=("$(jq -n --arg u "$url" '{type:"image_url", image_url:{url:$u}}')")
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image)
      INPUT="$2"
      if [[ "$INPUT" =~ ^https?:// ]]; then
        push_image_url "$INPUT"
      elif [[ -f "$INPUT" ]]; then
        warn_if_large "$INPUT" 50
        B64=$(base64_file "$INPUT")
        MIME=$(detect_mime "$INPUT")
        push_image_url "data:$MIME;base64,$B64"
      else
        echo "Error: 文件不存在: $INPUT" >&2; exit 1
      fi
      shift 2 ;;
    --base64)
      push_image_url "data:$DEFAULT_MIME;base64,$2"
      shift 2 ;;
    --mime) DEFAULT_MIME="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --temperature) TEMPERATURE="$2"; require_float_range "$TEMPERATURE" "--temperature" 0 1.5; shift 2 ;;
    --max-tokens)  MAX_TOKENS="$2"; require_int "$MAX_TOKENS" "--max-tokens" 1 131072; shift 2 ;;
    --thinking)
      case "$2" in on|enabled|true) THINKING="enabled" ;; off|disabled|false) THINKING="disabled" ;;
        *) echo "Error: --thinking 取值 on|off" >&2; exit 2 ;; esac
      shift 2 ;;
    --stream) STREAM=true; shift ;;
    --json)   OUT_JSON=true; shift ;;
    --quiet)  QUIET=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) unknown_arg "$1" ;;
  esac
done

if [[ ${#IMAGE_PARTS[@]} -eq 0 ]]; then
  echo "Error: 至少需要一张图。使用 --image \"URL或路径\" 或 --base64" >&2; exit 2
fi

load_env

# 拼接 content 数组: [image1, image2, ..., {type:"text", text:question}]
CONTENT_JSON=$(printf '%s\n' "${IMAGE_PARTS[@]}" | jq -s --arg q "$QUESTION" '. + [{type:"text", text:$q}]')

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
    "Tokens: \(.usage.total_tokens // 0) (prompt: \(.usage.prompt_tokens // 0), completion: \(.usage.completion_tokens // 0), image: \(.usage.prompt_tokens_details.image_tokens // 0))"
  '
fi
