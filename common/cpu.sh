#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 调度与频率调优库：CPU 变频策略、GPU 频率档、任务提升参数、内核调度开关
#
# 参考依据：从「电量和性能」与「安全服务」的本地策略库中读出的调校逻辑——
#   1) 省电侧走"降上限不锁低频 + 收紧后台唤醒"的路子（对应其省电模式的
#      帧率分组、后台冻结/延迟、传感器与定位延迟策略）；
#   2) 性能侧走"抬下限 + 放开 boost"的路子（对应其场景分组里
#      游戏/相机场景不降频、温控等级到 42℃ 才开始收力的阈值设计）。
# 落到运行时就是三件事：变频上下限、GPU 频率档与任务提升，全部可回滚。
#
# 原则：
#   - 只写存在的节点，机型没有就跳过；
#   - 每次写入前记录原值到 backup/cpu.bak，切档或 reset 时按记录还原；
#   - 上限按 cpuinfo_max_freq 的百分比换算，不写死数字，换机型也不用改。

[ -n "${CPU_LOADED:-}" ] && return 0
CPU_LOADED=1

CPU_BAK="$BACKUP_DIR/cpu.bak"

# 节点根目录：真机默认 /sys 与 /proc，离线回归时可用环境变量指向伪造目录
CPU_SYS_ROOT="${CPU_SYS_ROOT:-/sys}"
CPU_PROC_ROOT="${CPU_PROC_ROOT:-/proc}"

# ---------------------------------------------------------------- 节点读写

cpu_node_backup_once() {
  cnb_path="$1"
  ensure_dirs
  [ -f "$CPU_BAK" ] && grep -qF "$cnb_path|" "$CPU_BAK" 2>/dev/null && return 0
  cnb_val=$(cat "$cnb_path" 2>/dev/null)
  printf '%s|%s\n' "$cnb_path" "$cnb_val" >> "$CPU_BAK" 2>/dev/null
  return 0
}

# 按 backup/cpu.bak 的记录恢复单个节点（恢复后删除该条，避免重复写）
# 读取某个节点被模块改动前的原值（用于按百分比限频时的基准），没有记录返回空
cpu_node_bak_get() {
  cnbg_path="$1"
  [ -f "$CPU_BAK" ] || return 0
  cnbg_line=$(grep -F "$cnbg_path|" "$CPU_BAK" 2>/dev/null | head -n 1)
  [ -n "$cnbg_line" ] || return 0
  printf '%s' "${cnbg_line#*|}"
}

cpu_node_restore_from_bak() {
  cnrb_path="$1"
  [ -f "$CPU_BAK" ] || return 0
  [ -e "$cnrb_path" ] || return 0
  cnrb_line=$(grep -F "$cnrb_path|" "$CPU_BAK" 2>/dev/null | head -n 1)
  [ -n "$cnrb_line" ] || return 0
  cnrb_val=${cnrb_line#*|}
  [ -n "$cnrb_val" ] || return 0
  { printf '%s\n' "$cnrb_val" > "$cnrb_path"; } 2>/dev/null || true
  grep -vF "$cnrb_path|" "$CPU_BAK" > "$CPU_BAK.tmp" 2>/dev/null
  mv "$CPU_BAK.tmp" "$CPU_BAK" 2>/dev/null
  log "恢复 $cnrb_path = $cnrb_val"
  return 0
}

# 写节点并回读校验；节点不存在或只读都不报错，只记日志。
# 支持小的写入抖动（部分内核写入后回读有延迟）与一次性重试。
cpu_node_write() {
  cnw_path="$1"
  cnw_val="$2"
  [ -e "$cnw_path" ] || { log "跳过 $cnw_path：节点不存在"; return 0; }
  cnw_old=$(cat "$cnw_path" 2>/dev/null)
  [ "$cnw_old" = "$cnw_val" ] && return 0
  cpu_node_backup_once "$cnw_path"
  cnw_new=""
  cnw_try=0
  while [ "$cnw_try" -lt 3 ]; do
    cnw_try=$((cnw_try + 1))
    { printf '%s\n' "$cnw_val" > "$cnw_path"; } 2>/dev/null || true
    cnw_new=$(cat "$cnw_path" 2>/dev/null)
    [ "$cnw_new" = "$cnw_val" ] && break
    sleep 0.05 2>/dev/null || true
  done
  if [ "$cnw_new" = "$cnw_val" ]; then
    log "OK   $cnw_path = $cnw_new (原值: $cnw_old)"
  else
    log "FAIL $cnw_path 写 $cnw_val 未生效（当前: $cnw_new）"
  fi
  return 0
}

# 按记录逐条还原，成功还原后清空记录
cpu_restore_all() {
  [ -f "$CPU_BAK" ] || return 0
  while IFS='|' read -r cra_path cra_val || [ -n "$cra_path" ]; do
    [ -n "$cra_path" ] || continue
    [ -e "$cra_path" ] || continue
    { printf '%s\n' "$cra_val" > "$cra_path"; } 2>/dev/null || true
  done < "$CPU_BAK"
  : > "$CPU_BAK" 2>/dev/null
  log "调度参数已还原"
  return 0
}

# ---------------------------------------------------------------- CPU

# 按 CPU 可用频率表取档：返回 <= 目标值的最高可用频率（kHz）。
# 内核只接受 scaling_available_frequencies 里的档位，直接写中间值会被拒绝——
# 这是天玑/骁龙都存在的限制，真机上表现为「写 2400000 未生效（当前: 1400000）」。
cpu_hw_max() {
  chm_pol="$1"
  chm_hw=$(cat "$chm_pol/cpuinfo_max_freq" 2>/dev/null)
  case "$chm_hw" in
    ''|*[!0-9]*)
      chm_hw=$(cat "$chm_pol/scaling_available_frequencies" 2>/dev/null \
        | tr ' \t' '\n\n' | awk '$1+0>0 && $1+0>m {m=$1+0} END {if (m>0) print m}')
      ;;
  esac
  case "$chm_hw" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$chm_hw"
}

