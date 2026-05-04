#!/bin/bash
# xiaomimimo-extended 冒烟测试
# 只做 DRY_RUN + 参数校验，不调真实 API。
# 用法: bash test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export MIMO_DRY_RUN=1

PASS=0
FAIL=0

pass() { ((PASS++)); echo "  PASS: $1"; }
fail() { ((FAIL++)); echo "  FAIL: $1"; }

# 模拟 .env（不需要真实 key，DRY_RUN 不发请求）
export MIMO_API_KEY="tp-test123456789012345678901234567890"
export MIMO_BASE_URL="https://token-plan-cn.xiaomimimo.com/v1"
export MIMO_SEARCH_KEY="sk-test123456789012345678901234567890"
export MIMO_SEARCH_URL="https://api.xiaomimimo.com/v1"

# 创建临时 skill 目录结构供 _lib.sh 定位 .env
TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

SKILL_TMP="$TMPDIR/skill"
mkdir -p "$SKILL_TMP/scripts"
cp "$SCRIPT_DIR/scripts/"*.sh "$SKILL_TMP/scripts/"

# .env 放在 skill 根目录（load_env 按脚本上级目录找 .env）
cat > "$SKILL_TMP/.env" <<EOF
MIMO_API_KEY=$MIMO_API_KEY
MIMO_BASE_URL=$MIMO_BASE_URL
MIMO_SEARCH_KEY=$MIMO_SEARCH_KEY
MIMO_SEARCH_URL=$MIMO_SEARCH_URL
EOF
chmod 600 "$SKILL_TMP/.env"

echo "=== xiaomimimo-extended 冒烟测试 ==="
echo ""

# ---------- 1. --help ----------
echo "[1/4] --help 测试"
for script in mimo-search mimo-vision mimo-audio mimo-tts; do
  if bash "$SKILL_TMP/scripts/$script.sh" --help >/dev/null 2>&1; then
    pass "$script --help"
  else
    fail "$script --help"
  fi
done
echo ""

# ---------- 2. DRY_RUN 正向测试 ----------
echo "[2/4] DRY_RUN 正向测试"

# search: 基本搜索
if bash "$SKILL_TMP/scripts/mimo-search.sh" "测试" --max-keyword 1 --force --quiet >/dev/null 2>&1; then
  pass "search: 基本搜索"
else
  fail "search: 基本搜索"
fi

# search: 带 region
if bash "$SKILL_TMP/scripts/mimo-search.sh" "天气" --region "China,Hubei,Wuhan" --quiet >/dev/null 2>&1; then
  pass "search: --region"
else
  fail "search: --region"
fi

# vision: 单图 URL
if bash "$SKILL_TMP/scripts/mimo-vision.sh" "描述" --image "https://example.com/test.png" --quiet >/dev/null 2>&1; then
  pass "vision: 单图 URL"
else
  fail "vision: 单图 URL"
fi

# vision: 多图
if bash "$SKILL_TMP/scripts/mimo-vision.sh" "对比" --image "https://example.com/a.png" --image "https://example.com/b.png" --quiet >/dev/null 2>&1; then
  pass "vision: 多图"
else
  fail "vision: 多图"
fi

# vision: --thinking on
if bash "$SKILL_TMP/scripts/mimo-vision.sh" "分析" --image "https://example.com/x.png" --thinking on --quiet >/dev/null 2>&1; then
  pass "vision: --thinking on"
else
  fail "vision: --thinking on"
fi

# audio: 音频
if bash "$SKILL_TMP/scripts/mimo-audio.sh" "总结" --file "https://example.com/test.mp3" --quiet >/dev/null 2>&1; then
  pass "audio: 音频 URL"
else
  fail "audio: 音频 URL"
fi

# audio: 视频 + fps + mute
if bash "$SKILL_TMP/scripts/mimo-audio.sh" "描述" --file "https://example.com/test.mp4" --fps 1 --mute --quiet >/dev/null 2>&1; then
  pass "audio: 视频 --fps --mute"
else
  fail "audio: 视频 --fps --mute"
fi

# tts: 内置音色
if bash "$SKILL_TMP/scripts/mimo-tts.sh" "你好" --out /dev/null --voice 苏打 --quiet >/dev/null 2>&1; then
  pass "tts: 内置音色"
else
  fail "tts: 内置音色"
fi

# tts: voice-design
if bash "$SKILL_TMP/scripts/mimo-tts.sh" "你好" --out /dev/null --voice-design "温暖男声" --quiet >/dev/null 2>&1; then
  pass "tts: voice-design"
