#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# KernelSU late-load 专用入口（DirtyFrag / GhostLock / TimerRoot / 落花流水等
# 通过 ksud late-load 拉起 KernelSU 的临时 Root 会话）。
#
# late-load 不执行 post-fs-data.sh，本脚本就是它的替代：
#   1. 写会话标记，让控制台知道当前是临时 Root；
#   2. 网络协议栈参数即时落盘；
#   3. 电池解锁若已开启，用运行期 bind 屏蔽 HAL + ctl.stop，不再假装做 early HAL；
#   4. 不写 ro.* / 不做 initrc、preinit 注入——这些只在标准开机阶段有意义。
# 随后的 service.sh 由 KernelSU 自动执行，负责其余运行期功能。

MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
HYPERNET_TAG=late-load
export HYPERNET_TAG
export NETOPT_SESSION_FORCE=1

. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/tune.sh" 2>/dev/null
. "$MODDIR/common/battery_unlock.sh" 2>/dev/null

ensure_dirs
load_config
session_init late-load
find_resetprop >/dev/null 2>&1

# 临时会话沿用安全模式的保守路径：只落网络与 DNS，不碰调度/云控/温控。
if [ "${NETOPT_SAFE_MODE:-0}" = "1" ]; then
  apply_dns "$NETOPT_DNS"
  log "临时 Root: 安全模式开启，仅应用网络与 DNS"
else
  apply_profile "$NETOPT_PROFILE"
  log "临时 Root: 网络参数已即时应用"
fi

# 电池解锁：持久 Root 在 post-fs-data 里赶在 HAL 启动前屏蔽；临时会话已经开机，
# 改为对 init 命名空间做 bind 屏蔽并 stop 服务。只改内存挂载，重启即还原。
if [ "${NETOPT_UNLOCK:-off}" = "on" ] && [ "${NETOPT_SAFE_MODE:-0}" != "1" ] \
   && command -v bu_apply_early >/dev/null 2>&1; then
  NETOPT_SESSION_TEMP=1
  export NETOPT_SESSION_TEMP
  if bu_apply_early; then
    log "临时 Root: 电池解锁已用运行期 bind 屏蔽 HAL 并停止老化服务"
  else
    log_warn "临时 Root: 电池解锁运行期屏蔽未完全成功，稍后由 service.sh 继续重试"
  fi
fi

save_state
log "临时 Root: KernelSU late-load 会话已建立；initrc/preinit 注入与 ro.* 早期属性不在本会话承诺"
session_state_set pending "$$"
exit 0