cpu_pick_freq() {
  cpf_pol="$1"
  cpf_target="$2"
  cpf_list=$(cat "$cpf_pol/scaling_available_frequencies" 2>/dev/null)
  case "$cpf_list" in ''|*[!0-9\ ]*)
    # scaling_available_frequencies 缺失或非法：按 cpuinfo_max_freq 回退
    cpf_hw=$(cat "$cpf_pol/cpuinfo_max_freq" 2>/dev/null)
    case "$cpf_hw" in ''|*[!0-9]*)
      # cpuinfo_max_freq 也不可用，返回 target 或 0 避免空值写入
      printf '%s' "${cpf_target:-0}"
      return 0
    ;; esac
    # target 为空或 0 时回退到 max_freq
    case "$cpf_target" in ''|0) printf '%s' "$cpf_hw"; return 0 ;; esac
    # target 超过 max_freq 时钳制到 max_freq
    [ "$cpf_target" -gt "$cpf_hw" ] 2>/dev/null && { printf '%s' "$cpf_hw"; return 0; }
    printf '%s' "$cpf_target"
    return 0
  ;; esac
  cpf_best=0
  for cpf_f in $cpf_list; do
    case "$cpf_f" in ''|*[!0-9]*) continue ;; esac
    if [ "$cpf_f" -le "$cpf_target" ] && [ "$cpf_f" -gt "$cpf_best" ]; then
      cpf_best=$cpf_f
    fi
  done
  if [ "$cpf_best" -gt 0 ]; then
    printf '%s' "$cpf_best"
  else
    # 目标低于最小档时取最小档，避免写 0 被拒
    cpf_min=0
    for cpf_f in $cpf_list; do
      case "$cpf_f" in ''|*[!0-9]*) continue ;; esac
      if [ "$cpf_min" -eq 0 ] || [ "$cpf_f" -lt "$cpf_min" ]; then cpf_min=$cpf_f; fi
    done
    [ "$cpf_min" -gt 0 ] && printf '%s' "$cpf_min" || printf '%s' "$cpf_target"
  fi
  return 0
}

# 先切策略，再调上下限。
# 顺序：先写上限再写下限（避免写好下限后 min>max 被内核拒绝）；
# 写入值从 scaling_available_frequencies 取最近档位（天玑/骁龙都只认档位表）；
# 若下限高于当前可写上限，自动钳制到上限（防止“要求太高直接被拒”）。
cpu_apply_freqs() {
  caf_gov="$1"
  caf_max_pct="$2"
  caf_min_pct="$3"
  caf_quiet="$4"
  caf_list=""
  if command -v hw_policy_dirs >/dev/null 2>&1; then
    caf_list=$(hw_policy_dirs 2>/dev/null)
  fi
  [ -n "$caf_list" ] || caf_list=$(ls -d "$CPU_SYS_ROOT"/devices/system/cpu/cpufreq/policy* 2>/dev/null)
  caf_total=$(printf '%s\n' "$caf_list" | grep -c . 2>/dev/null)
  for caf_pol in $caf_list; do
    [ -d "$caf_pol" ] || continue
    caf_hw=$(cpu_hw_max "$caf_pol")
    case "$caf_hw" in ''|*[!0-9]*) continue ;; esac

    if [ -n "$caf_gov" ] && [ -f "$caf_pol/scaling_available_governors" ]; then
      case " $(cat "$caf_pol/scaling_available_governors" 2>/dev/null) " in
        *" $caf_gov "*) cpu_node_write "$caf_pol/scaling_governor" "$caf_gov" ;;
        *) log "跳过 $(basename "$caf_pol")：不支持 $caf_gov 策略" ;;
      esac
    fi

    # 上限：先写
    if [ -n "$caf_max_pct" ]; then
      caf_maxv=$((caf_hw * caf_max_pct / 100))
      caf_maxv=$(cpu_pick_freq "$caf_pol" "$caf_maxv")
      cpu_node_write "$caf_pol/scaling_max_freq" "$caf_maxv"
      # 上限被钳制时（厂商限制），回读实际值作为后续下限的参考
      caf_actual_max=$(cat "$caf_pol/scaling_max_freq" 2>/dev/null)
    else
      cpu_node_restore_from_bak "$caf_pol/scaling_max_freq"
      caf_actual_max=$(cat "$caf_pol/scaling_max_freq" 2>/dev/null)
    fi

    # 下限：后写；取可用档位，且不超过当前可写上限
    if [ -n "$caf_min_pct" ]; then
      caf_minv=$((caf_hw * caf_min_pct / 100))
      caf_minv=$(cpu_pick_freq "$caf_pol" "$caf_minv")
      caf_ceil=$caf_actual_max
      case "$caf_ceil" in ''|*[!0-9]*) caf_ceil=$caf_hw ;; esac
      if [ "$caf_minv" -gt "$caf_ceil" ]; then
        caf_minv=$(cpu_pick_freq "$caf_pol" "$caf_ceil")
        log "下限 ${caf_minv}kHz 钳制到上限 ${caf_ceil}kHz"
      fi
      cpu_node_write "$caf_pol/scaling_min_freq" "$caf_minv"
    else
      # 档位没有下限要求（均衡/省电）：把上一档抬起的下限还原，
      # 否则竞技档留下的 65% 下限会顶住新档位的上限，频率被夹在一条线上
      cpu_node_restore_from_bak "$caf_pol/scaling_min_freq"
    fi
  done
  [ "$caf_quiet" = "quiet" ] || log "CPU 策略=${caf_gov:-保持} 上限=${caf_max_pct:-100}% 下限=${caf_min_pct:-0}%（共 ${caf_total:-0} 个策略组）"
  return 0
}

