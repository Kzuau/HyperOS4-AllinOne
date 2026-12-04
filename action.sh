#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# Magisk 操作按钮：输出状态摘要

MODDIR=${0%/*}
. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/uperf.sh" 2>/dev/null

ensure_dirs
load_config
session_detect action

mod_ver=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)
echo "澎湃OS 4 全能优化 ${mod_ver:-v1.27.0} · KzuAU（鱿鱼炖墨汁）"
echo "酷安: https://www.coolapk.com/u/45405128"
echo "机型: $(getprop ro.product.model) / $(getprop ro.product.device)"
echo "会话: ${SESSION_MODE}（${SESSION_ROOT}）"
echo "档位: $NETOPT_PROFILE"
echo "拥塞控制: $(sysctl_get net.ipv4.tcp_congestion_control 2>/dev/null)"
echo "队列调度: $(sysctl_get net.core.default_qdisc 2>/dev/null)"
echo "私有 DNS: $(settings get global private_dns_specifier 2>/dev/null)"
if command -v uperf_running >/dev/null 2>&1 && uperf_running; then
  echo "Uperf 动态调度: ${NETOPT_UPERF}（守护运行中）"
else
  echo "Uperf 动态调度: ${NETOPT_UPERF}（守护未运行）"
fi
echo "游戏增强: ${NETOPT_GAMEENHANCE}"
echo "温控解锁: ${NETOPT_THERMAL_UNLOCK}"
echo "自动切档: ${NETOPT_AUTOSWITCH:-off}"
echo "自更新检查: ${NETOPT_UPDATECHECK:-on}"
echo "日志分级: ${NETOPT_LOG_LEVEL:-info}"
echo ""
echo "切换档位:"
echo "  su -c 'sh $MODDIR/optctl apply balanced'"
echo "  su -c 'sh $MODDIR/optctl apply powersave'"
echo "  su -c 'sh $MODDIR/optctl apply performance'"
echo "  su -c 'sh $MODDIR/optctl apply gaming'"
echo "  su -c 'sh $MODDIR/optctl reset'"
echo ""
echo "临时 Root 重新应用:"
echo "  su -c 'sh $MODDIR/optctl session apply'"
echo "  su -c 'sh $MODDIR/optctl session status'"
echo "  su -c 'sh $MODDIR/optctl session restore'"
echo ""
echo "完整 WEBUI 需 KernelSU / APatch / KernelSU-Next"
