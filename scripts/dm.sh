#!/usr/bin/env bash
# dm.sh —— 通过 disql 操作达梦 DM8 的安全包装脚本
#
# 这一层包装只解决 disql 本身的四个坑，不做任何 SQL 改写：
#   1) 连接串里密码含 @ / # 等字符：必须用双引号包住密码，否则 disql 把密码截断当主机名
#      （报 comm_inet_server_connect_port ... [-70028] Create SOCKET connection failure）
#   2) 容器/精简镜像默认 locale 是 POSIX，disql 会按 GBK 解码 UTF-8 脚本 → 固定 LANG=en_US.UTF-8
#   3) 需要 LD_LIBRARY_PATH 指向 disql 所在目录，否则找不到 libdisql_dll.so
#   4) 脚本模式（stdin / `file）即使 SQL 报错，disql 退出码也是 0 —— 本脚本检测输出里的
#      错误模式并返回非 0，供 CI / 自动化判断
#
# 用法：
#   dm.sh -e "select count(*) from sys_user;"      # 一次性 SQL，退出码真实
#   dm.sh -f init.sql                              # 执行脚本文件，出错返回非 0
#   dm.sh                                          # 交互式（TTY）
#   dm.sh -C "set heading off" -e "select 1 from dual;"   # 附加 disql 设置
#   echo "select 1 from dual;" | dm.sh             # 标准输入
#
# 连接参数（环境变量或参数覆盖）：
#   DM_USER=           用户名（必填；也可 -u）
#   DM_PASSWORD=       密码（必填；也可 -p；会自动加双引号）
#   DM_DSN=localhost:5236   host:port
#   DM_CONTAINER=      容器名（留空=本机 disql；设置且容器在跑=容器内执行）
#   DM_MODE=local|container  强制执行位置（缺省自动判断）
#   DM_DISQL=          disql 路径（留空则自动探测 PATH 与常见安装目录）
#   DM_LOCALE=en_US.UTF-8
set -euo pipefail

DM_USER="${DM_USER:-}"
DM_PASSWORD="${DM_PASSWORD:-}"
DM_DSN="${DM_DSN:-localhost:5236}"
DM_CONTAINER="${DM_CONTAINER:-}"
DM_DISQL="${DM_DISQL:-}"          # 留空则自动探测
DM_MODE="${DM_MODE:-}"
DM_LOCALE="${DM_LOCALE:-en_US.UTF-8}"

sql=""
file=""
sets=()

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
}

