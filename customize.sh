#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 安装阶段：只做环境自检、目录与权限准备，不改任何系统参数
# 持久 Root 在开机阶段生效；临时 Root 由 late-load / hotinstall / temp-run 在会话内应用；卸载即可完整还原

SKIPUNZIP=0
# 安装阶段把 MODDIR 指到解压目录，后续 functions.sh / uperf.sh 才能找到本包内的资源
MODDIR="${MODPATH:-$MODDIR}"
export MODDIR

# KernelSU 热安装：本模块不挂载 system/ 分区，模块文件与 WebUI 可以立即生效。
# 热安装后执行 hotinstall.sh，先停旧守护，再后台提交一次运行期应用；
# Magisk / 旧管理器不认识这两个变量，会自动回到“重启后生效”的传统路径。
# KernelSU 只有在支持热安装的安装器里才设置 KSU_HAS_HOT_INSTALL=true。
# 本模块不挂载 system/ 分区，模块文件与 WebUI 可以立即生效；热安装后执行
# hotinstall.sh，先停旧守护，再后台提交一次运行期应用。
if [ "${KSU_HAS_HOT_INSTALL:-false}" = "true" ] && [ ! -d "$MODPATH/system" ] \
   && [ -f "$MODPATH/hotinstall.sh" ]; then
  export MODULE_HOT_INSTALL_REQUEST=true
  export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
fi

# 兼容没有安装框架函数的执行环境（手动安装 / 临时 root）
if ! command -v ui_print >/dev/null 2>&1; then
  if [ -n "$OUTFD" ]; then
    ui_print() { echo "ui_print $1" >&"$OUTFD" 2>/dev/null; echo "ui_print" >&"$OUTFD" 2>/dev/null; echo "$1"; }
    abort() { echo "abort $1" >&"$OUTFD" 2>/dev/null; echo "$1"; exit 1; }
  else
    ui_print() { echo "$1"; }
    abort() { echo "! $1"; exit 1; }
  fi
fi
command -v abort >/dev/null 2>&1 || abort() { echo "! $1"; exit 1; }
command -v set_perm >/dev/null 2>&1 || set_perm() { chown "$2:$3" "$1" 2>/dev/null; chmod "$4" "$1" 2>/dev/null; }
command -v set_perm_recursive >/dev/null 2>&1 || set_perm_recursive() {
  find "$1" -type d 2>/dev/null | while read -r d; do chown "$2:$3" "$d" 2>/dev/null; chmod "$4" "$d" 2>/dev/null; done
  find "$1" -type f 2>/dev/null | while read -r f; do chown "$2:$3" "$f" 2>/dev/null; chmod "$5" "$f" 2>/dev/null; done
}

