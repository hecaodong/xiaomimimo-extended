#!/bin/bash
# xiaomimimo-extended 一键安装脚本
# 用法:
#   bash install.sh             # 安装到 ~/.claude/skills/xiaomimimo-extended
#   bash install.sh /custom/dir # 安装到自定义路径

set -euo pipefail

DEFAULT_DIR="$HOME/.claude/skills/xiaomimimo-extended"
TARGET_DIR="${1:-$DEFAULT_DIR}"

SOURCE_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==> 检查依赖"
for cmd in curl jq base64; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "  缺少 $cmd"
    case "$(uname)" in
      Darwin) echo "  brew install $cmd" ;;
      Linux)  echo "  sudo apt install -y $cmd  (或 yum/pacman/...)" ;;
    esac
    exit 1
  fi
done
echo "  curl jq base64 都在 ✓"

echo "==> 安装到: $TARGET_DIR"
mkdir -p "$TARGET_DIR"
# 只拷贝 skill 运行需要的文件(复盘类 md 不在本目录,放在仓库上一层)
cp -R "$SOURCE_DIR"/{scripts,README.md,skill.md,LICENSE,.env.example,.gitignore} "$TARGET_DIR/" 2>/dev/null || true
chmod 755 "$TARGET_DIR"/scripts/*.sh

if [[ ! -f "$TARGET_DIR/.env" ]]; then
  cp "$TARGET_DIR/.env.example" "$TARGET_DIR/.env"
  chmod 600 "$TARGET_DIR/.env"
  echo ""
  echo "==> 已生成 $TARGET_DIR/.env (权限 600)"
  echo "    请编辑该文件填入你的 MiMo API Key:"
  echo "      \$EDITOR \"$TARGET_DIR/.env\""
  echo ""
  echo "    需要两个 Key:"
  echo "      MIMO_API_KEY    — Token Plan key (tp-xxx),用于图片/音视频"
  echo "      MIMO_SEARCH_KEY — 按量付费 key (sk-xxx),用于联网搜索"
else
  echo "==> 检测到已存在 .env,保留原配置"
  chmod 600 "$TARGET_DIR/.env"
fi

echo ""
echo "==> 完成。在 Claude Code 中可直接使用,或手动调用:"
echo "    bash \"$TARGET_DIR/scripts/mimo-search.sh\" --help"
