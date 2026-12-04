#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# KernelSU 热安装收尾：安装完成后模块文件与 WebUI 已立即可用，
# 这里停掉旧守护并提交一次“临时会话应用”，避免用户为了看到效果再重启一次。
#
# 注意：KernelSU 最多等待本脚本 30 秒，真正的应用流程必须放后台。

MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
HYPERNET_TAG=hotinstall
export HYPERNET_TAG

. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/daemon.sh" 2>/dev/null

ensure_dirs
load_config
session_init hotinstall
command -v daemon_stop >/dev/null 2>&1 && daemon_stop >/dev/null 2>&1
session_state_set pending "$$"

# 把应用动作与安装界面解耦：optctl 会立即返回
sh "$MODDIR/optctl" session apply --bg >/dev/null 2>&1 &
echo "临时 Root 会话收尾已提交；控制台可在“临时 Root”提示条里查看/重新应用。"
exit 0
