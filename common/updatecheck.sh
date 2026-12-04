#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 自更新检查：定期检查 GitHub release 版本号与本地 module.prop 对比
# 兼容 busybox ash / mksh / dash，不使用 bash 专有语法

[ -n "${NETOPT_UPDATECHECK_LOADED:-}" ] && return 0
NETOPT_UPDATECHECK_LOADED=1

# 确保 functions.sh 已加载
NETOPT_MODDIR=${NETOPT_MODDIR:-/data/adb/modules/hyperos4_opt}
[ -z "${HYPERNET_FUNCTIONS_LOADED:-}" ] && . "$NETOPT_MODDIR/common/functions.sh" 2>/dev/null

# 日志分级兼容：T2 提供 log_info/log_warn/log_error/log_debug，此处 fallback
type log_info >/dev/null 2>&1 || log_info() { log "$@"; }
type log_warn >/dev/null 2>&1 || log_warn() { log "$@"; }
type log_error >/dev/null 2>&1 || log_error() { log "$@"; }
type log_debug >/dev/null 2>&1 || log_debug() { :; }

UPDATECHECK_STATE_FILE="$NETOPT_DATA/updatecheck.state"

# GitHub repo 地址，格式 owner/repo；空时跳过检查并 log_warn
UPDATECHECK_REPO="${NETOPT_UPDATE_REPO:-${UPDATECHECK_REPO:-}}"

NETOPT_UPDATECHECK="${NETOPT_UPDATECHECK:-on}"

# ---------------------------------------------------------------- 辅助函数

# 从版本字符串推导 versionCode
# 支持 "v1.8.0" → 18000、"1.8.0" → 18000、"18000" → 18000
parse_version_code() {
  pvc_str="$1"
  pvc_str="${pvc_str#v}"
  case "$pvc_str" in
    *[!0-9]*)
      pvc_major=$(printf '%s' "$pvc_str" | cut -d'.' -f1)
      pvc_minor=$(printf '%s' "$pvc_str" | cut -d'.' -f2)
      pvc_patch=$(printf '%s' "$pvc_str" | cut -d'.' -f3)
      pvc_major="${pvc_major:-0}"
      pvc_minor="${pvc_minor:-0}"
      pvc_patch="${pvc_patch:-0}"
      printf '%d' $(( pvc_major * 10000 + pvc_minor * 1000 + pvc_patch * 100 ))
      ;;
    *)
      printf '%s' "$pvc_str"
      ;;
  esac
}

# 比较两个版本号（v1.19.3 与 1.19.2 这类点分格式），前者更大返回 0。
# 旧版用"major*10000+minor*1000+patch*100"换算，与 module.prop 里的 versionCode
# （1.19.2 → 20902）不是一套规则，v1.19.2 会被换算成 29200，于是永远提示有更新。
version_gt() {
  vg_a=$(printf '%s' "$1" | sed 's/^[vV]//')
  vg_b=$(printf '%s' "$2" | sed 's/^[vV]//')
  vg_i=1
  while [ "$vg_i" -le 4 ]; do
    vg_x=$(printf '%s' "$vg_a" | cut -d. -f"$vg_i" | tr -cd '0-9' | sed 's/^0*//')
    vg_y=$(printf '%s' "$vg_b" | cut -d. -f"$vg_i" | tr -cd '0-9' | sed 's/^0*//')
    [ -n "$vg_x" ] || vg_x=0
    [ -n "$vg_y" ] || vg_y=0
    if [ "$vg_x" -gt "$vg_y" ] 2>/dev/null; then return 0; fi
    if [ "$vg_x" -lt "$vg_y" ] 2>/dev/null; then return 1; fi
    vg_i=$((vg_i + 1))
  done
  return 1
}

# 读取本地 version（module.prop 的点分版本号）
get_local_version() {
  grep '^version=' "$NETOPT_MODDIR/module.prop" 2>/dev/null | cut -d'=' -f2
}

# 读取本地 versionCode
get_local_versioncode() {
  grep '^versionCode=' "$NETOPT_MODDIR/module.prop" 2>/dev/null | cut -d'=' -f2
}

# ---------------------------------------------------------------- 主函数

# 检查 GitHub release 版本，对比本地 versionCode
# 输出：latest=<远程版本号>  current=<本地版本号>  update_available=1|0  update_url=<URL或none>
# 网络不可用时输出：update_available=0  error=network
updatecheck_run() {
  as_uc_local=$(get_local_version)
  [ -n "$as_uc_local" ] || as_uc_local=unknown

  if [ -z "$UPDATECHECK_REPO" ]; then
    log_warn "未配置更新源，跳过自更新检查"
    echo "latest=none"
    echo "current=$as_uc_local"
    echo "update_available=0"
    echo "update_url=none"
    echo "error=no_repo"
    return 0
  fi

  as_uc_api="https://api.github.com/repos/${UPDATECHECK_REPO}/releases/latest"

  # 请求 GitHub API
  as_uc_json=""
  if have_cmd wget; then
    as_uc_json=$(wget -qO- --timeout=10 "$as_uc_api" 2>/dev/null)
  elif have_cmd curl; then
    as_uc_json=$(curl -s --max-time 10 "$as_uc_api" 2>/dev/null)
  else
    log_warn "无 wget/curl 可用，跳过自更新检查"
    echo "latest=none"
    echo "current=$as_uc_local"
    echo "update_available=0"
    echo "update_url=none"
    echo "error=no_tool"
    return 0
  fi

  if [ -z "$as_uc_json" ]; then
    echo "latest=none"
    echo "current=$as_uc_local"
    echo "update_available=0"
    echo "update_url=none"
    echo "error=network"
    return 0
  fi

  # 解析 JSON：提取 tag_name 和 html_url
  as_uc_tag=$(printf '%s' "$as_uc_json" \
    | grep -o '"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | head -1 \
    | sed 's/.*"tag_name"[[:space:]]*:[[:space:]]*"//; s/"$//')

  as_uc_url=$(printf '%s' "$as_uc_json" \
    | grep -o '"html_url"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | head -1 \
    | sed 's/.*"html_url"[[:space:]]*:[[:space:]]*"//; s/"$//')

  if [ -z "$as_uc_tag" ]; then
    echo "latest=none"
    echo "current=$as_uc_local"
    echo "update_available=0"
    echo "update_url=none"
    echo "error=parse"
    return 0
  fi

  as_uc_remote="$as_uc_tag"

  if [ -n "$as_uc_remote" ] && version_gt "$as_uc_remote" "$as_uc_local"; then
    echo "latest=$as_uc_remote"
    echo "current=$as_uc_local"
    echo "update_available=1"
    echo "update_url=${as_uc_url:-none}"
  else
    echo "latest=$as_uc_remote"
    echo "current=$as_uc_local"
    echo "update_available=0"
    echo "update_url=none"
  fi
  return 0
}

# 读取上次检查结果（state 文件），输出同 updatecheck_run 格式
updatecheck_status() {
  if [ -f "$UPDATECHECK_STATE_FILE" ]; then
    cat "$UPDATECHECK_STATE_FILE" 2>/dev/null
  else
    as_us_local=$(get_local_version)
    [ -n "$as_us_local" ] || as_us_local=unknown
    echo "latest=none"
    echo "current=$as_us_local"
    echo "update_available=0"
    echo "update_url=none"
    echo "error=no_state"
  fi
}

