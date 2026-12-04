#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# Uperf Game Turbo 封装层（契约 C-UPERF-API@1）
# 本文件是模块内 uperf/ 子目录的唯一入口：安装期 SoC 配置选择、启停、
# 档位联动、状态查询全部在这里完成，其余脚本不直接触碰 uperf/ 内部。
#
# 原则：
#   - 任何节点/文件缺失均跳过并 log，不向调用方传错；
#   - 幂等：重复 start 等价于重启守护，stop 后再调用无副作用；
#   - uperf/ 内部脚本原样保留，其中 pathinfo.sh 的 MODULE_PATH 推导
#     基于 $0 去掉 /script，因此依赖 $0 的脚本只以 `sh <绝对路径>`
#     方式调用，本封装层不 source 它们，路径一律由 UPERF_DIR 推导。

[ -n "${UPERF_LOADED:-}" ] && return 0
UPERF_LOADED=1

# 模块根目录：运行期由 functions.sh 提供 NETOPT_MODDIR，安装期（customize.sh）回退 MODPATH
UPERF_DIR="${NETOPT_MODDIR:-${MODPATH:-/data/adb/modules/hyperos4_opt}}/uperf"
UPERF_USER_PATH="${NETOPT_UPERF_USER_PATH:-/sdcard/Android/yc/uperf}"
UPERF_BUSYBOX="$UPERF_DIR/bin/busybox/busybox"

# SoC 配置名推导：原版 libsysinfo.sh 仅含函数定义，source 无副作用，
# 其 get_config_name 不依赖 $0，可安全引入；缺失时兜底为不支持
if [ -f "$UPERF_DIR/script/libsysinfo.sh" ]; then
  . "$UPERF_DIR/script/libsysinfo.sh"
else
  get_config_name() { echo "unsupported"; }
fi

# ---------------------------------------------------------------- 内部工具

# 原版 libuperf.sh 设置 inotify 上限所用的 lock_val 语义：写后 chmod 0444 锁值。
# 加私有前缀，避免与 common/custom.sh 的内联 lock_val 相互覆盖
_uperf_lock_val() {
  for p in $2; do
    [ -f "$p" ] || continue
    chown root:root "$p" 2>/dev/null
    chmod 0666 "$p" 2>/dev/null
    echo "$1" > "$p" 2>/dev/null
    chmod 0444 "$p" 2>/dev/null
  done
}

# ---------------------------------------------------------------- 公开接口

uperf_running() {
  if [ -x "$UPERF_BUSYBOX" ]; then
    "$UPERF_BUSYBOX" pgrep -x uperf >/dev/null 2>&1
  else
    pgrep -x uperf >/dev/null 2>&1
  fi
}

uperf_stop() {
  killall uperf 2>/dev/null
  rm -f /data/powercfg.sh /data/powercfg-base.sh /data/powercfg.json 2>/dev/null
  return 0
}

# ---------------------------------------------------------------- A-SOUL 线程优化
# 原版依赖 `magisk --install-module`：KernelSU / APatch 上没有 magisk 命令，
# 于是安装被跳过、zip 还被删掉，用户侧表现为"A-SOUL 根本没装上"。
# 这里改为自己解包落地（安装包已预解压到 uperf/modules/asoul_affinity_opt），
# 三个框架通用，并且重复执行安全。

# 安装期（customize.sh）没有加载 functions.sh，log/log_warn 可能不存在
_asoul_note() { if command -v log >/dev/null 2>&1; then log "$1"; else echo "$1"; fi; }
_asoul_warn() { if command -v log_warn >/dev/null 2>&1; then log_warn "$1"; else echo "! $1"; fi; }

ASOUL_MOD_DIR="${HYPERNET_ASOUL_DIR:-/data/adb/modules/asoul_affinity_opt}"
ASOUL_SRC="$UPERF_DIR/modules/asoul_affinity_opt"
ASOUL_CFG="${HYPERNET_ASOUL_CFG:-/data/adb/naki/asopt.conf}"
ASOUL_MARK="$ASOUL_MOD_DIR/.hyperos4_managed"

asoul_running() {
  pidof AsoulOpt >/dev/null 2>&1 && return 0
  pgrep -x AsoulOpt >/dev/null 2>&1
}

asoul_installed() {
  [ -f "$ASOUL_MOD_DIR/module.prop" ] && [ -x "$ASOUL_MOD_DIR/AsoulOpt" ]
}