die() { printf 'dm.sh: %s\n' "$*" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    -e) [ $# -ge 2 ] || die "-e 需要一个 SQL 参数"; sql="$2"; shift 2 ;;
    -f) [ $# -ge 2 ] || die "-f 需要一个文件路径"; file="$2"; shift 2 ;;
    -C) [ $# -ge 2 ] || die "-C 需要一个 disql 设置命令"; sets+=("$2"); shift 2 ;;
    -c) [ $# -ge 2 ] || die "-c 需要容器名"; DM_CONTAINER="$2"; shift 2 ;;
    -u) [ $# -ge 2 ] || die "-u 需要用户名"; DM_USER="$2"; shift 2 ;;
    -p) [ $# -ge 2 ] || die "-p 需要密码"; DM_PASSWORD="$2"; shift 2 ;;
    -d) [ $# -ge 2 ] || die "-d 需要 host:port"; DM_DSN="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数：$1（用 -h 看用法）" ;;
  esac
done

[ "$(id -u)" -ne 0 ] || echo "dm.sh: 提示：当前以 root 运行（通常没必要）" >&2
[ -n "$DM_USER" ] || die "缺少用户名：用 -u USER 或 export DM_USER=..."
[ -n "$DM_PASSWORD" ] || die "缺少密码：用 -p PWD 或 export DM_PASSWORD=..."

# 执行位置：显式 DM_MODE 优先；否则显式配置了容器且容器在跑就用容器，否则本机
if [ -n "$DM_MODE" ]; then
  mode="$DM_MODE"
elif [ -n "$DM_CONTAINER" ] && command -v docker >/dev/null 2>&1 \
     && docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$DM_CONTAINER"; then
  mode=container
else
  mode=local
fi

# 自动探测 disql 路径：不同 DM8 镜像/安装方式位置不同（/opt/dmdbms 或 /home/dmdba/dmdbms）
if [ -z "$DM_DISQL" ]; then
  if [ "$mode" = container ]; then
    for cand in /opt/dmdbms/bin/disql /home/dmdba/dmdbms/bin/disql; do
      if docker exec "$DM_CONTAINER" test -x "$cand" 2>/dev/null; then DM_DISQL="$cand"; break; fi
    done
    DM_DISQL="${DM_DISQL:-/opt/dmdbms/bin/disql}"
  elif command -v disql >/dev/null 2>&1; then
    DM_DISQL="$(command -v disql)"
  else
    for cand in /opt/dmdbms/bin/disql /home/dmdba/dmdbms/bin/disql "$HOME/dmdbms/bin/disql"; do
      [ -x "$cand" ] && { DM_DISQL="$cand"; break; }
    done
    DM_DISQL="${DM_DISQL:-disql}"
  fi
fi
disql_dir="$(dirname "$DM_DISQL")"

if [ "$mode" = container ]; then
  command -v docker >/dev/null 2>&1 || die "DM_MODE=container 但本机没有 docker"
  docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$DM_CONTAINER" \
    || die "容器 $DM_CONTAINER 未在运行（docker ps 确认，或用 -c/-d 指定）"
elif [ ! -x "$DM_DISQL" ] && ! command -v "$DM_DISQL" >/dev/null 2>&1; then
  die "找不到 disql（$DM_DISQL）。macOS 无原生 disql：用容器模式（DM_CONTAINER=... -c 名字）或在装了 DM 客户端的机器上设 DM_DISQL"
fi

# 关键：密码用双引号包住。这里用 argv 直传（不经 shell），引号会原样交给 disql
logon="${DM_USER}/\"${DM_PASSWORD}\"@${DM_DSN}"

# 组装 -C 参数。注意 bash 3.2（macOS 自带）在 set -u 下展开空数组会报
# "unbound variable"，所以统一用 ${arr[@]+"${arr[@]}"} 形式展开。
set_args=()
if [ "${#sets[@]}" -gt 0 ]; then
  for s in "${sets[@]}"; do set_args+=(-C "$s"); done
fi

run() {
  if [ "$mode" = container ]; then
    docker exec -i ${tty:+-t} "$DM_CONTAINER" \
      env LANG="$DM_LOCALE" LC_ALL="$DM_LOCALE" LD_LIBRARY_PATH="$disql_dir" \
      "$DM_DISQL" -S -L "$@"
  else
    LANG="$DM_LOCALE" LC_ALL="$DM_LOCALE" \
      LD_LIBRARY_PATH="$disql_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
      "$DM_DISQL" -S -L "$@"
  fi
}

tty=""
if [ -n "$sql" ]; then
  # -E 模式：disql 的退出码是真实的（1=有错），直接透传
  run ${set_args[@]+"${set_args[@]}"} "$logon" -E "$sql"
  exit $?
fi

if [ -n "$file" ]; then
  [ -r "$file" ] || die "读不到 SQL 文件：$file"
  out="$(mktemp)"
  trap 'rm -f "$out"' EXIT
  # 脚本模式 disql 退出码恒为 0，改为扫描输出里的错误模式
  run ${set_args[@]+"${set_args[@]}"} "$logon" < "$file" 2>&1 | tee "$out" || true
  if grep -qE '\[-[0-9]+\]|DISQL-[0-9]+' "$out"; then
    printf 'dm.sh: 脚本 %s 执行中出现错误（见上方 [-] / DISQL- 行）\n' "$file" >&2
    exit 1
  fi
  exit 0
fi

if [ -t 0 ]; then
  tty=1
  run ${set_args[@]+"${set_args[@]}"} "$logon"
else
  run ${set_args[@]+"${set_args[@]}"} "$logon"
fi