else
  fail "tts: voice-design"
fi
echo ""

# ---------- 3. 参数校验测试 ----------
echo "[3/4] 参数校验（应报错）"

# search: max-keyword 超范围
if bash "$SKILL_TMP/scripts/mimo-search.sh" "test" --max-keyword 999 --quiet 2>/dev/null; then
  fail "search: --max-keyword 999 应报错"
else
  pass "search: --max-keyword 999 拒绝"
fi

# search: max-keyword 非数字
if bash "$SKILL_TMP/scripts/mimo-search.sh" "test" --max-keyword abc --quiet 2>/dev/null; then
  fail "search: --max-keyword abc 应报错"
else
  pass "search: --max-keyword abc 拒绝"
fi

# vision: 无图片
if bash "$SKILL_TMP/scripts/mimo-vision.sh" "描述" --quiet 2>/dev/null; then
  fail "vision: 无 --image 应报错"
else
  pass "vision: 无 --image 拒绝"
fi

# audio: 无文件
if bash "$SKILL_TMP/scripts/mimo-audio.sh" "总结" --quiet 2>/dev/null; then
  fail "audio: 无 --file 应报错"
else
  pass "audio: 无 --file 拒绝"
fi

# tts: 无 --out
if bash "$SKILL_TMP/scripts/mimo-tts.sh" "你好" --quiet 2>/dev/null; then
  fail "tts: 无 --out 应报错"
else
  pass "tts: 无 --out 拒绝"
fi

# 未知参数
if bash "$SKILL_TMP/scripts/mimo-search.sh" "test" --foo 2>/dev/null; then
  fail "search: --foo 应报错"
else
  pass "search: --foo 拒绝"
fi
echo ""

# ---------- 4. .env 错误处理测试 ----------
echo "[4/4] .env 错误处理"

# .env 缺失
NOENV_TMP=$(mktemp -d)
mkdir -p "$NOENV_TMP/scripts"
cp "$SCRIPT_DIR/scripts/"*.sh "$NOENV_TMP/scripts/"
if bash "$NOENV_TMP/scripts/mimo-search.sh" "test" --quiet 2>/dev/null; then
  fail "缺失 .env 应报错"
else
  pass "缺失 .env 拒绝"
fi
rm -rf "$NOENV_TMP"

# .env 占位符
BADENV_TMP=$(mktemp -d)
mkdir -p "$BADENV_TMP/scripts"
cp "$SCRIPT_DIR/scripts/"*.sh "$BADENV_TMP/scripts/"
cat > "$BADENV_TMP/.env" <<EOF
MIMO_API_KEY=tp-your-token-plan-key
MIMO_BASE_URL=https://token-plan-cn.xiaomimimo.com/v1
MIMO_SEARCH_KEY=sk-your-pay-as-you-go-key
MIMO_SEARCH_URL=https://api.xiaomimimo.com/v1
EOF
chmod 600 "$BADENV_TMP/.env"
if bash "$BADENV_TMP/scripts/mimo-search.sh" "test" --quiet 2>/dev/null; then
  fail "占位符 .env 应报错"
else
  pass "占位符 .env 拒绝"
fi
rm -rf "$BADENV_TMP"

# SEARCH_KEY 是 tp- 开头
TPSEARCH_TMP=$(mktemp -d)
mkdir -p "$TPSEARCH_TMP/scripts"
cp "$SCRIPT_DIR/scripts/"*.sh "$TPSEARCH_TMP/scripts/"
cat > "$TPSEARCH_TMP/.env" <<EOF
MIMO_API_KEY=tp-c0okn1gmcx8jzlq35wng77pysp77b9pm4cpunqn1njlrkzqe
MIMO_BASE_URL=https://token-plan-cn.xiaomimimo.com/v1
MIMO_SEARCH_KEY=tp-c0okn1gmcx8jzlq35wng77pysp77b9pm4cpunqn1njlrkzqe
MIMO_SEARCH_URL=https://api.xiaomimimo.com/v1
EOF
chmod 600 "$TPSEARCH_TMP/.env"
if bash "$TPSEARCH_TMP/scripts/mimo-search.sh" "test" --quiet 2>/dev/null; then
  fail "tp- 作为 SEARCH_KEY 应报错"
else
  pass "tp- 作为 SEARCH_KEY 拒绝"
fi
rm -rf "$TPSEARCH_TMP"

echo ""
echo "=== 结果: $PASS passed, $FAIL failed ==="
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