# ---------------------------------------------------------------- GPU（骁龙 Adreno / 天玑 Mali 通吃）

# 探测 GPU 控制节点：返回「找到的目录」，找不到返回空
# 优先级：新内核 devfreq → kgsl（老骁龙）→ 天玑 Mali（mtk_gpu / ged）
gpu_probe_dir() {
  cgp_candidates="
$CPU_SYS_ROOT/class/devfreq/0a500000.gpu
$CPU_SYS_ROOT/class/devfreq/13000000.mali
$CPU_SYS_ROOT/class/devfreq/14ac0000.gpu
$CPU_SYS_ROOT/class/devfreq/gpufreq
$CPU_SYS_ROOT/class/kgsl/kgsl-3d0
$CPU_SYS_ROOT/class/misc/mali0/device
$CPU_SYS_ROOT/kernel/mali
$CPU_SYS_ROOT/class/ged/ged_gpu_dir
$CPU_SYS_ROOT/kernel/gpu
$CPU_SYS_ROOT/kernel/mali
"
  # 先按名字扫全部 devfreq：gpu / mali / kgsl / g3d / gpufreq / adreno 都算，
  # 不写死某个 SoC 的节点名；再退回下面各家固定位置
  for cgp_d in $CPU_SYS_ROOT/class/devfreq/*; do
    [ -d "$cgp_d" ] || continue
    [ -f "$cgp_d/max_freq" ] || [ -f "$cgp_d/cur_freq" ] || continue
    case "$(basename "$cgp_d" | tr 'A-Z' 'a-z')" in
      *gpu*|*mali*|*kgsl*|*g3d*|*gpufreq*|*adreno*) echo "$cgp_d"; return 0 ;;
    esac
  done
  for cgp_d in $cgp_candidates; do
    [ -d "$cgp_d" ] && { echo "$cgp_d"; return 0; }
  done
  return 0
}

# 天玑游戏加速：MTK GED / Mali 参数，存在才写，写前备份可还原
cpu_apply_mtk_boost() {
  amb_on="$1"
  amb_nodes="$CPU_SYS_ROOT/kernel/ged/hal/gpu_boost_level $CPU_SYS_ROOT/module/ged/parameters/boost_gpu_enable $CPU_SYS_ROOT/module/ged/parameters/gx_game_mode $CPU_SYS_ROOT/module/ged/parameters/gx_boost_on"
  if [ "$amb_on" = "1" ]; then
    for amb_n in $amb_nodes; do
      [ -e "$amb_n" ] && cpu_node_write "$amb_n" 1
    done
  else
    # 从高性能档切回均衡/省电时，把加速开关恢复原值
    for amb_n in $amb_nodes; do
      [ -e "$amb_n" ] && cpu_node_restore_from_bak "$amb_n"
    done
  fi
  return 0
}

# GPU 的硬件标称上限频率：取 available_frequencies 的最大项。
# 旧实现直接读 max_freq 再写回 max_freq——省电档已经把 max_freq 压低之后，
# 这一读一写等于把"被压过的值"原样写回去，游戏满血 / 性能档对 GPU 完全没生效。
gpu_hw_max_freq() {
  ghm_dir="$1"
  [ -d "$ghm_dir" ] || return 1
  ghm_list=$(cat "$ghm_dir/available_frequencies" 2>/dev/null)
  [ -n "$ghm_list" ] || return 1
  ghm_max=$(printf '%s' "$ghm_list" | tr ' \t' '\n\n' | awk '$1+0>0 && $1+0>m {m=$1+0} END {if (m>0) print m}')
  case "$ghm_max" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$ghm_max"
  return 0
}

# GPU 频率接口解析：输出 "上限节点|下限节点|类型|频率表目录"
# 不同平台的写入口不同，先认 devfreq，再认 MTK 的 gpu_max_clock、老 kgsl 的 pwrlevel，
# 最后才用 /proc/gpufreq 的 opp_freq；任一层拿不到就交给下一层，不再写死骁龙路径。
gpu_resolve_iface() {
  gri_dir="$1"
  [ -n "$gri_dir" ] || return 1
  for gri_d in "$gri_dir" "$gri_dir/devfreq"; do
    if [ -f "$gri_d/max_freq" ]; then
      printf '%s|%s|%s|%s\n' "$gri_d/max_freq" "$gri_d/min_freq" devfreq "$gri_d"
      return 0
    fi
  done
  if [ -f "$gri_dir/gpu_max_clock" ] || [ -f "$gri_dir/max_clock" ]; then
    gri_max="$gri_dir/gpu_max_clock"; [ -f "$gri_max" ] || gri_max="$gri_dir/max_clock"
    gri_min="$gri_dir/gpu_min_clock"; [ -f "$gri_min" ] || gri_min="$gri_dir/min_clock"
    printf '%s|%s|%s|%s\n' "$gri_max" "$gri_min" clock "$gri_dir"
    return 0
  fi
  if [ -f "$gri_dir/max_pwrlevel" ]; then
    printf '%s|%s|%s|%s\n' "$gri_dir/max_pwrlevel" "$gri_dir/min_pwrlevel" pwrlevel "$gri_dir"
    return 0
  fi
  if [ -f "$HW_PROC_ROOT/gpufreq/gpufreq_opp_freq" ]; then
    printf '%s||%s|%s\n' "$HW_PROC_ROOT/gpufreq/gpufreq_opp_freq" oppfreq "$HW_PROC_ROOT/gpufreq"
    return 0
  fi
  return 1
}

# GPU 硬件标称上限：优先 available_frequencies，其次节点当前上限
gpu_hw_of() {
  gho_dir="$1"
  gho_path="$2"
  gho_hw=$(gpu_hw_max_freq "$gho_dir" 2>/dev/null)
  # 没有频率表时，基准优先取"模块第一次改动前记录的原值"。
  # 直接拿当前上限当基准会让省电档反复按百分比收敛（60% × 60%），越切越低。
  case "$gho_hw" in
    ''|*[!0-9]*) gho_hw=$(cpu_node_bak_get "$gho_path" 2>/dev/null) ;;
  esac
  case "$gho_hw" in
    ''|*[!0-9]*) gho_hw=$(cat "$gho_path" 2>/dev/null) ;;
  esac
  case "$gho_hw" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s' "$gho_hw"
}

cpu_apply_gpu() {
  cag_gov="$1"
  cag_maxlvl="$2"
  cag_minlvl="$3"
  cag_force="$4"
  cag_pct="$5"
  cag_minpct="$6"

  # 天玑 GED 加速开关：高性能档打开，均衡/省电恢复原值
  cpu_apply_mtk_boost "$cag_force"

  cag_dir=""
  command -v hw_gpu_dir >/dev/null 2>&1 && cag_dir=$(hw_gpu_dir 2>/dev/null)
  [ -n "$cag_dir" ] || cag_dir=$(gpu_probe_dir 2>/dev/null)
  [ -n "$cag_dir" ] || { log "GPU 节点不存在，跳过 GPU 调优"; return 0; }

  cag_iface=$(gpu_resolve_iface "$cag_dir" 2>/dev/null)
  if [ -z "$cag_iface" ]; then
    log "GPU 节点不可调频（$cag_dir），跳过 GPU 调优"
    return 0
  fi
  IFS='|' read -r cag_maxp cag_minp cag_kind cag_base_dir <<EOF
$cag_iface
EOF

  # 1) 调度器：只在节点支持时写，避免无效写入被内核吞掉还以为成功
  if [ -n "$cag_gov" ]; then
    for cag_gp in "$cag_dir/devfreq/governor" "$cag_dir/governor"; do
      [ -f "$cag_gp" ] || continue
      cag_avail=$(cat "$(dirname "$cag_gp")/available_governors" 2>/dev/null)
      if [ -n "$cag_avail" ]; then
        case " $cag_avail " in
          *" $cag_gov "*) cpu_node_write "$cag_gp" "$cag_gov" ;;
          *)
            cag_picked=""
            for cag_c in performance simple_ondemand ondemand; do
              case " $cag_avail " in
                *" $cag_c "*) cag_picked="$cag_c"; break ;;
              esac
            done
            if [ -n "$cag_picked" ]; then
              log "GPU 调度器 $cag_gov 不可用，改用 $cag_picked"
              cpu_node_write "$cag_gp" "$cag_picked"
            else
              log "跳过 GPU 策略：$(basename "$cag_gp") 未提供 $cag_gov（有：$cag_avail）"
            fi
            ;;
        esac
      else
        cpu_node_write "$cag_gp" "$cag_gov"
      fi
    done
  fi

  # 2) 旧接口遗留的强制供电位一律还原
  for cag_fc in "$cag_dir/force_clk_on" "$cag_dir/force_bus_on" "$cag_dir/force_rail_on"; do
    [ -f "$cag_fc" ] && cpu_node_restore_from_bak "$cag_fc"
  done

  # 3) pwrlevel 老 kgsl：按档位换算，0 最快
  if [ "$cag_kind" = "pwrlevel" ]; then
    cag_num=$(cat "$cag_dir/num_pwrlevels" 2>/dev/null)
    case "$cag_num" in ''|*[!0-9]*) cag_num=0 ;; esac
    if [ -n "$cag_pct" ] && [ "$cag_num" -gt 0 ]; then
      case "$cag_pct" in
        ''|*[!0-9]*) : ;;
        *) [ "$cag_pct" -lt 100 ] && cag_maxlvl=$(( ((cag_num - 1) * (100 - cag_pct) + 50) / 100 )) ;;
      esac
    fi
    if [ -n "$cag_maxlvl" ] && [ "$cag_num" -gt 0 ]; then
      case "$cag_maxlvl" in
        *[!0-9]*) : ;;
        *)
          [ "$cag_maxlvl" -ge "$cag_num" ] && cag_maxlvl=$((cag_num - 1))
          cpu_node_write "$cag_maxp" "$cag_maxlvl"
          ;;
      esac
    elif [ "$cag_force" = "1" ]; then
      cpu_node_write "$cag_maxp" 0
    else
      cpu_node_restore_from_bak "$cag_maxp"
    fi
    if [ -n "$cag_minlvl" ]; then
      cpu_node_write "$cag_minp" "$cag_minlvl"
    else
      cpu_node_restore_from_bak "$cag_minp"
    fi
    log "GPU(pwrlevel) 策略=${cag_gov:-保持} 上限档=${cag_maxlvl:-默认} 下限档=${cag_minlvl:-默认}"
    return 0
  fi

  # 4) MTK /proc/gpufreq：写具体频率会锁死变频，只在省电档用，其余写 0 解锁
  if [ "$cag_kind" = "oppfreq" ]; then
    case "$cag_pct" in
      ''|*[!0-9]*) printf '0\n' > "$cag_maxp" 2>/dev/null || true ;;
      *)
        if [ "$cag_pct" -ge 100 ]; then
          printf '0\n' > "$cag_maxp" 2>/dev/null || true
        else
          cag_hw=$(gpu_hw_of "$cag_base_dir" "$cag_maxp")
          case "$cag_hw" in
            ''|*[!0-9]*) : ;;
            *) printf '%s\n' $((cag_hw * cag_pct / 100)) > "$cag_maxp" 2>/dev/null || true ;;
          esac
        fi
        ;;
    esac
    log "GPU(gpufreq) 上限=${cag_pct:-默认}%"
    return 0
  fi

  # 5) devfreq / gpu_max_clock：统一按百分比限上限，下限按 minpct 或还原
  cag_hw=$(gpu_hw_of "$cag_base_dir" "$cag_maxp")
  case "$cag_hw" in
    ''|*[!0-9]*) cag_hw="" ;;
  esac

  if [ -n "$cag_hw" ]; then
    case "$cag_pct" in
      ''|*[!0-9]*)
        if [ "$cag_force" = "1" ]; then
          cpu_node_write "$cag_maxp" "$cag_hw"
        else
          cpu_node_restore_from_bak "$cag_maxp"
        fi
        ;;
      *)
        if [ "$cag_pct" -lt 100 ]; then
          cag_cap=$((cag_hw * cag_pct / 100))
          cag_lo=$(cat "$cag_minp" 2>/dev/null)
          case "$cag_lo" in ''|*[!0-9]*) cag_lo=0 ;; esac
          [ "$cag_cap" -lt "$cag_lo" ] && cag_cap=$cag_lo
          cpu_node_write "$cag_maxp" "$cag_cap"
        elif [ "$cag_force" = "1" ]; then
          # 竞技档明确要求 GPU 不降档：写到硬件标称上限，让 governor 有完整档位可用
          cpu_node_write "$cag_maxp" "$cag_hw"
        else
          # 其余 100% 档不写硬件标称：厂商可能有自己的散热/功耗墙，
          # 只还原被本模块压过的值，避免写超标称被内核拒绝
          cpu_node_restore_from_bak "$cag_maxp"
        fi
        ;;
    esac
  fi

  # 下限：竞技/性能档抬 GPU 下限提帧率；其余档还原上一档抬起的下限
  if [ -n "$cag_minp" ]; then
    case "$cag_minpct" in
      ''|*[!0-9]*)
        cpu_node_restore_from_bak "$cag_minp"
        ;;
      *)
        if [ "$cag_minpct" -gt 0 ] && [ -n "$cag_hw" ]; then
          cag_lo=$((cag_hw * cag_minpct / 100))
          cag_cur_max=$(cat "$cag_maxp" 2>/dev/null)
          case "$cag_cur_max" in
            ''|*[!0-9]*) : ;;
            *) [ "$cag_lo" -gt "$cag_cur_max" ] && cag_lo="$cag_cur_max" ;;
          esac
          cpu_node_write "$cag_minp" "$cag_lo"
        else
          cpu_node_restore_from_bak "$cag_minp"
        fi
        ;;
    esac
  fi

  log "GPU($cag_kind) 节点=$(basename "$cag_base_dir") 策略=${cag_gov:-保持} 上限=${cag_pct:-默认}% 下限=${cag_minpct:-默认}% 硬件=${cag_hw:-?}"
  return 0
}


cpu_apply_sched() {
  cas_umin="$1"
  cas_umax="$2"
  cas_boost="$3"
  # sched_util_clamp_max 是"全局算力上限"：写成 768 等于把所有任务的可用算力
  # 压到 75%，重载场景（游戏、大型应用切换）会直接顶到天花板，表现为一卡一卡。
  # 因此只在档位明确要求时才下调；档位不再要求时显式还原，避免上一档残留。
  if [ -n "$cas_umax" ]; then
    cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" "$cas_umax"
  else
    cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max"
  fi
  if [ -n "$cas_umin" ]; then
    cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min" "$cas_umin"
    cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min_rt_default" "$cas_umin"
  else
    cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min"
    cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min_rt_default"
  fi
  if [ -n "$cas_boost" ]; then
    cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_boost" "$cas_boost"
  fi
  return 0
}

# ---------------------------------------------------------------- 游戏帧率联动

# cpu_game_boost_apply <cpu_min_pct> <gpu_min_pct>：进游戏时把频率下限抬起来。
# 只动 scaling_min_freq / devfreq min_freq，写前自动备份，退出游戏精确还原；
# 不动 max 与 governor，避免和 Uperf 的动态策略互相覆盖。
cpu_game_boost_apply() {
  cgb_cpu="${1:-50}"
  cgb_gpu="${2:-0}"
  case "$cgb_cpu" in ''|*[!0-9]*) cgb_cpu=50 ;; esac

  for cgb_pol in "$CPU_SYS_ROOT"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$cgb_pol" ] || continue
    cgb_max=$(cat "$cgb_pol/cpuinfo_max_freq" 2>/dev/null)
    cgb_low=$(cat "$cgb_pol/cpuinfo_min_freq" 2>/dev/null)
    case "$cgb_max" in ''|*[!0-9]*) continue ;; esac
    cgb_target=$((cgb_max * cgb_cpu / 100))
    case "$cgb_low" in ''|*[!0-9]*) : ;; *) [ "$cgb_target" -lt "$cgb_low" ] && cgb_target="$cgb_low" ;; esac
    cpu_node_write "$cgb_pol/scaling_min_freq" "$cgb_target"
  done

  case "$cgb_gpu" in ''|*[!0-9]*) return 0 ;; esac
  [ "$cgb_gpu" -gt 0 ] || return 0
  for cgb_df in "$CPU_SYS_ROOT"/class/devfreq/*; do
    [ -d "$cgb_df" ] || continue
    case "$cgb_df" in
      *[Gg][Pp][Uu]*|*[Mm][Aa][Ll][Ii]*) : ;;
      *) continue ;;
    esac
    cgb_gmax=$(cat "$cgb_df/max_freq" 2>/dev/null)
    case "$cgb_gmax" in ''|*[!0-9]*) continue ;; esac
    cpu_node_write "$cgb_df/min_freq" $((cgb_gmax * cgb_gpu / 100))
  done
  return 0
}

# 该档位是否要求独占调频（profiles/*.conf 里的 sys.lock_freq=1）
cpu_profile_locks_freq() {
  cplf_profile="${1:-$NETOPT_PROFILE}"
  cplf_conf="$NETOPT_MODDIR/profiles/$cplf_profile.conf"
  [ -f "$cplf_conf" ] || return 1
  grep -q '^sys\.lock_freq=1' "$cplf_conf" 2>/dev/null
}

# 全核在线：竞技档需要所有核心参与调度，但部分机型/温控会给游戏下线小核，
# 核心数一变，调度器的算力模型就跟着变，帧率就抖。这里只把 online 打开，
# 由内核决定是否真的能拉起（写不进去就跳过，不报错）。
cpu_all_cores_online() {
  cac_cpu_root="$CPU_SYS_ROOT/devices/system/cpu"
  cac_present=$(cat "$cac_cpu_root/present" 2>/dev/null)
  case "$cac_present" in ''|*[!0-9,-]*) return 0 ;; esac
  cac_expanded=""
  for cac_seg in $(printf '%s' "$cac_present" | tr ',' ' '); do
    case "$cac_seg" in
      *-*)
        cac_a=${cac_seg%-*}; cac_b=${cac_seg#*-}
        case "$cac_a$cac_b" in ''|*[!0-9]*) continue ;; esac
        while [ "$cac_a" -le "$cac_b" ]; do
          cac_expanded="$cac_expanded $cac_a"; cac_a=$((cac_a + 1))
        done
        ;;
      *)
        case "$cac_seg" in ''|*[!0-9]*) continue ;; esac
        cac_expanded="$cac_expanded $cac_seg"
        ;;
    esac
  done
  cac_on=0
  for cac_n in $cac_expanded; do
    [ "$cac_n" = "0" ] && continue
    cac_f="$cac_cpu_root/cpu$cac_n/online"
    [ -f "$cac_f" ] || continue
    [ "$(cat "$cac_f" 2>/dev/null | tr -d ' \r\n')" = "1" ] && { cac_on=$((cac_on + 1)); continue; }
    printf '1\n' > "$cac_f" 2>/dev/null && cac_on=$((cac_on + 1)) && log "竞技: 拉起核心 cpu$cac_n"
  done
  log "竞技: 在线核心 $cac_on / $(printf '%s' "$cac_expanded" | wc -w | tr -d ' ')"
  return 0
}

# 锁频到最高：把每个策略组的 scaling_min_freq 拉到与当前 scaling_max_freq 相同。
# 这是"锁频"而不是"提频"：频率不再随负载上下跳，帧时间分布更平，
# 代价是功耗与发热都按满频算——所以只在竞技档与竞技档下的游戏前台使用。
cpu_lock_max_freqs() {
  clm_n=0
  for clm_pol in $(hw_policy_dirs 2>/dev/null); do
    [ -d "$clm_pol" ] || continue
    clm_max=$(cat "$clm_pol/scaling_max_freq" 2>/dev/null)
    case "$clm_max" in ''|*[!0-9]*) continue ;; esac
    clm_min=$(cat "$clm_pol/scaling_min_freq" 2>/dev/null)
    [ "$clm_min" = "$clm_max" ] && { clm_n=$((clm_n + 1)); continue; }
    cpu_node_write "$clm_pol/scaling_min_freq" "$clm_max" && clm_n=$((clm_n + 1))
  done
  log "竞技: 已锁频到最高（$clm_n 个策略组 min=max）"
  return 0
}

# cpu_apply_max_pct <百分比>：按比例重设 CPU 上限（温控分级用），不改下限与策略
cpu_apply_max_pct() {
  cmp_pct="$1"
  case "$cmp_pct" in ''|*[!0-9]*) return 0 ;; esac
  for cmp_pol in $(hw_policy_dirs 2>/dev/null); do
    [ -d "$cmp_pol" ] || continue
    cmp_hw=$(cpu_hw_max "$cmp_pol")
    case "$cmp_hw" in ''|*[!0-9]*) continue ;; esac
    cmp_v=$((cmp_hw * cmp_pct / 100))
    cmp_v=$(cpu_pick_freq "$cmp_pol" "$cmp_v")
    cpu_node_write "$cmp_pol/scaling_max_freq" "$cmp_v"
    # 竞技档是 min=max 的锁频形态，温控把上限压下来时下限必须一起降，
    # 否则内核会把 min 夹到 max（每次都是"抖动一下"），帧率反而更不稳
    cmp_min_now=$(cat "$cmp_pol/scaling_min_freq" 2>/dev/null)
    case "$cmp_min_now" in
      ''|*[!0-9]*) : ;;
      *) [ "$cmp_min_now" -gt "$cmp_v" ] && cpu_node_write "$cmp_pol/scaling_min_freq" "$cmp_v" ;;
    esac
  done
  return 0
}


cpu_game_full_power_apply() {
  # 进游戏：CPU 放开到硬件标称（按统一发现到的所有策略组，兼容老内核）
  for cgp_pol in $(hw_policy_dirs 2>/dev/null); do
    [ -d "$cgp_pol" ] || continue
    cgp_hw=$(cpu_hw_max "$cgp_pol")
    case "$cgp_hw" in ''|*[!0-9]*) continue ;; esac
    cpu_node_write "$cgp_pol/scaling_max_freq" "$cgp_hw"
  done

  # GPU 走统一接口：devfreq 写硬件标称，pwrlevel 写 0，clock 写标称，gpufreq 写 0 解锁
  cgp_gdir=$(hw_gpu_dir 2>/dev/null)
  if [ -n "$cgp_gdir" ]; then
    cgp_if=$(gpu_resolve_iface "$cgp_gdir" 2>/dev/null)
    if [ -n "$cgp_if" ]; then
      IFS='|' read -r cgp_maxp cgp_minp cgp_kind cgp_bbase <<EOF
$cgp_if
EOF
      case "$cgp_kind" in
        pwrlevel) cpu_node_write "$cgp_maxp" 0 ;;
        oppfreq) printf '0\n' > "$cgp_maxp" 2>/dev/null || true ;;
        *)
          cgp_hw=$(gpu_hw_of "$cgp_bbase" "$cgp_maxp")
          [ -n "$cgp_hw" ] && cpu_node_write "$cgp_maxp" "$cgp_hw"
          ;;
      esac
    fi
  fi
  return 0
}

cpu_game_full_power_restore() {
  for cgp_pol in $(hw_policy_dirs 2>/dev/null); do
    [ -d "$cgp_pol" ] || continue
    cpu_node_restore_from_bak "$cgp_pol/scaling_max_freq"
  done
  cgp_gdir=$(hw_gpu_dir 2>/dev/null)
  if [ -n "$cgp_gdir" ]; then
    cgp_if=$(gpu_resolve_iface "$cgp_gdir" 2>/dev/null)
    if [ -n "$cgp_if" ]; then
      IFS='|' read -r cgp_maxp cgp_minp cgp_kind cgp_bbase <<EOF
$cgp_if
EOF
      case "$cgp_kind" in
        oppfreq) printf '0\n' > "$cgp_maxp" 2>/dev/null || true ;;
        *) [ -n "$cgp_maxp" ] && cpu_node_restore_from_bak "$cgp_maxp" ;;
      esac
    fi
  fi
  return 0
}


cpu_game_boost_restore() {
  for cgb_pol in "$CPU_SYS_ROOT"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$cgb_pol" ] || continue
    cpu_node_restore_from_bak "$cgb_pol/scaling_min_freq"
  done
  for cgb_df in "$CPU_SYS_ROOT"/class/devfreq/*; do
    [ -d "$cgb_df" ] || continue
    case "$cgb_df" in
      *[Gg][Pp][Uu]*|*[Mm][Aa][Ll][Ii]*) cpu_node_restore_from_bak "$cgb_df/min_freq" ;;
    esac
  done
  return 0
}

# ---------------------------------------------------------------- 总入口

# 读取档位配置里的 sys.* 键并落地，配置里没有的键就保持系统默认
cpu_apply_profile() {
  cyc_profile="$1"
  cyc_conf="$NETOPT_MODDIR/profiles/$cyc_profile.conf"
  [ -f "$cyc_conf" ] || { log "缺少档位配置 $cyc_conf，跳过调度调优"; return 0; }

  cyc_gov=""; cyc_cmax=""; cyc_cmin=""
  cyc_ggov=""; cyc_gmax=""; cyc_gmin=""; cyc_gforce=""; cyc_gpct=""; cyc_gminpct=""
  cyc_umin=""; cyc_umax=""; cyc_boost=""; cyc_allcores=""; cyc_lock=""

  while IFS= read -r cyc_line || [ -n "$cyc_line" ]; do
    cyc_line=$(printf '%s' "$cyc_line" | tr -d '\r')
    case "$cyc_line" in ''|'#'*) continue ;; esac
    case "$cyc_line" in sys.*=*) : ;; *) continue ;; esac
    cyc_k=${cyc_line%%=*}
    cyc_v=$(printf '%s' "${cyc_line#*=}" | tr -d ' \t')
    case "$cyc_k" in
      sys.cpu_governor)      cyc_gov="$cyc_v" ;;
      sys.cpu_max_pct)       cyc_cmax="$cyc_v" ;;
      sys.cpu_min_pct)       cyc_cmin="$cyc_v" ;;
      sys.gpu_governor)      cyc_ggov="$cyc_v" ;;
      sys.gpu_max_pwrlevel)  cyc_gmax="$cyc_v" ;;
      sys.gpu_min_pwrlevel)  cyc_gmin="$cyc_v" ;;
      sys.gpu_force)         cyc_gforce="$cyc_v" ;;
      sys.gpu_max_pct)       cyc_gpct="$cyc_v" ;;
      sys.gpu_min_pct)       cyc_gminpct="$cyc_v" ;;
      sys.uclamp_min)        cyc_umin="$cyc_v" ;;
      sys.uclamp_max)        cyc_umax="$cyc_v" ;;
      sys.sched_boost)       cyc_boost="$cyc_v" ;;
      sys.cpu_cores_all)     cyc_allcores="$cyc_v" ;;
      sys.lock_freq)         cyc_lock="$cyc_v" ;;
    esac
  done < "$cyc_conf"

  [ -n "$cyc_umin$cyc_umax$cyc_boost" ] && cpu_apply_sched "$cyc_umin" "$cyc_umax" "$cyc_boost"

  # 旧版在省电档写过 sched_util_clamp_max=384、在性能/竞技档写过 clamp_min=512，
  # 这些键新档位不再使用。cpu_apply_sched 的"还原"会把刚备份的旧残留再写回来，
  # 所以要在它之后再兜一次底：clamp_max 低于 1024 一律抬回 1024（系统默认无天花板），
  # clamp_min 在档位没要求时抬回 0，避免上一档的算力地板残留到均衡/省电档。
  if [ -z "$cyc_umax" ]; then
    cyc_umax_now=$(cat "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" 2>/dev/null)
    case "$cyc_umax_now" in
      ''|*[!0-9]*) : ;;
      *) [ "$cyc_umax_now" -lt 1024 ] && cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" 1024 ;;
    esac
  fi
  if [ -z "$cyc_umin" ]; then
    for cyc_uk in sched_util_clamp_min sched_util_clamp_min_rt_default; do
      cyc_umin_now=$(cat "$CPU_PROC_ROOT/sys/kernel/$cyc_uk" 2>/dev/null)
      case "$cyc_umin_now" in
        ''|*[!0-9]*) : ;;
        *) [ "$cyc_umin_now" -gt 0 ] && cpu_node_write "$CPU_PROC_ROOT/sys/kernel/$cyc_uk" 0 ;;
      esac
    done
  fi
  # uperf 动态调度运行时由其接管 CPU/GPU 调频。竞技档是例外：它要的是"频率不动"，
  # 而 uperf 的 fast 档仍是按负载调频，两者必然互相覆盖，最后得到的是抖动的中间态。
  # 所以竞技档（lock_freq=1）下先把 uperf 挂起，静态锁频独占，退出竞技档再拉起。
  cyc_up_susp="$NETOPT_DATA/uperf.suspended"
  if [ "$cyc_lock" = "1" ]; then
    # 标记无条件写：开机流程里 uperf 还没启动，也要让它别被后面的 uperf_start
    # 与 uperf_sync_profile 拉起来，否则"竞技档锁频"会在开机 10 秒后失效
    printf '1' > "$cyc_up_susp" 2>/dev/null
    if command -v uperf_running >/dev/null 2>&1 && uperf_running; then
      command -v uperf_stop >/dev/null 2>&1 && uperf_stop >/dev/null 2>&1
      log "竞技: 已挂起 uperf（锁频需要独占调频，动态调度会在负载低谷把频率压回去）"
    fi
  fi

  # uperf 在跑，且不是"刚从竞技档退出来"（那时标记还在，频率还没还原）→ 交给 uperf
  if command -v uperf_running >/dev/null 2>&1 && uperf_running && [ ! -f "$cyc_up_susp" ]; then
    log "uperf 动态调度运行中，跳过静态 CPU/GPU 频率锁写"
    return 0
  fi
  if [ -n "$cyc_gov$cyc_cmax$cyc_cmin" ]; then
    cpu_apply_freqs "$cyc_gov" "$cyc_cmax" "$cyc_cmin"
  fi
  cpu_apply_gpu "$cyc_ggov" "$cyc_gmax" "$cyc_gmin" "$cyc_gforce" "$cyc_gpct" "$cyc_gminpct"
  # 竞技档：所有核心上线 + 每个策略组 min=max（真正的"拉满且不动"）
  if [ "$cyc_allcores" = "1" ]; then
    cpu_all_cores_online
  fi
  if [ "$cyc_lock" = "1" ]; then
    cpu_lock_max_freqs
    cpu_apply_mtk_boost 1 2>/dev/null
  fi
  # 退出竞技档：频率已经按新档位写好，这时再拉起 uperf 接管，
  # 顺序反了的话 uperf 会先跑起来、静态还原被跳过，竞技档的满频就留在机器上
  if [ "$cyc_lock" != "1" ] && [ -f "$cyc_up_susp" ]; then
    rm -f "$cyc_up_susp" 2>/dev/null
    if [ "${NETOPT_UPERF:-on}" = "on" ] && command -v uperf_start >/dev/null 2>&1; then
      uperf_start >/dev/null 2>&1 && log "已退出竞技档，恢复 uperf 动态调度"
    fi
  fi
  return 0
}
