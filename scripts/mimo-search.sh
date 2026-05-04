#!/bin/bash
# MiMo Web Search - Search the internet using MiMo's web_search plugin.
# Requires pay-as-you-go key (sk-xxx). Token Plan key is NOT supported.
#
# Usage: mimo-search.sh "query" [options]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=_lib.sh
source "$SCRIPT_DIR/_lib.sh"

usage() {
  cat <<EOF
Usage: mimo-search.sh "query" [options]

Options:
  --max-keyword N        最大并发关键词数(默认 3,范围 1-50,每个 ¥0.025)
  --limit N              单次返回结果数上限(默认 5,范围 1-50)
  --force                强制搜索,不让模型跳过
  --region "C,R,City"    指定搜索地区,如 "China,Hubei,Wuhan"
  --model MODEL          模型(默认 mimo-v2.5-pro)
  --temperature T        采样温度(0-1.5,默认 1.0)
  --max-tokens N         最大输出 token(默认 2048)
  --stream               流式输出
  --json                 输出原始 JSON(便于脚本消费)
  --quiet                不打印 Usage / Sources 段
  -h, --help             显示帮助

Env:
  MIMO_TIMEOUT           单次请求超时秒数(默认 180)
EOF
}

if [[ $# -eq 0 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage; exit 0
fi

QUERY="$1"; shift

MAX_KEYWORD=3
LIMIT=5
FORCE_SEARCH="false"
MODEL="mimo-v2.5-pro"
USER_LOCATION=""
TEMPERATURE=1.0
MAX_TOKENS=2048
STREAM=false
OUT_JSON=false
QUIET=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --max-keyword) MAX_KEYWORD="$2"; require_int "$MAX_KEYWORD" "--max-keyword" 1 50; shift 2 ;;
    --limit)       LIMIT="$2"; require_int "$LIMIT" "--limit" 1 50; shift 2 ;;
    --force)       FORCE_SEARCH="true"; shift ;;
    --region)      USER_LOCATION="$2"; shift 2 ;;
    --model)       MODEL="$2"; shift 2 ;;
    --temperature) TEMPERATURE="$2"; require_float_range "$TEMPERATURE" "--temperature" 0 1.5; shift 2 ;;
    --max-tokens)  MAX_TOKENS="$2"; require_int "$MAX_TOKENS" "--max-tokens" 1 131072; shift 2 ;;
    --stream)      STREAM=true; shift ;;
    --json)        OUT_JSON=true; shift ;;
    --quiet)       QUIET=true; shift ;;
    -h|--help)     usage; exit 0 ;;
    *)             unknown_arg "$1" ;;
  esac
done

load_env --need-search

# 构造 web_search tool 配置(全部走 jq,杜绝 JSON 拼接漏洞)
if [[ -n "$USER_LOCATION" ]]; then
  IFS=',' read -r LOC_COUNTRY LOC_REGION LOC_CITY <<< "$USER_LOCATION"
  TOOL_JSON=$(jq -n \
    --argjson maxk "$MAX_KEYWORD" \
    --argjson lim "$LIMIT" \
    --arg force "$FORCE_SEARCH" \
    --arg country "${LOC_COUNTRY:-China}" \
    --arg region "${LOC_REGION:-}" \
    --arg city "${LOC_CITY:-}" \
    '{
      type: "web_search",
      max_keyword: $maxk,
      limit: $lim,
      force_search: $force,
      user_location: ({type: "approximate", country: $country}
        + (if $region != "" then {region: $region} else {} end)
        + (if $city   != "" then {city: $city}     else {} end))
    }')
else
  TOOL_JSON=$(jq -n \
    --argjson maxk "$MAX_KEYWORD" \
    --argjson lim "$LIMIT" \
    --arg force "$FORCE_SEARCH" \
    '{type: "web_search", max_keyword: $maxk, limit: $lim, force_search: $force}')
fi

BODY_FILE=$(mktemp)
trap 'rm -f "$BODY_FILE"' EXIT

jq -n \
  --arg model "$MODEL" \
  --arg query "$QUERY" \
  --argjson tool "$TOOL_JSON" \
  --argjson temp "$TEMPERATURE" \
  --argjson maxtok "$MAX_TOKENS" \
  --argjson stream "$STREAM" \
  '{
    model: $model,
    messages: [{role: "user", content: $query}],
    tools: [$tool],
    max_completion_tokens: $maxtok,
    temperature: $temp,
    top_p: 0.95,
    stream: $stream,
    thinking: {type: "disabled"}
  }' > "$BODY_FILE"

if [[ "$STREAM" == "true" ]]; then
  call_mimo_api "$SEARCH_URL" "$SEARCH_KEY" "$BODY_FILE" true
  exit 0
fi

RESPONSE=$(call_mimo_api "$SEARCH_URL" "$SEARCH_KEY" "$BODY_FILE" false)

if [[ "$OUT_JSON" == "true" ]]; then
  echo "$RESPONSE" | jq .
  exit 0
fi

echo "$RESPONSE" | jq -r '.choices[0].message.content // "(no content)"'

if [[ "$QUIET" == "false" ]]; then
  echo "$RESPONSE" | jq -r '
    if (.choices[0].message.annotations // [] | length) > 0 then
      "\n--- Sources ---",
      (.choices[0].message.annotations[] |
        "- [\(.title // "untitled")](\(.url)) — \(.site_name // "unknown") (\(.publish_time // "n/a"))")
    else empty end,
    "\n--- Usage ---",
    "Search calls: \(.usage.web_search_usage.tool_usage // 0), Pages: \(.usage.web_search_usage.page_usage // 0)",
    "Tokens: \(.usage.total_tokens // 0) (prompt: \(.usage.prompt_tokens // 0), completion: \(.usage.completion_tokens // 0))"
  '
fi