asoul_version() {
  sed -n 's/^versionCode=//p' "$1" 2>/dev/null | head -n 1
}

# 配置文件只补不覆盖：用户调过的 mode/rt/opt 不能被模块更新冲掉
asoul_config() {
  [ -f "$ASOUL_CFG" ] && return 0
  mkdir -p "$(dirname "$ASOUL_CFG")" 2>/dev/null
  if [ -f /sdcard/Android/naki/asopt/asopt.conf ]; then
    cp -f /sdcard/Android/naki/asopt/asopt.conf "$ASOUL_CFG" 2>/dev/null && return 0
  fi
  cat > "$ASOUL_CFG" 2>/dev/null <<'ASOUL_CFG_EOF'
# mode：运行模式 0=硬亲和 1=软迁移 2=硬迁移
mode=0
# rt：实时模式 0=调度器默认 1=实时（可能更稳，也可能卡死）
rt=0
# opt：调度器优化参数，0~4294967295，可十进制或十六进制
opt=0xDEADBEEF
ASOUL_CFG_EOF
  return 0
}

asoul_stop() {
  killall -15 AsoulOpt 2>/dev/null
  sleep 1 2>/dev/null
  killall -9 AsoulOpt 2>/dev/null
  return 0
}

asoul_start() {
  [ -f "$ASOUL_MOD_DIR/disable" ] && return 1
  [ -x "$ASOUL_MOD_DIR/AsoulOpt" ] || return 1
  [ -d "${HYPERNET_DATA_READY_DIR:-/data/data/android}" ] || return 1
  asoul_running && return 0
  ( nohup "$ASOUL_MOD_DIR/AsoulOpt" >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}

asoul_enable() {
  rm -f "$ASOUL_MOD_DIR/disable" 2>/dev/null
  asoul_start >/dev/null 2>&1
  return 0
}

asoul_disable() {
  asoul_stop
  # 没装就不要凭空造一个模块目录，避免框架把空目录当成异常模块
  [ -f "$ASOUL_MOD_DIR/module.prop" ] && : > "$ASOUL_MOD_DIR/disable" 2>/dev/null
  return 0
}

asoul_install() {
  [ -d "$ASOUL_SRC" ] || return 1
  ak_new=$(asoul_version "$ASOUL_SRC/module.prop")
  case "$ak_new" in ''|*[!0-9]*) _asoul_warn "A-SOUL: 安装包版本号异常，跳过"; return 1 ;; esac

  if asoul_installed; then
    ak_cur=$(asoul_version "$ASOUL_MOD_DIR/module.prop")
    case "$ak_cur" in ''|*[!0-9]*) ak_cur=0 ;; esac
    # 已装的更新（用户自行安装的新版）就保留，不强行降级
    if [ "$ak_cur" -ge "$ak_new" ] && [ "$ak_cur" -gt 0 ]; then
      asoul_config
      _asoul_note "A-SOUL: 已安装 v$ak_cur（不低于内置 v$ak_new），保留现有版本"
      return 0
    fi
  fi

  asoul_stop
  mkdir -p "$ASOUL_MOD_DIR" 2>/dev/null
  cp -f "$ASOUL_SRC/module.prop" "$ASOUL_MOD_DIR/module.prop" 2>/dev/null
  cp -f "$ASOUL_SRC/AsoulOpt" "$ASOUL_MOD_DIR/AsoulOpt" 2>/dev/null
  cp -f "$ASOUL_SRC/service.sh" "$ASOUL_MOD_DIR/service.sh" 2>/dev/null
  cp -f "$ASOUL_SRC/uninstall.sh" "$ASOUL_MOD_DIR/uninstall.sh" 2>/dev/null
  [ -f "$ASOUL_MOD_DIR/module.prop" ] && [ -f "$ASOUL_MOD_DIR/AsoulOpt" ] || {
    _asoul_warn "A-SOUL: 落地文件失败，保持原状"
    return 1
  }
  : > "$ASOUL_MARK" 2>/dev/null
  chmod 0755 "$ASOUL_MOD_DIR/AsoulOpt" "$ASOUL_MOD_DIR/service.sh" "$ASOUL_MOD_DIR/uninstall.sh" 2>/dev/null
  chmod 0644 "$ASOUL_MOD_DIR/module.prop" 2>/dev/null
  chcon -R u:object_r:system_file:s0 "$ASOUL_MOD_DIR" 2>/dev/null
  # 清掉旧版 magisk 安装路径下的半成品，避免同一模块两份脚本
  rm -rf /data/adb/modules_update/asoul_affinity_opt 2>/dev/null
  asoul_config
  asoul_start >/dev/null 2>&1
  _asoul_note "A-SOUL: 已安装 v$ak_new（配置 $ASOUL_CFG，守护$([ -f "$ASOUL_MOD_DIR/disable" ] && echo '被停用' || echo '已启动')）"
  return 0
}

