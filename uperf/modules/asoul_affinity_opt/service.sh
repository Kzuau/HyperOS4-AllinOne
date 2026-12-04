#!/system/bin/sh
# A-SOUL 线程优化守护（由 HyperOS4 全能优化内置安装）
MODDIR=${0%/*}

# 模块被停用（存在 disable 标记）时不启动，避免与关机/降频策略打架
[ -f "$MODDIR/disable" ] && exit 0

lock_val() {
    chown 0:0 "$2" 2>/dev/null
    chmod 0666 "$2" 2>/dev/null
    echo "$1" | tee "$2" > /dev/null 2>&1
    chmod 0444 "$2" 2>/dev/null
}

[ -x "$MODDIR/AsoulOpt" ] || exit 0

# core_ctl：把每簇可用核数放开；migt：解除厂商迁移限制。
# 节点不存在时 glob 不展开，tee 写失败即静默跳过，不影响守护本体。
for f in /sys/devices/system/cpu/cpu*/core_ctl/m??_cpus; do
    [ -f "$f" ] || continue
    lock_val "9" "$f"
done
for f in /sys/module/migt/parameters/*cluster; do
    [ -f "$f" ] || continue
    lock_val "0" "$f"
done

# 等 data 解密完成（开机早期 /data/data 还不可用时直接起进程会失败）
i=0
until [ -d /data/data/android ]; do
    i=$((i + 1))
    [ "$i" -ge 120 ] && exit 0
    sleep 1
done

killall -15 AsoulOpt 2>/dev/null
nohup "$MODDIR/AsoulOpt" > /dev/null 2>&1 &
