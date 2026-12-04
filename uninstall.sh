#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 卸载还原：撤销本模块写入的全部运行时改动

MODDIR=${0%/*}
HYPERNET_TAG=uninstall
export HYPERNET_TAG

. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/tune.sh" 2>/dev/null
. "$MODDIR/common/joyose.sh" 2>/dev/null
. "$MODDIR/common/update.sh" 2>/dev/null
. "$MODDIR/common/battery_unlock.sh" 2>/dev/null
. "$MODDIR/common/hyperos.sh" 2>/dev/null 2>/dev/null
. "$MODDIR/common/custom.sh" 2>/dev/null
. "$MODDIR/common/uperf.sh" 2>/dev/null
. "$MODDIR/common/daemon.sh" 2>/dev/null

ensure_dirs
load_config
session_detect uninstall
find_resetprop >/dev/null 2>&1

# 先停统一守护与 uperf 动态调度，避免还原期间它们继续覆写参数
command -v daemon_stop >/dev/null 2>&1 && daemon_stop
command -v uperf_stop >/dev/null 2>&1 && uperf_stop
# A-SOUL 若是随本模块安装的，一并移除并停守护；用户自行安装的保留
command -v asoul_remove_managed >/dev/null 2>&1 && asoul_remove_managed

restore_settings
sysctl_restore_all
prop_restore_all
refresh_restore
cpu_restore_all 2>/dev/null
tune_io_restore 2>/dev/null
bu_restore 2>/dev/null
update_restore
joyose_restore
hyperos_restore_all 2>/dev/null
custom_restore

have_cmd cmd && cmd netpolicy set restrict-background false >/dev/null 2>&1

rm -rf /data/adb/hyperos4_opt 2>/dev/null
rm -f /data/adb/hyperos4_opt/autoswitch.state 2>/dev/null
rm -f /data/adb/hyperos4_opt/updatecheck.state 2>/dev/null
command -v session_cleanup >/dev/null 2>&1 && session_cleanup
exit 0