# 卸载本模块时只清理自己装的那份；用户单独安装的 A-SOUL 不动
asoul_remove_managed() {
  [ -f "$ASOUL_MARK" ] || return 0
  asoul_stop
  rm -rf "$ASOUL_MOD_DIR" 2>/dev/null
  rm -f "$ASOUL_CFG" 2>/dev/null
  rmdir /data/adb/naki 2>/dev/null
  _asoul_note "A-SOUL: 已移除随本模块安装的线程优化"
  return 0
}

asoul_status() {
  inst=no; ver=none; run=no; en=yes
  if asoul_installed; then
    inst=yes
    ver=$(asoul_version "$ASOUL_MOD_DIR/module.prop")
    [ "$ver" = "" ] && ver=unknown
    [ -f "$ASOUL_MOD_DIR/disable" ] && en=no
  fi
  asoul_running && run=yes
  printf 'installed=%s\nversion=%s\nrunning=%s\nenabled=%s\nconfig=%s\n' \
    "$inst" "$ver" "$run" "$en" "$([ -f "$ASOUL_CFG" ] && echo yes || echo no)"
}

uperf_install() {
  # A-SOUL 与 SoC 配置无关：即使本机没有 uperf 配置也必须装上，
# 否则"处理器暂不支持"的设备会连线程优化一起没有
  asoul_install

  # 用户配置已存在（不是首装）时不必再匹配 SoC：
  # 旧版安装后会把 uperf/config 目录删掉省空间，导致每次开机都误报"暂无适配配置"
  if [ -f "$UPERF_USER_PATH/uperf.json" ] && [ -x "$UPERF_DIR/bin/uperf" ]; then
    [ -e "$UPERF_USER_PATH/perapp_powermode.txt" ] || \
      cp "$UPERF_DIR/config/perapp_powermode.txt" "$UPERF_USER_PATH/perapp_powermode.txt" 2>/dev/null
    return 0
  fi

  _up_target="$(getprop ro.board.platform 2>/dev/null)"
  _up_cfg="$(get_config_name "$_up_target")"
  if [ "$_up_cfg" = "unsupported" ] || [ -z "$_up_cfg" ]; then
    _up_target="$(getprop ro.product.board 2>/dev/null)"
    _up_cfg="$(get_config_name "$_up_target")"
  fi
  if [ "$_up_cfg" = "unsupported" ] || [ -z "$_up_cfg" ] || [ ! -f "$UPERF_DIR/config/$_up_cfg.json" ]; then
    echo "! Uperf: 处理器 [$_up_target] 暂无适配配置，动态调度不可用（不影响其余优化）"
    return 1
  fi

  echo "- Uperf: 已匹配 SoC 配置 $_up_cfg，运行配置位于 $UPERF_USER_PATH"
  mkdir -p "$UPERF_USER_PATH" 2>/dev/null
  [ -f "$UPERF_USER_PATH/uperf.json" ] && mv -f "$UPERF_USER_PATH/uperf.json" "$UPERF_USER_PATH/uperf.json.bak" 2>/dev/null
  cp -f "$UPERF_DIR/config/$_up_cfg.json" "$UPERF_USER_PATH/uperf.json" 2>/dev/null
  if [ ! -e "$UPERF_USER_PATH/perapp_powermode.txt" ]; then
    cp "$UPERF_DIR/config/perapp_powermode.txt" "$UPERF_USER_PATH/perapp_powermode.txt" 2>/dev/null
  fi


  # 不删 uperf/config：本模块每次开机都会跑一遍匹配，
  # 删掉后第二次开机就找不到 SoC 配置（会误报"暂无适配配置"）
  return 0
}

