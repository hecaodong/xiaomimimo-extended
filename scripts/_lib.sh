#!/bin/bash
# Shared helpers for xiaomimimo-extended scripts.
# Source this file from any mimo-*.sh script:
#   source "$(cd "$(dirname "$0")" && pwd)/_lib.sh"

# ---------- 依赖检查 ----------
require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: 缺少依赖 '$cmd',请先安装。" >&2
    case "$cmd" in
      jq)     echo "  macOS: brew install jq    Linux: apt install jq" >&2 ;;
      curl)   echo "  curl 是基础工具,请用包管理器安装" >&2 ;;
      base64) echo "  base64 通常随系统自带,如缺失请安装 coreutils" >&2 ;;
    esac
    exit 127
  fi
}

require_cmd curl
require_cmd jq

# ---------- .env 加载与校验 ----------
# 用法: load_env [--need-search]
load_env() {
  local need_search=false
  [[ "${1:-}" == "--need-search" ]] && need_search=true

  local env_file
  env_file="$(cd "$(dirname "${BASH_SOURCE[1]}")/.." && pwd)/.env"

  if [[ ! -f "$env_file" ]]; then
    echo "Error: 找不到配置文件 $env_file" >&2
    echo "请运行: cp $(dirname "$env_file")/.env.example $env_file 后填入你的 Key" >&2
    exit 1
  fi

  if [[ "$(uname)" != "Linux" ]]; then
    local perm
    perm=$(stat -f "%Lp" "$env_file" 2>/dev/null || echo "")
    if [[ -n "$perm" && "$perm" != "600" ]]; then
      echo "Warning: $env_file 权限是 $perm,建议 chmod 600 保护 API Key" >&2
    fi
  fi

  # shellcheck disable=SC1090
  set -a; source "$env_file"; set +a

  if [[ -z "${MIMO_API_KEY:-}" || "$MIMO_API_KEY" == tp-your-* || "$MIMO_API_KEY" == sk-your-* ]]; then
    echo "Error: .env 中 MIMO_API_KEY 未配置或仍是占位符" >&2
    exit 1
  fi
  if [[ -z "${MIMO_BASE_URL:-}" ]]; then
    echo "Error: .env 中 MIMO_BASE_URL 未配置" >&2
    exit 1
  fi

  if [[ "$need_search" == "true" ]]; then
    SEARCH_KEY="${MIMO_SEARCH_KEY:-}"
    SEARCH_URL="${MIMO_SEARCH_URL:-https://api.xiaomimimo.com/v1}"

    if [[ -z "$SEARCH_KEY" || "$SEARCH_KEY" == sk-your-* ]]; then
      echo "Error: 联网搜索需要按量付费 Key (sk-xxx)。" >&2
      echo "Token Plan key (tp-xxx) 不支持 web_search 插件,请到" >&2
      echo "  https://platform.xiaomimimo.com/#/console/api-keys" >&2
      echo "申请按量付费 Key,并在插件管理页面开通 Web Search,然后填入 .env 的 MIMO_SEARCH_KEY。" >&2
      exit 1
    fi
    if [[ "$SEARCH_KEY" == tp-* ]]; then
      echo "Error: MIMO_SEARCH_KEY 看起来是 Token Plan key (tp-xxx)。" >&2
      echo "Token Plan 不支持 web_search 插件,请改用按量付费 key (sk-xxx)。" >&2
      exit 1
    fi
    export SEARCH_KEY SEARCH_URL
  fi

  export MIMO_API_KEY MIMO_BASE_URL
}

# ---------- 跨平台 base64 ----------
base64_file() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    echo "Error: 文件不存在: $file" >&2
    return 1
  fi
  base64 < "$file" | tr -d '\n'
}

# ---------- MIME 嗅探 ----------
detect_mime() {
  local file="$1"
  file -b --mime-type "$file" 2>/dev/null || echo "application/octet-stream"
}

# ---------- 文件大小提醒 ----------
warn_if_large() {
  local file="$1" max_mb="$2"
  local size_bytes
  size_bytes=$(stat -f%z "$file" 2>/dev/null || stat -c%s "$file" 2>/dev/null || echo 0)
  local size_mb=$((size_bytes / 1024 / 1024))
  if (( size_mb > max_mb )); then
    echo "Warning: 文件 ${size_mb}MB 超过 ${max_mb}MB 限制,API 可能拒绝。建议改用公网 URL 传入。" >&2
  fi
}

