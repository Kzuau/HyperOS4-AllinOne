#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 开机早期（Zygote 前）：网络内核参数 + 只读增强属性 + 电池解锁早期屏蔽
# 此阶段网络协议栈尚未初始化完成，参数能覆盖整个开机会话；
# 只读属性（ro.*）也必须在这里写，系统服务启动后再改会让组件状态前后不一致。

MODDIR=${0%/*}
HYPERNET_TAG=post-fs-data
export HYPERNET_TAG

NETOPT_SESSION_TEMP=0
export NETOPT_SESSION_TEMP
. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/tune.sh" 2>/dev/null
. "$MODDIR/common/custom.sh" 2>/dev/null
. "$MODDIR/common/battery_unlock.sh" 2>/dev/null
. "$MODDIR/common/gamefps.sh" 2>/dev/null
. "$MODDIR/common/update.sh" 2>/dev/null

ensure_dirs
load_config
session_init post-fs-data
find_resetprop >/dev/null 2>&1

# 本阶段允许写 ro.*；service.sh 里同一批键会被跳过
NETOPT_ALLOW_RO_PROPS=1
export NETOPT_ALLOW_RO_PROPS

apply_profile "$NETOPT_PROFILE"

# 只读增强属性（游戏增强 / 温控解锁）在系统服务启动前落地
command -v custom_early_ro_props >/dev/null 2>&1 && custom_early_ro_props

# 机型伪装（game_model_spoof 非空时生效，重启即恢复）
command -v gf_spoof_apply >/dev/null 2>&1 && gf_spoof_apply

# 电池解锁：必须在 class_start hal 前屏蔽 BAA 老化服务
if [ "$NETOPT_UNLOCK" = "on" ]; then
  bu_apply_early
fi

# 更新屏蔽：包移除与网络拦截需要 system_server，放在 service.sh；
# 版本号伪装只能在早期写 ro.*，这里做（临时 Root 会自行跳过）
command -v update_spoof_early >/dev/null 2>&1 && update_spoof_early

save_state