uperf_start() {
  # SoC 配置缺失（uperf_install 未执行或 SoC 不支持）时跳过
  if [ ! -f "$UPERF_USER_PATH/uperf.json" ]; then
    echo "uperf: 缺少 $UPERF_USER_PATH/uperf.json，跳过启动"
    return 0
  fi
  if [ ! -x "$UPERF_DIR/bin/uperf" ]; then
    echo "uperf: 缺少 $UPERF_DIR/bin/uperf，跳过启动"
    return 0
  fi

  # 幂等：已在运行则先停再启
  uperf_running && uperf_stop

  # PATH 前置 uperf 自带 busybox（与原版 pathinfo.sh 行为一致）
  PATH="$UPERF_DIR/bin/busybox:$PATH"

  # 提高 inotify 上限，避免文件监视失败（沿用原版 libuperf.sh）
  _uperf_lock_val "1048576" "/proc/sys/fs/inotify/max_queued_events"
  _uperf_lock_val "1048576" "/proc/sys/fs/inotify/max_user_watches"
  _uperf_lock_val "1024" "/proc/sys/fs/inotify/max_user_instances"

  # busybox 符号链接
  [ -x "$UPERF_BUSYBOX" ] && "$UPERF_BUSYBOX" --install -s "$UPERF_DIR/bin/busybox" 2>/dev/null

  # vtools 兼容：/data/powercfg* 三个文件
  if [ -f "$UPERF_DIR/script/vtools_powercfg.sh" ]; then
    cp -af "$UPERF_DIR/script/vtools_powercfg.sh" /data/powercfg.sh 2>/dev/null
    cp -af "$UPERF_DIR/script/vtools_powercfg.sh" /data/powercfg-base.sh 2>/dev/null
    cp -af "$UPERF_DIR/script/powercfg.json" /data/powercfg.json 2>/dev/null
    chmod 0755 /data/powercfg.sh /data/powercfg-base.sh 2>/dev/null
    echo "sh $UPERF_DIR/script/powercfg_main.sh \"\$1\"" >> /data/powercfg.sh 2>/dev/null
  fi

  # 开机初始化（原版 initsvc.sh 顺序）
  [ -f "$UPERF_DIR/script/powercfg_once.sh" ] && sh "$UPERF_DIR/script/powercfg_once.sh" >/dev/null 2>&1
  [ -f "$UPERF_DIR/script/platform_special.sh" ] && sh "$UPERF_DIR/script/platform_special.sh" >/dev/null 2>&1
  [ -f "$UPERF_DIR/script/miui_migt.sh" ] && sh "$UPERF_DIR/script/miui_migt.sh" >/dev/null 2>&1

  # 日志轮转（沿用原版 libuperf.sh）
  [ -f "$UPERF_USER_PATH/uperf_log.txt" ] && mv -f "$UPERF_USER_PATH/uperf_log.txt" "$UPERF_USER_PATH/uperf_log.txt.bak" 2>/dev/null

  # 后台启动守护进程
  ("$UPERF_DIR/bin/uperf" "$UPERF_USER_PATH/uperf.json" -o "$UPERF_USER_PATH/uperf_log.txt" >/dev/null 2>&1 &)
  return 0
}

# 档位 → uperf 模式映射（uperf 内置模式只有 balance / powersave / performance / fast）
uperf_mode_of() {
  case "$1" in
    balanced)    printf 'balance' ;;
    powersave)   printf 'powersave' ;;
    performance) printf 'performance' ;;
    gaming)      printf 'fast' ;;
    fast|balance|powersave|performance) printf '%s' "$1" ;;
    *)           printf 'balance' ;;
  esac
}

UPERF_MODE_FILE="$UPERF_USER_PATH/cur_powermode.txt"