# ---------- 整数校验 ----------
require_int() {
  local val="$1" name="$2" min="${3:-}" max="${4:-}"
  if ! [[ "$val" =~ ^-?[0-9]+$ ]]; then
    echo "Error: $name 必须是整数,得到 '$val'" >&2; exit 2
  fi
  if [[ -n "$min" ]] && (( val < min )); then
    echo "Error: $name 不能小于 $min,得到 $val" >&2; exit 2
  fi
  if [[ -n "$max" ]] && (( val > max )); then
    echo "Error: $name 不能大于 $max,得到 $val" >&2; exit 2
  fi
}

require_float_range() {
  local val="$1" name="$2" min="$3" max="$4"
  if ! [[ "$val" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: $name 必须是数字,得到 '$val'" >&2; exit 2
  fi
  awk -v v="$val" -v lo="$min" -v hi="$max" -v n="$name" '
    BEGIN { if (v+0 < lo+0 || v+0 > hi+0) { printf "Error: %s 必须在 [%s, %s] 范围内,得到 %s\n", n, lo, hi, v > "/dev/stderr"; exit 2 } }
  ' || exit 2
}

# ---------- API 调用 + 错误处理 ----------
# call_mimo_api <url> <key> <body_file> [stream]
call_mimo_api() {
  local url="$1" key="$2" body_file="$3" stream="${4:-false}"
  local timeout="${MIMO_TIMEOUT:-180}"

  # 调试模式: 打印请求体后退出, 不实际发请求
  if [[ "${MIMO_DRY_RUN:-0}" == "1" ]]; then
    echo "=== DRY RUN ===" >&2
    echo "URL:    $url/chat/completions" >&2
    echo "Header: api-key: ${key:0:8}...(${#key} chars)" >&2
    echo "Body:" >&2
    jq . "$body_file" >&2
    return 0
  fi

  if [[ "$stream" == "true" ]]; then
    curl -sS -N --max-time "$timeout" "$url/chat/completions" \
      -H "api-key: $key" \
      -H "Content-Type: application/json" \
      --data-binary "@$body_file"
    return $?
  fi

  local response_file http_code
  response_file=$(mktemp)
  # 不要用 `|| echo "000"`,curl 的 `-w` 自己会写 "000",会造成双写
  http_code=$(curl -sS --max-time "$timeout" -o "$response_file" -w "%{http_code}" \
    "$url/chat/completions" \
    -H "api-key: $key" \
    -H "Content-Type: application/json" \
    --data-binary "@$body_file" 2>/dev/null) || true
  if [[ -z "$http_code" || ! "$http_code" =~ ^[0-9]{3}$ ]]; then
    http_code="000"
  fi

  local response
  response=$(cat "$response_file")
  rm -f "$response_file"

  case "$http_code" in
    2*) ;;
    401) echo "Error [401]: 认证失败。检查 MIMO_API_KEY 是否正确,以及 Token Plan/按量付费 key 是否用对了 endpoint。" >&2; exit 1 ;;
    402) echo "Error [402]: 余额不足或套餐 token 已耗尽。" >&2; exit 1 ;;
    403) echo "Error [403]: 拒绝访问(地区/风控限制)。" >&2; exit 1 ;;
    421) echo "Error [421]: 内容审核拦截。" >&2; exit 1 ;;
    429) echo "Error [429]: 请求过频或额度耗尽,请稍后重试。" >&2; exit 1 ;;
    400)
      local msg
      msg=$(echo "$response" | jq -r '.error.message // .message // empty' 2>/dev/null)
      echo "Error [400]: ${msg:-请求格式错误。检查模型名、文件大小、字段格式。}" >&2
      exit 1
      ;;
    5*)
      echo "Error [$http_code]: 服务端错误,稍后重试。" >&2
      [[ -n "$response" ]] && echo "$response" >&2
      exit 1
      ;;
    000)
      echo "Error: 网络/超时错误(${timeout}s)。可设置 MIMO_TIMEOUT=300 加大超时。" >&2
      exit 1
      ;;
    *)
      echo "Error [$http_code]: 未知错误。" >&2
      [[ -n "$response" ]] && echo "$response" >&2
      exit 1
      ;;
  esac

  if echo "$response" | jq -e '.error' >/dev/null 2>&1; then
    local msg
    msg=$(echo "$response" | jq -r '.error.message // .error // empty')
    echo "Error: ${msg:-API 返回了错误对象}" >&2
    exit 1
  fi

  printf '%s' "$response"
}

unknown_arg() {
  echo "Error: 未知参数 '$1'。使用 --help 查看用法。" >&2
  exit 2
}