ui_print "================================================"
mod_ver=$(sed -n 's/^version=//p' "$MODPATH/module.prop" 2>/dev/null)
ui_print "  澎湃OS 4 全能优化  ${mod_ver:-v1.27.0}"
ui_print "  作者: KzuAU（鱿鱼炖墨汁）"
ui_print "  酷安: https://www.coolapk.com/u/45405128"
ui_print "================================================"
ui_print "- 机型: $(getprop ro.product.model)（$(getprop ro.product.device)）"
ui_print "- 系统: $(getprop ro.mi.os.version.name 2>/dev/null) / Android $(getprop ro.build.version.release 2>/dev/null)"
ui_print "- 内核: $(uname -r)"
# 平台识别（天玑 / 骁龙），写进安装日志方便确认
soc_hw="$(getprop ro.board.platform 2>/dev/null)"
soc_model="$(getprop ro.soc.model 2>/dev/null)"
soc_mfr="$(getprop ro.soc.manufacturer 2>/dev/null)"
case "$soc_mfr $soc_model $soc_hw" in
  *[Qq][Uu][Aa][Ll][Cc][Oo][Mm]*|*qcom*|*sm[0-9]*|*msm[0-9]*)
    ui_print "- 平台: 骁龙（$(printf '%s' "${soc_model:-$soc_hw}")）" ;;
  *[Mm]edia[Tt]ek*|*[Mm][Tt][0-9]*|*dimensity*)
    ui_print "- 平台: 天玑（$(printf '%s' "${soc_model:-$soc_hw}")）" ;;
  *)
    if [ -d /sys/class/kgsl/kgsl-3d0 ]; then
      ui_print "- 平台: 骁龙（按 Adreno GPU 节点判断）"
    elif ls /sys/class/devfreq/*.mali >/dev/null 2>&1 || [ -d /sys/class/misc/mali0 ]; then
      ui_print "- 平台: 天玑（按 Mali GPU 节点判断）"
    else
      ui_print "- 平台: 未能识别，按通用方案安装（不影响网络与系统优化）"
    fi
    ;;
esac

case "${ARCH:-}" in
  arm64|arm64-v8a) ui_print "- 架构: arm64" ;;
  "") ui_print "- 未读到架构信息（ARCH 为空），按 arm64 方案安装" ;;
  *) ui_print "- 提示: 当前架构 $ARCH 非 arm64，模块仍会安装，个别参数可能自动跳过" ;;
esac

# 兼容性判断：不阻断安装，只提示
os_ver=$(getprop ro.mi.os.version.name 2>/dev/null)
case "$os_ver" in
  *4*|*4.*) ui_print "- 已确认澎湃OS 4，全量方案" ;;
  "") ui_print "- 未读到澎湃OS 版本号，按通用方案安装" ;;
  *) ui_print "- 当前为 $os_ver，按兼容方案安装（澎湃OS 4 为最佳适配）" ;;
esac

# 内核能力自检，安装时就告诉用户哪些优化能真正落地
cc_avail=$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)
case " $cc_avail " in
  *" bbr "*) ui_print "- 内核支持 BBR，拥塞控制优化可生效" ;;
  *) ui_print "- 内核未编译 BBR，自动回退 cubic（其余优化照常生效）" ;;
esac
if [ -d /sys/module/sch_fq ] || [ -d /sys/module/fq ]; then
  ui_print "- 内核支持 fq 队列，低延迟调度可生效"
else
  ui_print "- 内核未包含 fq 调度器，保留系统默认队列"
fi
command -v settings >/dev/null 2>&1 && ui_print "- settings 可用，DNS 与显示项可调" || ui_print "- settings 不可用，DNS / 显示项将跳过"

# Joyose 机型适配
device_id=$(getprop ro.product.device)
if [ -d "$MODPATH/joyose/db/$device_id" ]; then
  ui_print "- 云控定制: 已适配 $device_id"
else
  ui_print "- 云控定制: $device_id 采用通用策略（开机自动套用，适合多数小米/红米机型）"
fi

# Uperf 动态调度适配：安装期按 SoC 选择配置，不支持的 SoC 仅警告不阻断
# 内置 uperf / A-SOUL 可执行文件为 arm64，非 arm64 设备只跳过这两项，其余优化照常
abi_now="$(getprop ro.product.cpu.abi 2>/dev/null)"
case "$abi_now" in
  arm64*|aarch64*)
    if [ -f "$MODPATH/common/uperf.sh" ]; then
      . "$MODPATH/common/uperf.sh"
      uperf_install
    else
      ui_print "- Uperf: 未找到封装脚本，跳过动态调度"
    fi
    ;;
  *)
    ui_print "- Uperf / A-SOUL: 当前 ABI ${abi_now:-unknown} 非 arm64，跳过内置二进制（其余优化照常）"
    ;;
esac

# 运行目录与默认配置
mkdir -p /data/adb/hyperos4_opt/backup 2>/dev/null
chmod 0755 /data/adb/hyperos4_opt 2>/dev/null
if [ ! -f /data/adb/hyperos4_opt/config.conf ]; then
  # 统一由 write_default_config 生成：旧版这里手写了一份配置，
  # 新增的 saver_whitelist / video_hz / game_* 等键一直缺失，装完就是半套配置
  . "$MODPATH/common/functions.sh" 2>/dev/null
  if command -v write_default_config >/dev/null 2>&1; then
    write_default_config
  else
    printf 'profile=balanced\n' > /data/adb/hyperos4_opt/config.conf
  fi
fi

# 权限：目录 0755、普通文件 0644；只有可执行文件与二进制单独给 0755
set_perm_recursive "$MODPATH" 0 0 0755 0644 2>/dev/null
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644 2>/dev/null
set_perm_recursive "$MODPATH/uperf" 0 0 0755 0755 2>/dev/null
for f in "$MODPATH/optctl" "$MODPATH/common/functions.sh" "$MODPATH/common/tune.sh" \
         "$MODPATH/common/joyose.sh" "$MODPATH/common/update.sh" "$MODPATH/common/av.sh" "$MODPATH/common/appwatch.sh" "$MODPATH/common/battery.sh" "$MODPATH/common/battery_unlock.sh" "$MODPATH/common/cpu.sh" "$MODPATH/common/uperf.sh" \
         "$MODPATH/common/session.sh" "$MODPATH/late-load.sh" "$MODPATH/hotinstall.sh" "$MODPATH/temp-run.sh" \
         "$MODPATH/post-fs-data.sh" "$MODPATH/service.sh" "$MODPATH/uninstall.sh" "$MODPATH/action.sh"; do
  set_perm "$f" 0 0 0755 2>/dev/null || chmod 0755 "$f" 2>/dev/null
done
set_perm "$MODPATH/joyose/bin/sqlite3" 0 0 0755 2>/dev/null || chmod 0755 "$MODPATH/joyose/bin/sqlite3" 2>/dev/null

ui_print "- Uperf 动态调度: 默认开启，档位切换自动联动（SoC 不支持时自动跳过）"
ui_print "- 默认档位: 均衡；省电档可在控制台或命令行一键切换"
ui_print "- 安全查杀: 开机自动扫描，高危进程直接强制停止并通知"
ui_print "- 视频适配: 前台短视频/视频 App 自动切 90Hz 保证流畅"
ui_print "- 电池养护: 可设置充电上限（60-95%）减缓老化，默认不限制"
ui_print "- 电池解锁: 默认关闭；开启后屏蔽 BAA 老化服务，重启生效"
ui_print "- 控制台: KernelSU / KernelSU-Next / APatch 模块列表点本模块打开"
ui_print "- 临时 Root: KernelSU late-load / 热安装 / 面具环境 / 纯 root shell 均可用；重启后重新提权再点“重新应用”"
ui_print "- 命令行: su -c 'sh /data/adb/modules/hyperos4_opt/optctl status'"
ui_print "- 安装完成；不挂载 system 分区，KSU 支持热安装时立即生效，否则下次重启自动生效"