# 同步切换模式：切档时把 uperf 的运行模式一起切过去，并回读确认。
#   uperf_sync_profile <档位> [强制模式]
# 行为：
#   - 总开关 off：不动 uperf；
#   - 守护没跑但配置为 on：先拉起再切（最多等 3 秒），避免"切了档模式却没变"；
#   - 游戏进行中：固定 fast，档位切换只记录，退出游戏时由 gamefps 再同步；
#   - 写完回读，失败只记 warn，不影响其余档位参数。
uperf_sync_profile() {
  usp_profile="${1:-$NETOPT_PROFILE}"
  usp_force="${2:-}"
  [ "${NETOPT_UPERF:-off}" = "on" ] || return 0

  if [ -n "$usp_force" ]; then
    usp_mode=$(uperf_mode_of "$usp_force")
    usp_note="（显式指定）"
  else
    usp_mode=$(uperf_mode_of "$usp_profile")
    usp_note=""
    if [ -f "$NETOPT_DATA/game.mode" ] && [ "$usp_mode" != "fast" ]; then
      usp_mode=fast
      usp_note="（游戏进行中保持 fast）"
    fi
  fi

  if [ ! -f "$UPERF_USER_PATH/uperf.json" ]; then
    log_debug "Uperf: 未找到 $UPERF_USER_PATH/uperf.json，跳过模式同步"
    return 2
  fi

  # 竞技档锁频期间 uperf 是被主动挂起的，这里只预写模式，不要把它拉起来
  if [ -f "$NETOPT_DATA/uperf.suspended" ]; then
    mkdir -p "$UPERF_USER_PATH" 2>/dev/null
    printf '%s\n' "$usp_mode" > "$UPERF_MODE_FILE" 2>/dev/null
    log_debug "Uperf: 竞技档锁频期间保持挂起，仅预写模式 $usp_mode"
    return 0
  fi

  if ! uperf_running; then
    if [ ! -x "$UPERF_DIR/bin/uperf" ]; then
      mkdir -p "$UPERF_USER_PATH" 2>/dev/null
      printf '%s\n' "$usp_mode" > "$UPERF_MODE_FILE" 2>/dev/null
      log_debug "Uperf: 守护二进制缺失，仅预写模式 $usp_mode"
      return 2
    fi
    log "Uperf: 守护未运行，按配置拉起后再同步模式"
    uperf_start >/dev/null 2>&1
    usp_wait=0
    while ! uperf_running; do
      usp_wait=$((usp_wait + 1))
      [ "$usp_wait" -ge 6 ] && break
      sleep 0.5 2>/dev/null || sleep 1
    done
    if ! uperf_running; then
      # 守护没起来时仍写入模式文件：下次 uperf 启动会按该文件进入对应模式
      mkdir -p "$UPERF_USER_PATH" 2>/dev/null
      printf '%s\n' "$usp_mode" > "$UPERF_MODE_FILE" 2>/dev/null
      log_warn "Uperf: 守护启动失败，已预写模式 $usp_mode（启动后生效）"
      return 3
    fi
  fi

  mkdir -p "$UPERF_USER_PATH" 2>/dev/null
  usp_old=$(cat "$UPERF_MODE_FILE" 2>/dev/null)
  if [ "$usp_old" = "$usp_mode" ]; then
    log "Uperf: 模式已是 $usp_mode，无需切换"
    return 0
  fi
  printf '%s\n' "$usp_mode" > "$UPERF_MODE_FILE" 2>/dev/null
  usp_now=$(cat "$UPERF_MODE_FILE" 2>/dev/null)
  if [ "$usp_now" = "$usp_mode" ]; then
    log "Uperf: 模式 ${usp_old:-无} -> $usp_mode（档位 $usp_profile${usp_note}）"
    return 0
  fi
  log_warn "Uperf: 模式写入 $usp_mode 未生效（当前: ${usp_now:-空}）"
  return 1
}

# 兼容旧接口：等价于同步一次当前档位
uperf_set_profile() {
  uperf_sync_profile "$1"
}

uperf_status() {
  _up_cfg="$(get_config_name "$(getprop ro.board.platform 2>/dev/null)")"
  if [ "$_up_cfg" = "unsupported" ] || [ -z "$_up_cfg" ]; then
    _up_cfg="$(get_config_name "$(getprop ro.product.board 2>/dev/null)")"
  fi
  if [ "$_up_cfg" = "unsupported" ] || [ -z "$_up_cfg" ]; then
    _up_cfg="none"
  fi
  _up_mode="none"
  if [ -f "$UPERF_USER_PATH/cur_powermode.txt" ]; then
    _up_mode="$(cat "$UPERF_USER_PATH/cur_powermode.txt" 2>/dev/null)"
    [ -z "$_up_mode" ] && _up_mode="none"
  fi
  if uperf_running; then
    echo "running=1"
  else
    echo "running=0"
  fi
  echo "config=$_up_cfg"
  echo "powermode=$_up_mode"
  echo "modefile=$(cat "$UPERF_MODE_FILE" 2>/dev/null)"
}