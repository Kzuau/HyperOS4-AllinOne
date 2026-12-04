#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 只给 root shell、没有模块管理器的临时 Root 用法：
#
#   1. 把模块 ZIP 解压到手机任意目录；
#   2. 在临时 root shell 里执行：
#        su -c 'sh /path/to/hyperos4_opt/temp-run.sh'
#
# 脚本不会安装模块、不会改 boot，只在当前会话应用运行期优化。
# 重启后 root 消失，改动自然还原；再次提权后重新执行即可。
#
# 如果设备有 KernelSU/APatch/Magisk 管理器，优先用管理器刷入 ZIP，
# 管理器会提供 WebUI 与模块列表入口，体验更完整。

MODDIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
HYPERNET_TAG=temp-run
HYPERNET_SESSION_FORCE=1
export HYPERNET_TAG HYPERNET_SESSION_FORCE

if [ "$(id -u 2>/dev/null)" != "0" ]; then
  echo "需要 root 权限：su -c 'sh $MODDIR/temp-run.sh'" >&2
  exit 1
fi

# 不在标准模块目录时，优先用 /data/adb/hyperos4_opt；不可写再回退 /data/local/tmp。
# 必须在 source functions.sh 之前设置，否则 NETOPT_DATA 已经按默认路径算好。
if [ -z "${HYPERNET_DATA_DIR:-}" ]; then
  if [ ! -d /data/adb/hyperos4_opt ] || [ ! -w /data/adb/hyperos4_opt ]; then
    # 解压目录可写时优先用模块内 .data，避免 /data/local/tmp 被清理工具带走；
    # 再退到 /data/local/tmp，兼容 SELinux 不允许写模块目录的环境。
    if mkdir -p "$MODDIR/.data" 2>/dev/null && [ -w "$MODDIR/.data" ]; then
      export HYPERNET_DATA_DIR="$MODDIR/.data"
    else
      export HYPERNET_DATA_DIR=/data/local/tmp/hyperos4_opt
    fi
  fi
fi

. "$MODDIR/common/functions.sh" 2>/dev/null || { echo "模块文件不完整：缺少 common/functions.sh" >&2; exit 1; }
. "$MODDIR/common/session.sh" 2>/dev/null

ensure_dirs
load_config
session_init temp-run
echo "临时 Root 会话: $(session_root_name) / $(session_boot_id)"
echo "模块目录: $MODDIR"
echo "数据目录: $NETOPT_DATA"
echo ""

sh "$MODDIR/optctl" session apply --fg
