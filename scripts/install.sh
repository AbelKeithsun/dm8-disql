#!/usr/bin/env bash
# install.sh —— 把 dm.sh 软链到 PATH（默认 ~/.local/bin，命令名 dm-disql）
#
#   scripts/install.sh                    # ~/.local/bin/dm-disql
#   scripts/install.sh /usr/local/bin     # 指定目录
#   scripts/install.sh ~/.local/bin dm    # 指定目录 + 命令名
#
# 只建符号链接，不复制文件：仓库里改了 dm.sh，PATH 上的命令立即生效。
set -euo pipefail

src="${BASH_SOURCE[0]}"
while [ -L "$src" ]; do
  t="$(readlink "$src")"
  case "$t" in /*) src="$t" ;; *) src="$(cd "$(dirname "$src")" && pwd)/$t" ;; esac
done
SCRIPTS="$(cd "$(dirname "$src")" && pwd)"
TARGET="${1:-$HOME/.local/bin}"
NAME="${2:-dm-disql}"
LINK="$TARGET/$NAME"

[ -f "$SCRIPTS/dm.sh" ] || { echo "install.sh: 缺少 $SCRIPTS/dm.sh" >&2; exit 2; }

mkdir -p "$TARGET"
chmod +x "$SCRIPTS/dm.sh"
ln -sfn "$SCRIPTS/dm.sh" "$LINK"
echo "已安装：$LINK → $SCRIPTS/dm.sh"

case ":$PATH:" in
  *":$TARGET:"*) echo "提示：$TARGET 已在 PATH 中，直接运行 $NAME -h" ;;
  *) echo "⚠️  $TARGET 不在 PATH 中，请把下面这行加进 ~/.zshrc / ~/.bashrc："
     echo "    export PATH=\"$TARGET:\$PATH\"" ;;
esac

if command -v disql >/dev/null 2>&1 || [ -x /opt/dmdbms/bin/disql ] || [ -x "$HOME/dmdbms/bin/disql" ]; then
  echo "提示：本机已检测到 disql，可直接连库。"
else
  cat <<'EOF'
提示：本机没有检测到 disql（macOS 官方不提供）。两种用法：
  1) 容器模式：export DM_CONTAINER=<容器名>，脚本会 docker exec 进容器执行；
  2) 在装有达梦客户端的 Linux 机器上设置 DM_DISQL=/path/to/disql。
EOF
fi
