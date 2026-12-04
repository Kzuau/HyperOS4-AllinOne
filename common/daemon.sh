#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 统一后台守护：模块所有周期性任务（视频适配 / 电池养护 / 参数复核 / 安全查杀 /
# 自更新检查 / 温度兜底）都在这里按分层节奏跑，只有一个进程、一个 sleep。
#
# 旧版是 5 个独立 while 循环各自 sleep，各自 load_config，各自读系统服务：
#   appwatch 每 10s 读 3~4 次 dumpsys、watchdog 每 600s 全量重放档位、
#   av 每 1800s 扫全 /proc、battery 每 60s、updatecheck 每 24h。
# 系统繁忙时这些循环同时压 system_server，binder 线程被占满就会触发
# framework 重启（用户看到的就是"什么都没动也自己重启"）。
#
# 分层节奏：
#   tick  15s ：视频适配检测（只看 /proc）
#   tick  60s ：电池充电上限
#   tick 300s ：内核参数复核 + DNS 复核
#   tick 900s ：显示刷新率 / PowerKeeper / 推送保活补写（只在息屏或非竞技档）
#   1800s     ：安全查杀（按配置间隔）
#   24h       ：自更新检查

[ -n "${DAEMON_LOADED:-}" ] && return 0
DAEMON_LOADED=1

DAEMON_PID_FILE="$NETOPT_DATA/daemon.pid"
DAEMON_LOCK_DIR="$NETOPT_DATA/daemon.lock"
DAEMON_LOG_TAG="daemon"

daemon_pid() {
  cat "$DAEMON_PID_FILE" 2>/dev/null
}

daemon_running() {
  dr_pid=$(daemon_pid)
  case "$dr_pid" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ -d "/proc/$dr_pid" ] || return 1
  dr_stat=$(awk '{print $3}' "/proc/$dr_pid/stat" 2>/dev/null)
  [ "$dr_stat" = "Z" ] && return 1
  return 0
}

daemon_stop() {
  ds_pid=$(daemon_pid)
  case "$ds_pid" in
    ''|*[!0-9]*) : ;;
    *) kill "$ds_pid" 2>/dev/null && log "守护进程已请求退出（pid=$ds_pid）" ;;
  esac
  sleep 1 2>/dev/null || true
  rm -f "$DAEMON_PID_FILE" "$NETOPT_DATA/appwatch.pid" 2>/dev/null
  rm -rf "$DAEMON_LOCK_DIR" 2>/dev/null
  return 0
}

# 单实例后台拉起：daemon_start 只记录“是否真的拉起了一份”，重复调用无副作用。
# 用 $! 记录真实 pid（子 shell 里 $$ 仍然是父进程 pid，不能用来做 pid 文件）。
daemon_start() {
  ensure_dirs
  if daemon_running; then
    return 0
  fi
  if ! mkdir "$DAEMON_LOCK_DIR" 2>/dev/null; then
    dl_pid=$(cat "$DAEMON_LOCK_DIR/pid" 2>/dev/null)
    case "$dl_pid" in
      ''|*[!0-9]*) : ;;
      *) [ -d "/proc/$dl_pid" ] && return 0 ;;
    esac
    rm -rf "$DAEMON_LOCK_DIR" 2>/dev/null
    mkdir "$DAEMON_LOCK_DIR" 2>/dev/null || return 1
  fi
  ( daemon_main ) >/dev/null 2>&1 &
  dm_pid=$!
  printf '%s\n' "$dm_pid" > "$DAEMON_PID_FILE" 2>/dev/null
  printf '%s\n' "$dm_pid" > "$DAEMON_LOCK_DIR/pid" 2>/dev/null
  printf '%s\n' "$dm_pid" > "$NETOPT_DATA/appwatch.pid" 2>/dev/null
  log "统一守护已后台启动（pid=$dm_pid）"
  return 0
}

# 温度兜底：长时间高负载 + 解锁温控时，把强制开轨/GPU 加速这类激进设置收回来
daemon_thermal_guard() {
  dtg_temp=$(battery_temp_c 2>/dev/null)
  case "$dtg_temp" in ''|*[!0-9-]*) return 0 ;; esac

  # 游戏模式：44℃ 起就走分级温控（帧率优先，逐级收功耗），与档位无关
  if [ -f "$NETOPT_DATA/game.mode" ] && command -v gf_thermal_stage >/dev/null 2>&1; then
    # 不管温度高低都交给分级温控：旧版只在 ≥44℃ 调用，
    # 温度回落后没人把阶段降回 0，GPU 下限与 CPU 上限就一直停在限频状态
    gf_thermal_stage "$dtg_temp"
    return 0
  fi

  [ "$dtg_temp" -lt 47 ] 2>/dev/null && return 0
  case "$NETOPT_PROFILE" in
    performance|gaming) : ;;
    *) return 0 ;;
  esac
  log_warn "温度兜底: 电池 ${dtg_temp}℃，收回 GPU 强制加速与频率下限"
  cpu_apply_mtk_boost 0 2>/dev/null
  command -v cpu_game_boost_restore >/dev/null 2>&1 && cpu_game_boost_restore
  for dtg_n in "$CPU_SYS_ROOT/class/kgsl/kgsl-3d0/force_clk_on" \
               "$CPU_SYS_ROOT/class/kgsl/kgsl-3d0/force_bus_on" \
               "$CPU_SYS_ROOT/class/kgsl/kgsl-3d0/force_rail_on"; do
    cpu_node_restore_from_bak "$dtg_n"
  done
  return 0
}

# 重活窗口：显示/保活/PowerKeeper 这类会调用 settings、pm、dumpsys 的补写，
# 只在息屏或非竞技档执行，避免在游戏前台周期性抢系统服务
daemon_heavy_ok() {
  [ -f "$NETOPT_DATA/game.mode" ] && return 1
  case "$NETOPT_PROFILE" in
    gaming|performance) appwatch_screen_on && return 1 ;;
  esac
  return 0
}

daemon_main() {
  dm_start=$(date '+%s' 2>/dev/null)
  case "$dm_start" in ''|*[!0-9]*) dm_start=0 ;; esac
  dm_last_video=0
  dm_last_battery=0
  dm_last_watchdog=0
  dm_last_heavy=0
  dm_last_av=0
  dm_last_uc=0
  dm_last_auto=0
  dm_last_game=0
  dm_last_tg=0
  dm_last_traffic=0
  dm_last_dr=0
  dm_last_bp=0

  log "统一守护启动（pid=$(cat "$DAEMON_PID_FILE" 2>/dev/null)，档位 $NETOPT_PROFILE）"
  trap 'rm -f "$DAEMON_PID_FILE" "$NETOPT_DATA/appwatch.pid"; rm -rf "$DAEMON_LOCK_DIR" 2>/dev/null; exit 0' TERM INT HUP

  while true; do
    # 息屏后没有前台应用可看，也没有触摸可跟：把心跳从 15s 拉到 45s，
    # 唤醒次数降到 1/3，夜里待机不会因为守护自己刷 tick 而掉电。
    # 亮屏恢复 15s，视频/游戏识别延迟不受影响。
    dm_screen=0
    if command -v appwatch_screen_on >/dev/null 2>&1 && appwatch_screen_on; then
      dm_screen=1
    fi
    if [ "$dm_screen" = "1" ]; then
      sleep 15 2>/dev/null || sleep 15
    else
      sleep 45 2>/dev/null || sleep 45
    fi
    load_config

    # 息屏时仍在视频模式：播放已停，但 peak/min 仍钉在最高刷新、
    # sched_util_clamp_min 也被抬高。这里主动退出并还原，避免锁屏后继续耗电。
    if [ "$dm_screen" = "0" ] && [ -f "$NETOPT_DATA/video.mode" ]; then
      command -v appwatch_video_off >/dev/null 2>&1 && appwatch_video_off
      rm -f "$NETOPT_DATA/video.mode" 2>/dev/null
      printf '0' > "$NETOPT_DATA/appwatch.state" 2>/dev/null
      log "视频模式: 已息屏，退出并还原刷新策略"
    fi

    # 守护被关闭/降级时不退出，只做必要的低频维护，避免反复起停
    dm_now=$(date '+%s' 2>/dev/null)
    case "$dm_now" in ''|*[!0-9]*) dm_now=$dm_start ;; esac
    dm_el=$((dm_now - dm_start))

    # 跑满 5 分钟说明这次开机没在早期崩掉：写一个成功标记，
    # 下次开机 boot_guard 看到它就把连续重启计数清零。旧版只看 uptime，
    # 正常开机也 <120s，于是三次正常重启就会误判成"连续崩溃"进安全模式。
    if [ "$dm_ok_stamped" != "1" ] && [ "$dm_el" -ge 300 ]; then
      dm_ok_stamped=1
      cat /proc/sys/kernel/random/boot_id > "$NETOPT_DATA/boot.ok" 2>/dev/null
    fi

    # 游戏识别优先：10 秒一轮，只看 /proc；进游戏拉满帧率，退出还原
    if [ "${NETOPT_GAME_FPS:-on}" = "on" ] && [ $((dm_el - dm_last_game)) -ge 5 ]; then
      dm_last_game=$dm_el
      command -v gf_tick >/dev/null 2>&1 && gf_tick
    fi

    if [ "${NETOPT_APWATCH:-on}" = "on" ] && [ $((dm_el - dm_last_video)) -ge "${NETOPT_APWATCH_INTERVAL:-30}" ]; then
      dm_last_video=$dm_el
      appwatch_tick
    fi

    # 温度墙 20 秒一轮：只读一个 thermal zone 再决定要不要写频率，开销很小
    if [ $((dm_el - dm_last_tg)) -ge 20 ]; then
      dm_last_tg=$dm_el
      command -v tg_tick >/dev/null 2>&1 && tg_tick
    fi

    if [ $((dm_el - dm_last_battery)) -ge 60 ]; then
      dm_last_battery=$dm_el
      case "${NETOPT_CHARGE_LIMIT:-off}" in
        ''|off) : ;;
        *) battery_guard_tick "$NETOPT_CHARGE_LIMIT" ;;
      esac
      command -v charge_boost_tick >/dev/null 2>&1 && charge_boost_tick
      # 临时会话插电窗口：确保 mi_thermald 在跑（充电 HAL 插电瞬间要找它协商，
      # 停着就是崩溃循环 → 整机重启，这是"一插充电器就重启"的第二道保险）
      command -v charge_thermal_rescue >/dev/null 2>&1 && charge_thermal_rescue
      # 息屏满速：息屏 + 插电时把热预算让给充电 IC（降档 + 温度墙 75），
      # 亮屏或拔电立刻恢复原档位；息屏时用户无感，是这个场景独有的红利
      command -v charge_fullspeed_tick >/dev/null 2>&1 && charge_fullspeed_tick
      daemon_thermal_guard
    fi

    # 动态刷新：15 秒一轮，只读一个时间戳文件；游戏/视频模式自动让位
    if command -v dr_tick >/dev/null 2>&1 && [ $((dm_el - dm_last_dr)) -ge 15 ]; then
      dm_last_dr=$dm_el
      dr_tick
    fi

    # 充电旁路：开启时每 60 秒复核一次，防止系统服务把节点改回去
    if command -v bp_tick >/dev/null 2>&1 && [ $((dm_el - dm_last_bp)) -ge 60 ]; then
      dm_last_bp=$dm_el
      bp_tick
    fi

    if [ $((dm_el - dm_last_traffic)) -ge 300 ]; then
      dm_last_traffic=$dm_el
      command -v ds_traffic_sample >/dev/null 2>&1 && ds_traffic_sample
    fi

    # 参数复核：亮屏 5 分钟一次，息屏 15 分钟一次（息屏被系统改回的概率低，
    # 没必要每 5 分钟就叫醒 system_server 重新校验一遍）
    if [ "$dm_screen" = "1" ]; then
      dm_wd_gap=300
    else
      dm_wd_gap=900
    fi
    if [ $((dm_el - dm_last_watchdog)) -ge "$dm_wd_gap" ]; then
      dm_last_watchdog=$dm_el
      watchdog_tick
    fi

    if [ $((dm_el - dm_last_heavy)) -ge 900 ]; then
      dm_last_heavy=$dm_el
      if daemon_heavy_ok; then
        if [ ! -f "$NETOPT_DATA/video.mode" ] && [ ! -f "$NETOPT_DATA/game.mode" ]; then
          refresh_apply "$NETOPT_PROFILE" 2>/dev/null
        fi
        pk_fps_apply "$NETOPT_PROFILE"
        if [ "${NETOPT_PUSH_KEEP:-on}" = "on" ] && command -v push_keep_apply >/dev/null 2>&1; then
          push_keep_apply
        fi
      fi
    fi

    if [ "${NETOPT_AUTOSWITCH:-off}" = "on" ] && [ $((dm_el - dm_last_auto)) -ge 60 ]; then
      dm_last_auto=$dm_el
      # 切档本身是重活（写节点 + 系统调优），放后台跑，不阻塞其它 tick
      command -v autoswitch_check >/dev/null 2>&1 && ( autoswitch_check >/dev/null 2>&1 ) &
    fi

    # 安全查杀要遍历全部 /proc 与已安装包，是模块里最重的一次性任务；
    # 息屏时延后（不更新 last_av），亮屏后再补跑，别在待机时叫醒 CPU
    if [ "${NETOPT_AV:-on}" = "on" ] && [ $((dm_el - dm_last_av)) -ge "${NETOPT_AV_INTERVAL:-1800}" ]; then
      if [ "$dm_screen" = "1" ]; then
        dm_last_av=$dm_el
        av_scan
      fi
    fi

    if [ "${NETOPT_UPDATECHECK:-on}" = "on" ] && [ $((dm_el - dm_last_uc)) -ge 86400 ]; then
      dm_last_uc=$dm_el
      # 结果必须落盘：旧版直接跑 updatecheck_run，输出被 /dev/null 吃掉，
      # 状态文件永远是空的，控制台一直显示"暂无检查记录"
      if command -v updatecheck_run >/dev/null 2>&1; then
        updatecheck_run > "$NETOPT_DATA/updatecheck.state" 2>/dev/null
      fi
    fi

    # 被配置改成 off 的守护任务不再执行，但统一守护本身保持运行
    if [ "$NETOPT_APWATCH" != "on" ] && [ "$NETOPT_AV" != "on" ] && \
       [ "$NETOPT_WATCHDOG" != "on" ] && [ "$NETOPT_CHARGE_LIMIT" = "off" ] && \
       [ "$NETOPT_GAME_FPS" != "on" ] && [ "$NETOPT_AUTOSWITCH" != "on" ] && \
       [ "$NETOPT_UPDATECHECK" != "on" ] && [ "$NETOPT_PUSH_KEEP" != "on" ] && \
       [ "${NETOPT_TG_LIMIT:-off}" = "off" ]; then
      dm_idle=$(( ${dm_idle:-0} + 15 ))
      if [ "${dm_idle:-0}" -ge 1800 ]; then
        log "统一守护空闲 30 分钟（各任务均已关闭），退出以节省资源"
        break
      fi
    else
      dm_idle=0
    fi
  done

  rm -f "$DAEMON_PID_FILE" "$NETOPT_DATA/appwatch.pid" 2>/dev/null
  rm -rf "$DAEMON_LOCK_DIR" 2>/dev/null
  return 0
}
