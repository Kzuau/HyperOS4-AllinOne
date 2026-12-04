# 澎湃OS 4 全能优化

作者：**KzuAU（鱿鱼炖墨汁）**　酷安主页：<https://www.coolapk.com/u/45405128>

把「网络协议栈调优」「Joyose 云控定制」「系统更新屏蔽」合并成一份可直接刷入的模块，配一套重新设计的可视化控制台，全部改动可一键回滚。

不修改系统分区、不改基带固件、不劫持流量，所有改动都是内核运行时参数与系统设置项，**重启即回到系统默认**。

---

## 一、三块能力

| 模块 | 做什么 | 解决什么 |
| --- | --- | --- |
| 网络协议栈 | BBR 拥塞控制 + fq 队列、收发缓冲、TFO、端口回收、粘滞连接、私有 DoT DNS、WiFi 省电、流量节省 | 弱网与丢包下的吞吐、握手与排队延迟、DNS 劫持与解析慢、后台流量偷跑 |
| Joyose 云控 | 按机型写入本地云控策略并冻结云端下发 | 系统云控把性能与温控策略改回默认，调优不持久 |
| 更新屏蔽 | 运行时改写版本增量号，让 OTA 校验判定无更新包 | 系统更新覆盖模块与调优结果 |
| 安全查杀 | 开机 + 定时自动扫描异常进程、临时目录载荷、高危权限组合；命中直接强制停止并通知 | 被植入的挖矿/远控载荷在后台常驻、偷偷跑流量 |
| 电池养护 | 读取真实设计/满充容量与健康度，可设充电上限（60-95%）到点停充 | 长期满电高压导致电池老化；电量计虚标无从判断 |
| Uperf 动态调度 | 按前台应用实时调度 CPU/GPU，切档时同步切换 uperf 模式并回读校验 | 静态锁频一刀切：游戏吃不满、日常空耗电 |
| 游戏增强 | 视频 FRC/VPP/SR、滚动优化、ULL 音频、触感与预取属性增强 | 画质插帧、音频延迟、滚动跟手性默认未放开 |
| 温控解锁 | 温控 props + 节点/服务级温控放开（默认关闭） | 高负载降频、亮度压暗来自温控策略 |

在此之上增加系统层调优：IO 预读与统计、预编译与预加载、触感功耗、刷新率上限、温控松紧、待机限制，全部跟随档位切换。

## 二、控制台

打开方式：KernelSU / KernelSU-Next / APatch 模块列表点击本模块，直接进入界面。控制台按澎湃OS「生命感美学」重新设计：柔光玻璃（Soft Light Glass）材质卡片、漫射光有机渐变背景、点按流体光效，支持深浅色双模式（跟随系统 + 手动切换）；主色随档位流动——均衡蓝、省电绿、性能橙、竞技紫，切档整页配色与背景光斑同步变化。

- 顶部实时显示机型、系统、内核与运行状态，可一键切换深浅色
- 三块指标卡：拥塞控制、队列调度、加密 DNS，能力缺失时会亮黄点
- 环形仪表显示当前档位的调度强度，切换档位时整页配色随之变化
- 开关区：流量节省、屏蔽更新、云控定制、参数复核，点一下即时生效
- 网络偏好：加密 DNS（5 个节点）、WiFi 省电（跟随档位 / 开 / 关）、机型适配状态
- 运行日志实时读取，出错原因能直接在界面上看到
- 选了档位但还没应用时，底部会浮出「立即应用」条，避免忘点

## 三、四个档位

| 档位 | 默认 | 网络侧 | 系统侧 | 适用场景 |
| --- | --- | --- | --- | --- |
| `balanced` 均衡 | ✅ | BBR + fq、6MB / 4MB 缓冲、TFO=3、MTU 探测、自动合包 | CPU 上限 88%、uclamp 封顶 768、刷新按机型自适应（最高×75% 取档）、开启待机分级、IO 预读 256KB、调度器回系统默认 | 日常长期使用，比官方更省 |
| `powersave` 省电 | | cubic、1MB 缓冲、队列还原系统、心跳拉长、WiFi 省电开 | CPU 上限 65%、uclamp 384、GPU 上限 60%（按频率/档数换算）、IO 预读 96KB 且关统计、关闭 Wi-Fi/蓝牙常扫、刷新收到 60Hz、触感低功耗、温控交还系统 | 出差、待机、长续航 |
| `performance` 性能 | | BBR + fq、8MB / 6MB 缓冲、MTU 探测 | CPU 下限 50%、uclamp 512~1024、sched_boost 开、GPU 锁最快档并强制开频、天玑 GED 加速打开、IO 调度器 none、刷新锁本机最高（144 / 165 / 185 机型直接吃满）、放开温控 | 下载、直播、热点、大游戏 |
| `gaming` 竞技 | | BBR + fq、适中缓冲、MTU 探测、关 WiFi 省电 | CPU 下限 65%、uclamp 封底 768、sched_boost 开、GPU 不降档、天玑 GED 加速打开、IO 调度器 none、刷新锁本机最高 | 手游、串流、实时语音 |

两档重点说明：

**均衡** 做的是「收上限 + 管后台」，不是简单锁频——CPU 变频上限按各簇最高频的 88% 换算，下限不动，所以轻载该降频还是降；突发靠 uclamp 封顶 768（满分 1024）挡住无意义的瞬时拉满，刷新率按机型最高值取 75% 档位（120Hz 机型→90，144Hz→90，165Hz→120，185Hz→120），同时开启 App Standby 与自适应电池，让不常用的 App 少唤醒。网络侧保留 BBR + fq、6MB 缓冲与 TFO=3，弱网体验和官方持平。

**省电** 主动做减法——拥塞控制回到 cubic 降低 CPU 开销，缓冲下调至 1MB 减少内存与无线唤醒，心跳从默认 2 小时拉长到 30 分钟、探测次数收紧；系统侧 CPU 上限压到 65%、uclamp 封顶 384、GPU 频率上限 60%（按频率/档数换算）、WiFi 进省电、刷新收到 60Hz、触感低功耗、温控交还系统，并开启 App Standby 与自适应电池。所有下调项在档位文件里显式声明 `profile_allow_lower=1`，不会污染其它档位。

**性能** 走的是「抬下限 + 全放开」——每簇最低频率直接抬到该簇最高频的 50%，GPU 最小频率档锁 0（最快档）并强制开频开总线，uclamp 下限 512 让重载任务优先上大核，sched_boost 打开，刷新率直接取本机最高档（红米 K80 至尊版 144Hz、K90 Max 165Hz、K100 Pro 185Hz 都会自动吃满），温控属性松绑。空载时也会比官方更耗电，属于它的性格。

**竞技** 在性能基础上再把下限抬到 65%、uclamp 下限 768，GPU 同样不降档，换来团战与实时语音的稳定帧率。

> 频率改动全部记录在 `backup/cpu.bak`，IO 参数记录在 `backup/io.bak`，刷新率记录在 `backup/refresh.bak`，切档或点「全部还原」按原值写回，节点不存在就跳过。切档时上一档压过的 GPU 上限、GED 加速开关、IO 调度器也会按备份恢复，不会残留在下一档。刷新率档位从显示服务的模式表里读，读不到就按系统峰值裁剪标准阶梯，不会写设备不支持的值。

### 刷新率锁定的实现（v1.4.1 重写）

HyperOS 的「智能刷新率」和「电量与性能」（PowerKeeper）会按前台应用与云控策略动态压帧，只写 `peak_refresh_rate` 会被覆盖回去。模块按社区模块（FpsSwitcher、MIUI 性能救星等）的实测方案写全一组键：

- `system/peak_refresh_rate`、`system/min_refresh_rate`（性能/竞技档 min=peak 锁死帧率区间，其余档位还原由系统动态回落省电）
- `secure/user_refresh_rate`、`secure/miui_refresh_rate`（MIUI/HyperOS 实际读取的用户档位键）
- `system/is_smart_fps 0`（关闭智能刷新率，档位设置才真正生效）
- 性能/竞技档同时停用 PowerKeeper 的帧率状态机服务（`.statemachine.PowerStateMachineService`），其余档位自动恢复；可用配置 `pk_fps=off` 关闭该行为
- 切档后 Joyose 云控同步重载（`joyose_kick`），watchdog 每 10 分钟复核刷新率键与 PowerKeeper 状态，被系统改回时自动重写

## 三之二、控制台执行可靠性

- 兼容 KernelSU / KernelSU-Next / APatch / MMRL 四种桥接写法（回调式、Promise 式、双参数式逐个尝试），不再因为版本差异点不动
- 点「应用」后回读 `optctl info` 校验档位是否真的切换成功，成功和失败都有明确提示，不会静默无反应
- 12 秒内拿不到回显就放开按钮，并弹出「命令行备选」卡片，给出可直接复制的命令，失败原因（stderr）一并显示
- 没有桥接（例如管理器本身不支持网页执行）时，界面进只读预览，点应用会直接给出终端命令，不再假装成功

## 三之三、安全查杀

开机后自动跑一次，之后每 30 分钟（可改）复扫，不需要手动点。判定逻辑是可解释的行为特征，不是商业病毒库：

- **高危（自动强制停止）**：进程的可执行文件来自 `/data/local/tmp`、`/dev/shm` 或外置存储；进程名命中已知挖矿 / 僵尸网络特征（xmrig、kdevtmpfsi、kinsing 等）
- **中危（记录并提示）**：临时目录里的 ELF 可执行载荷；第三方应用开启无障碍服务；第三方应用成为设备管理器；`/data/adb` 下的自定义开机脚本

强停会写进运行日志，并在通知栏弹一条提示。中危项只提示不动数据、不删文件，避免误伤。终端模拟器（Termux）、模块自身工具链已加入白名单。

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl av scan'    # 立即扫描一次
su -c 'sh /data/adb/modules/hyperos4_opt/optctl av status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl battery'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock status'  # 查看上次结果
su -c 'sh /data/adb/modules/hyperos4_opt/optctl av off'     # 关闭自动查杀
```

## 三之四、视频应用适配

省电档默认 60Hz、CPU 上限压到 65%，刷短视频和直播容易掉帧。模块在后台每 10 秒看一眼前台应用（只在亮屏时检测），识别到视频类 App 就临时进入"视频模式"：

- **锁 90Hz**：peak/min + MIUI 专用键全写（同档位刷新率锁定方案），智能刷新率与 PowerKeeper 都压不回去；机型不支持 90 就取本机最高档
- 解码任务下限抬到 512，避免播放器在省电档被压到卡顿
- **压制后台**（可关）：进入视频模式时清理一次可安全回收的后台进程（`am kill-all`），给解码让出内存与 CPU，控制台有独立开关
- 只在「视频 ↔ 非视频」切换时动作，不频繁写节点；退出后按当前档位还原
- 开关即时生效：在控制台打开视频适配会直接拉起守护，不用重启手机

识别范围：抖音（含极速版/直播）、快手（含极速版）、B站、腾讯视频、爱奇艺、优酷、芒果 TV、小米视频、小红书、YouTube、知乎等。微信这类混合应用没有纳入，避免聊天时也一直切 90Hz。

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video killbg off'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl battery'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video off'
```

## 三之五、电池养护

先把话说清楚：**电池不存在可"解锁"的隐藏容量**。网上所谓"解锁隐藏电量"的做法是改 `charge_full` 或 `charge_full_design`，那只是让电量计说谎——轻则电量跳变，重则充不满、突然关机，所以本模块不做。

真实能做的两件事：

- **真实容量与健康度**：读取 `charge_full_design` / `charge_full` / `cycle_count` / `temp`，算出健康度，界面直接显示
- **充电上限**：设置 60%~95%，到上限暂停充电，低于上限 5% 自动恢复。减少满电高压停留时间，这才是真正延缓老化的做法（与小米自带「电池健康保护」同一思路，本模块自己实现，不依赖 securitycenter）

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl battery'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock status'       # 容量/健康度/循环次数
su -c 'sh /data/adb/modules/hyperos4_opt/optctl charge 80'     # 设 80% 上限
su -c 'sh /data/adb/modules/hyperos4_opt/optctl charge off'    # 关闭，恢复充满
```

充停控制按平台选节点：**天玑**走 `mtk_charger/charging_enable`、`mtk_battery`；**骁龙**走 `qcom-battery/charging_enabled`、`xm_power`、`double85`；通用回退是 `battery_charging_enabled` / `charge_control_limit`。内核没开放这些节点时功能自动跳过，不影响其它优化。改动的原值记录在 `backup/battery.bak`，关闭或卸载时还原。

> 健康度偏低（<80%）时建议做一次满充满放校准电量计，看的是真实容量是否恢复；数值不会因为改文件而变大。电池老化是化学过程，只能减缓，不能被"禁用"。

### 电池解锁（屏蔽 BAA 老化服务）

小米的 `vendor.xiaomi.hardware.batteryantiaging-service`（BAA）会随循环次数逐步压低充电截止电压（锁压）和可用容量（锁容），这是"电池老化"锁的实际来源。本模块参考了两个社区模块（BAA-Unlock、解除米系电池锁压锁容）的做法，做成**可开关、可还原、默认关闭**的版本：

开启后在本机做四件事：

1. **屏蔽 BAA 老化服务**：bind mount 空文件覆盖 HAL 二进制 / init rc / vintf 声明，停 init 服务、结束进程、清理缓存、删 `persist.vendor.batteryantiaging`（post-fs-data 阶段完成，需重启生效）
   - 这一层与 SoC 无关，天玑/骁龙通用（BAA 是小米自己的 HAL）
2. **内核老化参数归零**：`xm_power` / `qcom-battery` 下 `*aging*`、`cap_lock`、`dynamic_fv` 等锁定参数写 0
3. **恢复容量/电压窗口**：把 `fcc`（charge_full）与 `fv` / `dynamic_fv` 恢复到出厂设计值，**硬性不超过设计值**，且只在当前低于设计值 95% 时才动。节点按平台选：天玑读 `constant_charge_voltage_max`、`mtk_charger/cv`、`mtk_battery`；骁龙读 `xm_power/fg_master`、`qcom-battery`
4. **关闭 double85 充电锁**（仅骁龙）：`persist.sys.charger.double85=0` 及 `qcom-battery/double85` 节点

安全边界：

- 所有写入先记录到 `backup/unlock.bak`，关闭或卸载时逐条还原
- **不伪造循环次数**（那只是显示欺骗，不改变硬件状态，且会误导健康度判断）
- 电压/容量永远不超过设计值，避免过充
- 默认关闭；老化的电池解除锁压后可能更热、损耗更快，请自行权衡

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock on'    # 重启后生效
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock off'   # 还原
```

## 三之六、HyperOS 内部机制适配（v1.4.2）

针对 HyperOS 自带的后台治理机制做定向适配，知识来自 shizukuapps.com 收录的开源项目实测报告（HyperOS-FCM-Fix 技术调查、HyperOSUnfcker 等）：

**推送/后台保活**（默认开启，控制台可关）——解决「推送延迟」「微信 QQ 收不到消息」「后台莫名被冻结」：

- **Millet 无限制名单**：HyperOS 的 Aurogon 快速冻结与 PowerStrategyMode 冻结前都会查 `Settings.System.MILLET_NO_RESTRICT_APP` 名单。模块把保活包（默认微信/QQ/支付宝/GMS，可在 config 的 `push_pkgs` 改）合并进名单——保留系统已有条目，只追加不覆盖。PowerKeeper 会周期重建这份名单丢掉外部写入，watchdog 每 10 分钟自动补写
- **Greezer GMS 限制器**：`dumpsys greezer IM GMS disable` 关闭锁屏后冻结 GMS 的那条路径（易失开关，watchdog 周期补写）；保活包同时加入 Aurogon 普通允许名单作为辅助
- **自启动 AppOps**：保活包的 `AUTO_START` 改为 allow，进程被杀后推送还能拉起；原值记录备份，关闭时还原

**后台留存**（性能/竞技档自动开启）——`appops set com.miui.powerkeeper WRITE_SETTINGS/GET_USAGE_STATS/RUN_IN_BACKGROUND deny`，阻止「电量与性能」强停后台应用，游戏语音、下载任务不掉线；均衡/省电档恢复 allow。

**幽灵进程上限**（随档位）——`device_config activity_manager max_phantom_processes`，默认约 32 个子进程上限对 Termux/模拟器/游戏多服务场景不够用：均衡 128、性能 512、竞技 1024、省电还原默认。

**省电侧**（省电档）——把 Facebook 服务等常唤醒大户移出 Doze 白名单（原本不在名单里的不动，可完整还原）；推送保活关闭时才把 GMS/GSF 待机桶降到 rare(40)（保活开着时二者会打架，自动互斥）。

**广告/统计精简**（默认关闭，控制台可开）——冻结 `com.miui.msa.global`（MSA 广告）与 `com.miui.daemon`（统计守护）；系统拒绝禁用时退回当前用户卸载（`pm uninstall -k --user 0`），关闭开关即恢复（`pm install-existing` + `pm enable`）。

全部改动记录在 `backup/hyperos.bak`，「全部还原」与卸载模块时逐条还原。调研过但**未采用**的方向：Computility 视觉等级解锁（`persist.sys.computility.*`）与实验性视觉属性（模糊/圆角/阴影）——中端机上是「硬件幻觉」，费电发热且 HyperOS 3.1 起无 root 无效，收益与风险不成正比。

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl push status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl push off'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl telemetry on'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl telemetry off'
```

## 三之七、三模块合并（v1.7.0）

v1.7.0 把三个独立模块并入本模块，统一由 config.conf 开关、optctl 命令与控制台管理，不再需要单独刷入：

| 来源模块 | 并入方式 | 对应功能 |
| --- | --- | --- |
| MIUI-澎湃OS-屏蔽更新 | 与本模块已有「更新屏蔽」完全重叠，**零改动**沿用原实现 | `update-block` 开关（原样保留） |
| 定制优化 | props 与节点/服务能力并入 `common/custom.sh` | `gameenhance` 游戏增强、`thermal` 温控解锁 |
| Uperf Game Turbo | 运行时整体并入 `uperf/` 子目录，由 `common/uperf.sh` 统一封装 | `uperf` 动态调度 |

**Uperf 动态调度**（默认开启）：按前台应用实时调度 CPU/GPU——游戏拉满、日常收敛，比静态锁频更聪明。uperf 运行期间本模块的静态 CPU/GPU 频率锁写自动跳过（网络、刷新率等其余优化照常），档位切换时同步切换 uperf 运行模式（balanced→balance、powersave→powersave、performance→performance、gaming→fast）：

- 同步发生在 `apply_system_tune` 的最前端，先切模式再写静态频率，避免"先写上限再被覆盖"的切档抖动；
- 守护在跑就直接写 `cur_powermode.txt` 并回读校验，写失败只记 warn，不影响其余档位参数；
- 守护没起来但总开关为开：先按配置拉起（最多等 3 秒）再切；二进制缺失时预写模式文件，待下次启动生效；
- 游戏进行中切档一律保持 `fast`，退出游戏后由游戏逻辑同步回当前档位；
- 自动切档（时段/电量/前台）走同一入口，成功切档与恢复原档位都会同步；
- `optctl uperf on` 开启后立刻按当前档位同步，`optctl info` 的 `UPERF_MODE` 与控制台 Uperf 行副标题都能看到当前模式。安装时按 SoC 自动匹配配置到 `/sdcard/Android/yc/uperf/uperf.json`，不支持的 SoC 打印警告但不阻断安装。

**游戏增强**（默认开启）：写入视频 FRC/VPP/SR 支持、滚动优化、ULL 音频、触感低功耗关闭、预取关闭等增强属性；关闭或卸载时逐条删除。

**温控解锁**（默认关闭）：写入温控放开 props 并执行节点/服务级解除（MTK TTJ 提到 105000、停 thermal-engine / mi_thermald 等；骁龙 kgsl 解锁、walt input_boost 归零）。

命令行与控制台开关等效：

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl uperf status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl uperf on'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl uperf off'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl gameenhance status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl gameenhance on'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl gameenhance off'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl thermal status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl thermal on'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl thermal off'
```

注意事项：

- **uperf 与限频类模块冲突**：uperf 运行时接管 CPU/GPU 调频，请勿再叠加其它限频/调频模块，互相覆盖会导致行为不可预期；本模块档位的静态锁频已自动让位，无需手动处理。
- **温控解锁有发热风险**：默认关闭。开启后长时间高负载（游戏、快充、录屏）机身温度会明显上升，请自行权衡，不用时随手关掉。
- **perapp_powermode.txt 用户配置保留**：`/sdcard/Android/yc/uperf/perapp_powermode.txt`（逐应用调度策略）只在不存在时复制默认版，已存在的自定义配置不会被覆盖，升级模块同样不动它。

## 三之八、v1.8.0 全面重构

v1.8.0 在 v1.7.0 基础上进行全面重构，新增三大能力并优化底层架构：

### 日志分级

引入 `log_debug`/`log_info`/`log_warn`/`log_error` 四级日志，由配置项 `log_level` 控制（默认 info）。现有 `log()` 调用映射为 `log_info` 保持兼容。运行时可通过命令行即时切换：

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl log-level debug'   # 开启调试日志
su -c 'sh /data/adb/modules/hyperos4_opt/optctl log-level info'    # 默认级别
su -c 'sh /data/adb/modules/hyperos4_opt/optctl log-level warn'    # 只看警告以上
su -c 'sh /data/adb/modules/hyperos4_opt/optctl log-level error'   # 只看错误
```

### 自动切档

按时段、电量、前台应用三种条件自动切换档位，默认关闭。三种触发条件可独立配置：

- **时段切档**：配置时间段与对应档位（如 7:00-22:00 均衡、22:00-7:00 省电），守护每 60 秒检查
- **电量切档**：电量低于阈值（默认 20%）自动切省电档，电量恢复后切回原档位
- **应用切档**：识别到配置的游戏类应用自动切竞技档，退出后切回原档位
- 手动切档时自动清除自动切档状态，不再自动恢复，直到下一次检查重新评估

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch on'     # 开启自动切档
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch off'    # 关闭
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch status' # 查看状态
```

config.conf 新增键：`autoswitch`、`autoswitch_time`、`autoswitch_time_rules`、`autoswitch_battery`、`autoswitch_battery_threshold`、`autoswitch_app`、`autoswitch_app_pkgs`。

时段规则同样可以用命令行配置：

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch rules "08:00=balanced,22:00=powersave"'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch rules ""'   # 清空规则
```

### 自更新检查

每天对比 GitHub release 版本号与本地 module.prop versionCode，有新版本时提示。仅检查不自动下载安装，默认开启。网络不可用时优雅降级。

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck now'     # 立即检查
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck status'  # 查看上次结果
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck on'      # 开启
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck off'     # 关闭
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck repo KzuAU/hyperos4_opt'  # 配置更新源
```

自更新源是 GitHub 的 `owner/repo`，对应 `config.conf` 的 `update_repo`，默认留空；未配置时检查直接跳过，控制台会提示"未配置更新源"，不会假装在检查。

### 控制台 UI 重做

控制台按 HyperOS「生命感美学」全面重做：柔光玻璃材质卡片、漫射光有机渐变背景、点按流体光效、深浅色双模式；档位切换时主色流动动画（均衡蓝→省电绿→性能橙→竞技紫），整页配色与背景光斑同步过渡；响应式自适应布局适配手机/平板/折叠屏；档位区支持手势滑动切换；新增自动切档与自更新检查两个开关卡片，档位区增加自动切档状态指示标签。

### 配置 schema 化

配置管理引入类型声明（string/bool/int/enum）、取值范围与默认值校验，load_config 做类型校验与越界保护，save_config 输出带行内注释。非法值/越界值忽略保留默认并 log_warn 提示。

## 三之九、v1.9.0 稳定性专项（软重启 / 掉帧 / 切档卡顿）

这一版只做一件事：把"能用"变成"敢用"。三条反馈分别对应下面三组根因。

### 1. 软重启：四条触发链

| 触发链 | 旧实现 | 现在 |
| --- | --- | --- |
| 停掉 WLAN 守护 | `common/custom.sh` 把 `cnss-daemon`、`vendor.cnss_diag` 当成温控服务一起 `stop`。这两个是高通 WLAN 与连接诊断守护，停掉后打开 WiFi 设置、切换网络时 wificond 与驱动守护对不上，最直接的后果就是系统被带崩 | 服务名单只留 `thermal-engine`、`vendor.tcpdump`、`mimd-service`；新增 `safe_stop_service`，命中 cnss / wlan / wifi / bt / qmi / rmnet / telephony / display 等关键词一律拒绝停用 |
| 直写 nl80211 | `apply_wifi_powersave` 对每个 `wlan*` 无条件下发 `iw set power_save`，WiFi 关闭、扫描、切换 AP 的状态窗口里写会撞驱动状态机 | 只在 `operstate=up` 且 `carrier=1`（真正连上）时写；当前值已是目标值就跳过；失败只记日志不重试；默认 `wifi_power=auto` 完全不接管 |
| 轮询压垮 system_server | appwatch 每 10 秒跑 3~4 次 `dumpsys`，watchdog 每 10 分钟全量重放档位（`dumpsys display` + `pm` + `settings` + `appops`），安全查杀每 30 分钟扫全 `/proc` 并 `kill -9`。系统繁忙时这些调用同时抢 binder 线程，超时会触发 framework 重启 | 全部并入 `common/daemon.sh` 单一守护：前台识别改读 `/proc` 的 top-app cgroup（零 binder），重活按 15s / 60s / 300s / 900s / 1800s / 24h 分层，显示与保活类补写只在息屏或非竞技档执行，所有系统服务调用统一走 `safe_cmd`（带 timeout） |
| 运行时改只读属性与锁内核节点 | 运行期 `resetprop` 改 `ro.vendor.display.hwc_thermal_dimming` 等 `ro.*`；用 bind mount 覆盖 `/proc/mtk_lpm/cpuidle/enable`、`/sys/kernel/thermal/ttj` 并 `chmod 0444` 锁死 | `ro.*` 只在 `post-fs-data`（系统服务启动前）写，运行期写入直接跳过并记 debug 日志；bind mount 与权限锁整体删除，平台温控节点改为一次性写入、重启自然恢复 |

另外，更新屏蔽不再把 `ro.build.version.incremental` 改成 `KzuAU-4.0` 这种非版本格式（更新服务与包管理读到不可解析的版本号会出异常），改为停用系统更新客户端 `com.android.updater`，可用控制台一键恢复。

### 2. 均衡档打游戏一卡一卡

旧均衡档写了 `sys.uclamp_max=768`，落到内核是 `sched_util_clamp_max=768`——这是"所有任务的全局算力天花板"，等于把整机算力压到 75%，重载场景直接顶格；回到桌面负载变轻，看起来就"好了"。

现在的处理：

- 均衡档不再写 `uclamp_max`，只保留 85% 的频率上限；
- 只有省电档保留 768，其余档位切回时显式还原；
- 去掉 `sys.gpu_force`：不再常开 `force_clk_on` / `force_bus_on` / `force_rail_on`，也不再锁 `min_pwrlevel`（高负载叠高温时这类强制位最容易撞电压裕度，掉帧和重启都跟着来）；
- 守护新增温度兜底：电池 ≥47℃ 且处于性能/竞技档时，自动收回 GPU 加速与供电轨锁。

### 3. 切档与按钮"卡一会儿"

- `optctl apply <档位> --bg`：写配置 + 起后台任务后立即返回，控制台改为轮询 `optctl state`，按钮不再被十几秒的同步脚本挂住；
- 切档不再"全量还原 → 全量重写"：只还原新档位用不到的属性，值没变的键直接跳过（`prop_restore_except`）；
- 刷新率模式表缓存 24 小时，不再每次 `dumpsys display`；
- 云控写库：等待数据库从最长 30 秒降到 8 秒，写前备份原库，写后 `PRAGMA quick_check`，异常自动回滚；不再使用 `pm clear`（那会清掉用户数据并让 Joyose 反复崩）；
- `pm` / `am` / `settings` / `dumpsys` / `sqlite3` 调用全部加超时，卡住的子进程不会再拖死脚本。

### 4. 新增诊断与熔断

- `optctl diag`：档位、守护状态、重启计数、crash 缓冲区关键行、最近日志一次看全；
- `optctl safe-mode on|off|status`：手动进/出安全模式；
- 连续重启保护：开机 2 分钟内又跑一次开机脚本记一次，连续 3 次自动进安全模式（只保留网络参数与 DNS，跳过调度、云控、温控、查杀），排查完 `optctl safe-mode off` 即可恢复；
- 守护进程单实例锁：`service.sh` 与控制台不会各拉一份。

### 5. 建议的验证顺序

1. 刷入后先开机静置 10 分钟，`optctl diag` 确认守护只有一份、重启计数为 0；
2. 反复开关 WiFi、进出 WiFi 设置页 10 次以上，观察是否还有重启；
3. 均衡档打一局游戏 20 分钟，看帧率曲线是否还有周期性尖刺（旧版约每 10 分钟一次）；
4. 控制台连续切四档，每次应在 1~2 秒内看到档位变化，按钮不再长时间转圈；
5. 若仍有异常，`optctl diag` 的崩溃缓冲区会直接给出是哪个进程 died。

## 三之十、v1.10.0 游戏帧率全开

### 王者为什么停在 90

横竖只有三层，逐层拆掉才能到设备极限：

1. **系统层把"屏幕最高刷新"报成了 90**：均衡档按 75% 取刷新档，120Hz 屏正好落到 90Hz，并把 `peak_refresh_rate`/`miui_refresh_rate`/`user_refresh_rate` 都写成 90。游戏启动时读到的屏幕能力就是 90，帧率选项自然最多给到 90。
2. **PowerKeeper 再压一档**：`com.miui.powerkeeper` 的帧率状态机按温度和场景降帧，均衡档里它还是启用的。
3. **游戏自己的机型白名单**：部分版本按机型决定可选档位，系统侧全放开也仍停在 90。

### 现在的做法

识别到游戏进入前台后（`common/gamefps.sh`）：

- 刷新：`peak_refresh_rate`、`min_refresh_rate`、`user_refresh_rate`、`miui_refresh_rate` 全部写成本机最高模式，`is_smart_fps=0`（关智能刷新），即恒定最高帧；
- 降帧：停用 PowerKeeper 帧率状态机服务；
- 调度：`sched_util_clamp_max` 恢复 1024，CPU/GPU 频率上限放开到硬件标称值（`game_full_power`），CPU 频率下限抬到 `game_cpu_min`（默认 50%），GPU 下限按 `game_gpu_min`（默认 0，发热敏感可自行开）；
- Uperf 在跑时不再写静态频率：直接把它切到 `fast` 模式（`cur_powermode.txt=gaming`），退出切回当前档位，避免两套调度互相覆盖；
- 退出游戏：按当前档位还原刷新、PowerKeeper、频率上下限，一次不落；
- 息屏：自动暂停满血并还原，锁屏状态下不空耗；亮屏后重新识别，仍在游戏则立即恢复。

识别不靠 dumpsys：

- 内置 50+ 常见游戏包名（王者、和平精英、原神、崩铁、LOL 手游、金铲铲、蛋仔、三角洲、CODM、第五人格等）；
- 清单外的游戏按引擎库特征自动识别（读前台进程的 `/proc/<pid>/maps`，命中 `libUE4`/`libunity`/`libil2cpp`/`libcocos` 等即判为游戏），结果按包名缓存；
- 5 秒一轮，只看 `/proc`，不产生 binder 开销；前台包名与 pid 由同一次扫描给出，不再重复遍历。

优先级：游戏 > 视频 > 档位。游戏期间视频适配、自动切档、档位刷新率复核、PowerKeeper 复核全部让路，避免任何一处把帧率拉回 90。

### 温控分级（v1.11.0）

游戏满血不是无脑顶满：温度上来后按四级递进收功耗，帧率优先但守住整机稳定，回落带 3℃ 防止阈值抖动。

| 电池温度 | 动作 |
|---|---|
| ≥44℃ | 维持满血，日志标记进入温控 |
| ≥47℃ | CPU 上限收到 90% |
| ≥50℃ | CPU 上限收到 80% |
| ≥53℃ | 回到当前档位原生上限，只保留频率下限 |
| 回落 3℃ 以上 | 逐级回升，直到恢复满血 |

温度只读电池节点，不触发任何服务；分级状态记在 `game.thermal`，`optctl info` 里的 `GAME_TEMP_STAGE` 可直接看到当前级别（0 表示满血）。

### 机型白名单怎么办

如果系统侧已经全开、游戏里最高帧率仍只有 90，那就是第 3 层。配置里留了一个可选项：

```
# config.conf
game_model_spoof=                   # 留空关闭；填入目标机型串才生效
```

填写后在开机早期（系统服务启动前）改写 `ro.product.model` / `ro.product.vendor.model`，重启恢复原值。副作用：应用商店、云同步、部分机型校验会看到伪装后的机型，是否使用自行决定。不建议常开，只在需要时填、验证完清空。

### 使用

- 控制台：功能开关里新增「游戏帧率全开」，可开关，副标题会显示"进行中：包名 · 锁定 120Hz"；
- 命令行：`optctl gamerate on|off|status`、`optctl game status|list|now|power on|off|add <包名>`；
- 配置：`game_fps`、`game_auto`、`game_list`、`game_full_power`、`game_cpu_min`、`game_gpu_min`、`game_model_spoof`。

`game_full_power=off` 时游戏内只抬下限、不动上限，适合对发热极其敏感的场景；默认 `on`，因为均衡档 85% 的封印正是大型游戏掉帧的直接原因。

### 验收

1. 进游戏后 `optctl game now`，应看到 `GAME_ACTIVE=1`、`GAME_MAX_HZ=120`（按你的屏幕）；
2. 游戏内把画质帧率设为"极高/120帧"，观察帧率显示是否稳定在屏幕上限；
3. 回到桌面 5 秒内 `GAME_ACTIVE=0`，刷新率与频率上限回到当前档位；
4. 连续玩 20 分钟，`optctl info | grep GAME_TEMP_STAGE` 应从 0 逐级上升再回落，全程不应出现系统级降频或卡死；
5. 若仍锁 90，先确认游戏内帧率选项是否被机型限制，再考虑 `game_model_spoof`。

## 四、兼容性

- **澎湃OS 4 全机型**：脚本按 `getprop` 实际探测系统版本、内核能力与硬件平台，不锁机型、不锁版本号。
- **骁龙 / 天玑双平台**：自动识别 SoC（`ro.soc.*` / `ro.board.platform`，识别不到再看 GPU 节点），CPU 频率按 `scaling_available_frequencies` 取档位写入，GPU 依次适配新内核 devfreq（骁龙 Adreno / 天玑 Mali）、旧 kgsl、Mali 专用节点；天玑没有 `msm-adreno-tz` 调度器时自动换成 `simple_ondemand`，不会因为平台不同而整段跳过。
- **缺什么就跳过什么**：内核没有 BBR 自动回退 cubic；没有 fq 调度器就保持系统队列；没有 `settings` / `cmd` / `iw` / `sqlite3` 时对应功能跳过，不影响其余优化，也不会有写入报错。
- **Joyose 云控按机型代号匹配**，已收录 21 个代号：`annibale` `dada` `dali` `diting` `haotian` `houji` `marble` `miro` `mondrian` `myron` `nuwa` `pandora` `popsicle` `pudding` `thor` `turner` `uke` `unicorn` `warsaw` `xuanyuan` `zorn`（覆盖小米 15 系列、K80 / K90 系列、平板等）。**未收录的机型（多数小米 / 红米 / POCO）自动套用通用策略**，不再跳过云控，网络与系统优化照常工作。
- **Root 环境**：Magisk 26+ / KernelSU / KernelSU-Next / APatch。Magisk 无内嵌界面，用命令行或模块「操作」按钮查看状态。
- **架构**：arm64 为最佳适配，其它架构可安装但部分参数会自动跳过。


### 平台适配矩阵

| 功能 | 骁龙（Qualcomm） | 天玑（MediaTek） |
| --- | --- | --- |
| 平台识别 | `ro.soc.*` / `ro.board.platform`，兜底 `kgsl-3d0` / `qcom-battery` | 同上，兜底 `*.mali` / `mtk_charger` |
| CPU 调频 | `cpufreq/policy*` + `scaling_available_frequencies` 取档 | 节点结构相同，同逻辑 |
| GPU 调优 | `kgsl/kgsl-3d0` 的 pwrlevel / force_clk，或新内核 devfreq | devfreq Mali + GED（`gpu_boost_level` / `gx_game_mode` / `gx_boost_on`） |
| GPU 省电上限 | 按 `num_pwrlevels` 百分比换算 | 按 devfreq `max_freq` 百分比 |
| 充电控制 | `qcom-battery/charging_enabled`、`xm_power/*` | `mtk_charger/charging_enable`、`mtk_battery/*` |
| 电池解锁 | `xm_power/fg_master` 的 fcc/fv + `double85` | `mtk_battery/charge_full`、`constant_charge_voltage_max`、`mtk_charger/cv` |
| 温控/显示属性 | `ro.vendor.*`（小米通用） | 同 |
| IO 调度器 | 按可用列表选 `none`/`mq-deadline` | 同 |

设计原则：**节点存在即用**。平台判断只用来选优先级和显示，不当作硬门槛——识别不准或内核变体不同时，脚本仍会按实际存在的节点工作。

## 五、安装

1. 在 Magisk / KernelSU / APatch 模块页选择「从本地安装」，选中 `HyperOS4-AllinOne-KzuAU-v1.19.1.zip`。
2. 安装脚本会打印机型、系统、内核能力与云控适配结果，**不改任何系统参数**。
3. 安装完成后重启手机，优化在开机阶段生效。
4. 默认档位为均衡，默认开启更新屏蔽与云控自动匹配。

## 六、命令行

```sh
su -c 'sh /data/adb/modules/hyperos4_opt/optctl status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply powersave'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply balanced'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl dns dotpub'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl av status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl push status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl telemetry status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl battery'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl unlock status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl update-block off'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl uperf status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl gameenhance status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl thermal status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl autoswitch status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl updatecheck status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl log-level debug'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl reset'
```

`apply` 后可加 `--boot`，只写入开机配置、不立即生效。

## 七、回滚

- 界面点「全部还原」：撤销网络参数、系统属性、刷新率、更新屏蔽与云控策略；v1.7.0 起同时停止 Uperf 守护并删除游戏增强 / 温控解锁写入的属性；v1.8.0 起同时清除自动切档与自更新检查状态文件。
- 模块页卸载本模块：卸载脚本会执行同样的还原流程并清理运行目录。
- 无论哪种方式，重启一次即可完全回到系统默认状态。

## 八、注意

- 屏蔽更新是改写运行时版本号，会让 OTA 认为没有新版本。需要正常升级时，先在界面关掉这一项，再检查更新。
- 云控定制会冻结 Joyose 云端下发。若之后想恢复官方策略，关掉「云控定制」开关即可。
- 性能与竞技档会放开温控并把 CPU/GPU 下限抬高，长时间高负载机身温度与耗电都会明显上升，属于预期行为。
- 均衡档的 88% 上限、省电档的 70% 上限都是按各簇最高频换算，换机型不需要改参数；内核没有的节点会自动跳过。
- 首次刷入建议先用均衡档观察一到两天，再按需要切换。

## 九、文件结构

```
hyperos4_opt/
├── META-INF/com/google/android/   安装入口
├── module.prop                    模块信息
├── customize.sh                   安装自检
├── post-fs-data.sh                开机早期应用内核参数
├── service.sh                     开机晚期应用系统与网络设置
├── action.sh                      模块操作按钮
├── uninstall.sh                   卸载还原
├── optctl                         命令行控制台
├── profiles/                      四个档位配置
├── common/                        公共函数、统一守护、系统调优、云控、更新屏蔽、安全查杀、视频适配、电池养护、Uperf 封装、定制优化
├── joyose/                        21 个已知机型 + 1 个通用策略库与 sqlite3
├── uperf/                         Uperf 引擎运行时（bin 守护、SoC 配置、初始化脚本、状态标记）
└── webroot/index.html             可视化控制台
```

## 十、v1.19.1 修复记录

这一版只修问题，不加功能：

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 自动切档 | 只调了 `apply_profile`，仅改网络 sysctl，CPU/GPU 调度、刷新率、IO 都没跟着切；而且内存里的档位每 15 秒被 `load_config` 读回原值，切了等于没切 | 改为 `autoswitch_apply`：网络 + 系统调优 + 刷新率 + WiFi + Uperf + 写回配置，一次走完 |
| 时段切档 | `autoswitch_time_rules` 这个键没有默认值、没有解析、没有保存，文档里写的时段功能实际没有入口 | 补上配置键、`optctl autoswitch rules` 命令和状态输出 |
| 时段切档 | `date +%H` 在 8 点返回 `08`，`$((08))` 被 shell 当八进制，直接报错退出 | 统一去前导零（`00` 按 0 处理），并校验 HH/MM 范围与档位名 |
| GPU 满血 | 读 `max_freq` 再写回 `max_freq`，省电档压过低之后写回的是被压过的值，游戏满血/性能档对 GPU 无效 | 改取 `available_frequencies` 的硬件标称上限 |
| GPU 省电 | 百分比限频以当前 `max_freq` 为基准，连续两次进省电档变成 60%×60% | 基准改为硬件上限 |
| 游戏退出 | 进游戏时把 `sched_util_clamp_max` 写成 1024，退出没还原 | 退出按备份还原，省电档的全局算力上限不再丢 |
| 游戏/视频 | 视频模式下直接进游戏，视频写的 90Hz 上限与 clamp_min 残留 | 进游戏前先走一遍 `appwatch_video_off` |
| 游戏温控 | 44℃ 档注释是"撤 GPU 下限"，代码却调了满血函数，反而顶满 GPU | 真正还原 GPU `min_freq` |
| 自更新 | 守护直接跑 `updatecheck_run`，输出进 /dev/null，状态文件永远为空 | 结果写 `updatecheck.state`；`updatecheck now` 也落盘；新增 `update_repo` 配置 |
| 视频刷新率 | 切换上限时只还原一次，状态标记没清，新上限要退出视频再进才生效 | 还原的同时清 `appwatch.state` |
| 均衡刷新率 | 75% 取档在 90Hz 屏上算出 67 → 退到 60，比系统默认更卡 | 均衡档加 90Hz 保底（不超过本机峰值） |
| 安装 | 安装脚本手写了一份默认配置，缺流量白名单 / 视频 / 游戏等新键 | 统一调用 `write_default_config` |
| 版本号 | 安装与操作按钮写死 `v1.8.0`，模块实际是 1.19 | 从 `module.prop` 读取 |
| 流量白名单 | 下发失败也记进状态文件，之后不再重试 | 只登记下发成功的 UID |
| 幽灵进程 | 省电档一律 `device_config delete`，原厂本来就是 512/1024 的机型会被压回默认 | 有备份时还原原值 |
| 切档状态 | 后台切档时父进程第二次写状态，可能把子进程刚写的 `done` 盖回 `running` | 状态只写一次，pid 单独落文件 |

## 十一、v1.19.2 修复记录

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 更新屏蔽 | 只认 `com.android.updater` 与 `com.xiaomi.miui.update` 两个写死的包名，ROM 里叫别的名字（`com.miui.updater`、`com.xiaomi.ota` 或带 updater 的自定义包）就完全停不掉，控制台还会显示"已屏蔽" | 改为从 `pm list packages` 动态发现实际安装的更新客户端，批量 `pm disable-user` 后用 `pm list packages -d` 回读校验，只把确认成功的包写入状态；全部失败直接报错并把开关留在关闭状态 |
| 更新屏蔽 | 状态只认标记文件，包被系统重新启用后仍显示"已屏蔽" | 每次开机复核；`update_is_on` 以"确认停用过的包"为准；新增 `optctl update-block status` 查看实际停用的包 |
| 更新还原 | 一律 `pm enable`，会把原厂本来就停用的包强行打开 | 备份时区分 enabled/disabled，只恢复原本启用的；无备份时只恢复状态文件记录过的包 |
| 切档慢 | `joyose_apply` 先 `joyose_kick`（5 次 pm/am 冷启动）再 `joyose_wait_db`（最长 8 秒），最后才判断策略是否已写入，每次切档白等数秒 | 先比对已应用版本，策略没变直接返回；变了才唤醒并等数据库 |
| 切档慢 | `pk_fps_apply` 每次切档都跑一次 `pm disable/enable` | 加状态缓存，已经是目标状态就直接跳过 |

## 十二、v1.19.3 全功能巡检修复

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 控制台 | `optctl` 没有加载 `common/datasaver.sh`，流量白名单页与"今日流量"全部报 `ds_*: not found`：`saver list/add/del` 不可用，`data-saver on` 后白名单从不下发 | 补上数据源；`saver list`、`info` 的 `SAVER_COUNT`、`CELL_TODAY` 均恢复 |
| 控制台 | `optctl update-block status` 会把 `update_block=status` 写进 config.conf，下次加载被判非法值回落默认 `on`，本来关着更新屏蔽的用户查一下状态就变成开启 | `status` 只读，不再落盘 |
| 流量统计 | `ds_whitelist_count` 用 `wc -l` 统计，逗号分隔的名单没有结尾换行，永远少算 1 项（界面显示 1 项、实际 2 项） | 改用 `awk 'END{print NR}'` |
| 自更新 | 远程 `v1.19.2` 被换算成 29200，本地 versionCode 是 20902，比较结果永远是"有新版本" | 改为逐段比较点分版本号（支持 v 前缀、多位段、前导零） |
| 云控/后台 | 部分 ROM 没有 `appops` / `device_config` 旧二进制，只有 `cmd appops` / `cmd device_config`，原实现直接静默跳过，表现为"开关打开了但没效果" | 增加兼容包装，优先旧二进制、缺失时走 `cmd` |
| 切档 | PowerKeeper AppOps 与幽灵进程上限在每次切档都要多几次冷启动；Doze 白名单在循环里对每个包各查一次 | Doze 白名单提到循环外；系统设置项改为先读后写，值一致就跳过 |
| 切档 | 云控复核（pm/am 冷启动 + 等数据库，最长数秒）同步跑在切档末尾，界面要等它结束才算完成 | 改为档位状态落盘后异步复核（带 pid 锁，连续切档不会并发写库） |
| 显示 | 拿不到显示模式表时回退读 `settings get system peak_refresh_rate`，返回的是 `120.0` 浮点串被当成非法值统一按 120 处理，90Hz 屏会被写到不支持的档位 | 先截掉小数部分再判断 |
| 温控 | 省电档的 `tune_thermal_on` 会把 `persist.sys.enable_templimit` 写回 `true`，用户开着"温控解锁"一切换档位就被悄悄关掉；性能/竞技档的 `tune_thermal_off` 也会把解锁值记成"系统原值" | 温控解锁开启时，档位侧不再插手温控属性，统一交给 `thermal_apply` |

## 十三、v1.19.4 A-SOUL 线程优化修复

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 安装方式 | 原实现调用 `magisk --install-module` 安装内置的 A-SOUL。KernelSU / APatch 没有 `magisk` 命令，安装被直接跳过，随后还把 `asoulopt.zip` 删掉，等于永久丢失 | 改为本模块自己落地安装：内置包预解压到 `uperf/modules/asoul_affinity_opt/`，安装时直接复制到 `/data/adb/modules/asoul_affinity_opt`，三个框架通用，不再依赖 magisk 命令 |
| 安装顺序 | A-SOUL 安装写在 SoC 配置检查之后，`get_config_name` 判为不支持时函数提前 return，连线程优化一起没有 | A-SOUL 与 SoC 无关，安装提到最前面，未适配的处理器也能装上 |
| 重复安装 | 每次重装都 `rm -rf` 旧模块目录再装，用户调过的 `asopt.conf` 每次被上游 `customize.sh` 重写；安装失败时旧版本还已经没了 | 先比版本号：已装且不低于内置版本就保留；只有确实需要升级/缺失时才落地；配置文件只补不覆盖（也支持从 `/sdcard/Android/naki/asopt/asopt.conf` 迁移） |
| 权限/上下文 | 复制过去后没有修正 SELinux 上下文，部分 ROM 上守护进程拉起即被拒绝 | 统一 `chmod 0755` + `chcon u:object_r:system_file:s0` |
| 开机 | 旧版本升级上来的用户，`customize.sh` 已跑过，A-SOUL 不会再补 | `service.sh` 每次开机做幂等补装并拉起；被停用的（存在 `disable`）不启动 |
| 状态/开关 | 控制台完全看不到 A-SOUL 有没有装、有没有跑 | 新增 `optctl asoul status|on|off|reinstall`，`optctl info` 输出 `ASOUL_INSTALLED` / `ASOUL_RUNNING` / `ASOUL_VERSION` |
| 卸载 | 本模块装进去的 A-SOUL 会留在设备上继续改线程亲和性 | 安装时打 `.hyperos4_managed` 标记，卸载只清理自己装的那份，用户单独安装的 A-SOUL 不动 |
| 守护脚本 | 上游 `service.sh` 无 `disable` 判断、`/data/data` 等待无上限，开机早期可能死循环；`core_ctl` 直接对不存在的路径 tee 报错 | 重写为：`disable` 直接退出、最多等 120 秒、逐节点判断存在后再写 |

## 十四、v1.19.5 全范围巡检修复

这一轮把全部脚本（17 个 common 库 + 开机/安装/卸载 + optctl + 控制台）逐段过了一遍，只改实际能触发的问题。

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 安全查杀 `av_uid_of` | 用 `sed 's/^Uid:\s*…'` 解析 `/proc/<pid>/status`。toybox sed 不支持 `\s`，多数机型上取到空值 → 一律按 UID 0 当系统进程放行，查杀等于只写日志不强停 | 改用 `awk '/^Uid:/{print $2; exit}'`，普通应用进程能被正确识别并强停 |
| 电池养护 `battery_guard_tick` | 电量到上限后只比较状态文件：重启后内核充电节点复位为"允许充电"，状态文件仍是 stopped，于是满电继续充，上限失效 | 电量 ≥ 上限时每次都补写一次停充（幂等），仅在状态变化时打日志 |
| 自动切档 `match_time_profile` | 跨零点的时段没有命中时，取"配置文件里最后一条规则"的档位。写成 `22:00=powersave,07:00=balanced` 时，凌晨 3 点会错判成 balanced | 回退改为取"规则时间最大"的那条，与原意一致 |
| 统一守护 `daemon_main` | 空闲退出只统计查杀/视频/复核/充电上限，只开了自动切档（或游戏帧率、自更新、推送保活）的设备 30 分钟后守护仍退出，这些功能随之停摆 | 把游戏帧率、自动切档、自更新检查、推送保活一起纳入"还有活干"判断 |
| 开机 `boot_guard` | 只看 uptime < 120s 就累加计数。正常开机也在这个窗口内，于是连续三次正常重启就被判成"连续崩溃"进安全模式 | 守护跑满 5 分钟写 `boot.ok`，下次开机看到上次的成功标记就把计数清零 |
| GPU 限频（Mali/devfreq） | `gpu_hw_max_freq` 为空时直接拿当前 `max_freq` 乘百分比，连进两次省电档就是 60%×60%，频率越切越低 | 基准依次取硬件上限 → 改动前备份值 → 当前值，和骁龙分支一致 |
| IO 调度 `tune_io` | 只在参数非空时才写 `iostats` / `read_ahead_kb` / `nomerges`。性能档写过 `nomerges=2`，切回均衡档参数为空，值就残留 | 参数为空时按备份还原对应节点 |
| 切档 `apply_profile` | 只写新档位的 sysctl，不处理"上一档有、本档没有"的键（如 powersave 的 `tcp_keepalive_intvl`、`vm.page-cluster`），切回均衡后仍留省电值 | 新增 `sysctl_restore_except`：按新档位键集合把备份里其余键写回原值，备份条目保留供最终还原用 |
| 更新屏蔽 `update_backup_once` | 只在备份文件不存在时整体写一次。首次应用只发现了部分更新包，之后系统里又出现新包时备份里没有它，还原会把它留在停用状态 | 每次调用补齐缺失的包（已在备份里的跳过） |
| 云控 `joyose_apply` | 每次应用都用当前库覆盖 `backup/teg_config.db.orig`，第二次写入会把"已被改写过的库"当成官方原库，之后就还原不回去 | 只在首次（备份不存在）时备份原库 |
| 幽灵进程上限 `phantom_current` | 只用 `have_cmd device_config` 判断，只有 `cmd device_config` 的 ROM 上状态永远显示 unknown（实际已经改成功） | 与 `phantom_set` 共用兼容判断 |
| Uperf `uperf_install` | 安装后删掉 `uperf/config`（照搬上游省空间做法），而本模块每次开机都要再匹配一次 SoC，于是第二次开机起一直误报"处理器暂无适配配置" | 不删配置目录；用户配置已存在时直接跳过 SoC 匹配 |
| 温控解锁 `thermal_off` | 关闭解锁只删属性，被停掉的 thermal-engine / mimd-service / mi_thermald 不会回来，用户以为关了温控，实际机器仍在无保护发热 | 关闭时用 `setprop ctl.start` 重新拉起这些服务；切档联动关闭也走同一路径 |
| 电池解锁 `bu_restore` | bind mount 是 `nsenter -t 1 -m` 在 init 命名空间里做的，还原却在当前 shell 的命名空间里 `umount`，基本失败，`unlock off` 后 BAA 仍被遮到重启 | umount 同样走 `nsenter -t 1 -m` |
| 控制台 | 线程优化（A-SOUL）只有命令行入口，界面完全看不到装没装、跑没跑 | 性能卡新增"线程优化（A-SOUL）"开关，显示版本与运行状态，点一下即 on/off |

## 十五、v1.19.6 控制台设计巡检

按页面结构、深浅色、窄屏、交互可达性与只读预览四条线过了一遍控制台。

| 位置 | 问题 | 处理 |
| --- | --- | --- |
| 功能开关 / 电池卡 | 两个容器都叫 `rowSaver`，`$('rowSaver')` 只拿到第一个。结果：点「流量节省」开关会弹出白名单抽屉，而真正的「流量节省白名单」行点了没反应，等于入口失效 | 白名单行改为 `rowSaverList` 并单独绑定，流量开关行不再整行可点 |
| 深色主按钮 | `html[data-theme=dark] .btn` 的权重高于 `.btn.primary`，把强调色渐变整块盖掉，深色下「应用××档」变成灰按钮 | 补 `html[data-theme=dark] .btn.primary` 与 `.danger`，恢复档位强调色 |
| 白名单输入框 | 输入框底色写死浅白、文字用深色主题变量，深色模式下白底白字基本看不见 | 深色单独给底色、描边、文字与占位色 |
| 只读预览 | 所有行点击先判断 Root 桥接，无桥接直接 return。预览时点 DNS / WiFi / 充电上限 / 视频上限 / 白名单全部毫无反应，像坏了一样 | 抽屉照常打开，只在真正写入时提示需要模块页打开的 Root 环境 |
| 卡片玻璃高光 | `::before/::after` 的 `z-index:0` 排在正文之后，高光和描边是压在文字上画的，字发灰 | 改为 `z-index:-1`：仍在卡片底色之上、内容之下 |
| 开关与整行 | `role="switch"` 从不更新 `aria-checked`，span 也不能聚焦；可点击行是普通 div，键盘完全不可达 | 统一 `setSwitch` 写 `aria-checked`，开关补 `tabindex` 与空格/回车；可点击行补 `role=button`、焦点与回车 |
| 对比度 | 深色 `--dim` 只有 #5b6472，9~10px 小字在近黑底上约 3:1；「当前生效」小标签在浅色壁纸上几乎糊掉 | 深色次级文字提到 #7d8798 / #9aa4b4；小标签改半透明白底 + 深色专用底色 |
| 提示条 | 只读提示用 10% 琥珀底 + 灰色小字压在花纹上，读不清 | 改为近实底浅暖白（深色为暗琥珀），字号 11px、正文色，加自身模糊 |
| 顶栏 | 42% 白底滚动时后面的大标题会透出来和页头文字打架 | 提到 88%（深色 90%），仍保留模糊与透光 |
| 壁纸背景 | 作者壁纸花纹很密，卡片再透也压不住小字 | 壁纸整体加一层 24%~30% 白色柔化（深色加深暗层），卡片底色 42%（深色 55%），保留透光但正文可读 |
| 断点 | 600px 起档位卡就排四列，580 宽下每张约 135px，标题和说明都挤；840 起指标 3 列会出现 3+1 | 档位 2 列保持到 840；指标 600 起 4 列；840 起指标 4 列 |
| 320px 窄屏 | 顶栏副标题换行、机型卡右侧内核信息被截成「Adr…」、机型副标题把「骁龙」拆成两行 | 340 以下顶栏只留版本与运行态，机型卡改纵向堆叠，内核信息整行左对齐 |
| 抽屉 | 62% 白底，长列表下底层页面文字会透进来；未选中的圆形选择器描边几乎看不见 | 抽屉提到 90%（深色 86%）；选择器给明确描边与浅底 |
| 其它 | 重复的 `prefers-reduced-motion` 声明；无模糊能力的 WebView 回退只覆盖了卡片；版本占位还写 v1.12.0；顶栏无论守护状态都写「运行中」；刷新失败产生未处理 Promise | 各修一处；顶栏改为守护运行/未运行两态；失败给出提示 |

## 十六、v1.20.0 全机型通用与五个独立页面

这一版的重点不是再加一个开关，而是把「只对某几台机器有效」的部分拆掉，换成按内核实际暴露的节点工作。

### 1. 通用硬件发现层（common/hwtune.sh）

- 频率组：优先枚举 `cpufreq/policy*`，老内核自动退回 `cpu*/cpufreq`；核心归属读 `related_cpus`，再退 `affected_cpus`，最后从目录名推断。
- GPU：先按名字扫全部 `devfreq` 节点（gpu / mali / kgsl / g3d / gpufreq / adreno），再退回 kgsl、mali、ged、`/proc/gpufreq` 等固定位置。频率单位自动分辨 Hz 与 kHz。
- 温控：枚举 `thermal_zone*` 并过滤电池、充电、USB、skin 等无关区域；温度单位按毫摄氏度 / 百分之一度 / 十分之一度 / 整度四种候选值落在 15~110℃ 区间来判定，坏节点（<-20 或 >150℃）直接跳过。
- 内存与 ZRAM：读 `/proc/meminfo` 与 `/sys/block/zram0/mm_stat`，没有 ZRAM 的机器显示「未启用」而不是报错。
- 上层所有功能拿不到节点就跳过，不会因为「机型不认识」整体失效。

### 2. 温度墙（common/thermalguard.sh）

与「温控解锁」是两件事：温控解锁停厂商服务，温度墙只压频率上限，随时可关。

- 阈值 36~50℃，默认关闭；每 20 秒由统一守护读一次最高温。
- 触发时按当前档位 `cpu_max_pct` 与 70% 取更小值压频，回落阈值以下 4℃ 自动恢复，带回差防抖。
- 状态写入 `thermalguard.state`，控制台可看到当前温度、触发时间、压到的百分比。

### 3. 显示管理（common/displaymgr.sh）

刷新率上限/下限、动画速度、屏幕密度、字体缩放，全部走系统公开设置项与 `wm`，不碰 vendor 节点；写入前经 `settings_put_same` 记录原值，`optctl reset` 一并还原。

### 4. 维护（common/maintain.sh）

存储 TRIM（`sm fstrim` → `fstrim -v /data`）、内存回收（`drop_caches`）、应用缓存清理（`cmd package trim-caches` → `pm trim-caches`），执行时间记录在 `maintain.state`；只释放可回收缓存，不杀后台、不动用户数据。

### 5. 控制台五个页面

顶部新增页面导航：总览、调度、温控、显示、维护。每个新功能都有自己的页面，不再把参数塞进抽屉里。

- 调度页：列出每个频率组的核心、当前/硬件上限、governor，GPU 节点名与频率，SoC 型号，温控区数量；可直接切档或还原全部频率改动。
- 温控页：大号温度读数、状态标签、阈值芯片、最近触发时间与压频比例。
- 显示页：四组芯片分别控制刷新率上限/下限、动画、密度、字体，当前值实时回显。
- 维护页：三个操作卡 + 内存 / ZRAM / 数据分区 / 上次执行时间。

### 6. 命令入口

```sh
optctl sched status            # 频率组与 GPU 节点
optctl sched reset             # 还原全部 CPU/GPU 频率改动
optctl tguard status            # 温度墙状态
optctl tguard set 42            # 设为 42℃（off 关闭）
optctl display status           # 显示项当前值
optctl display rate-max 120     # 刷新率上限（auto 恢复）
optctl display anim 0.5         # 动画速度
optctl display dpi 460          # 屏幕密度（default 恢复）
optctl display font large       # 字体缩放
optctl maint trim|drop|clean    # TRIM / 回收内存 / 清缓存
```

## 十七、v1.20.1 CPU / GPU 调频修复

这一版只改调频链路，不动界面结构。

1. **CPU 下限残留**：档位没有下限要求时（均衡 / 省电），旧逻辑不写 `scaling_min_freq`，竞技档留下的 65% 下限会一直顶住新档位的上限，频率被夹在一条线上、看起来像"锁频"。现在没有下限要求就还原到改动前记录的原值。
2. **频率组识别**：策略组只要求 `cpuinfo_max_freq` / `scaling_max_freq` / `scaling_available_frequencies` 任一存在；硬件上限优先 `cpuinfo_max_freq`，缺失时取档位表最大值。老内核 `cpu*/cpufreq` 与只暴露档位表的机型不再被跳过。
3. **GPU 接口层**：新增 `gpu_resolve_iface`，按 devfreq → `gpu_max_clock`（天玑/部分麒麟）→ `max_pwrlevel`（老 kgsl）→ `/proc/gpufreq` 的顺序解析，写入口和节点能力对齐；总线 / 带宽类 devfreq（名字带 bus、bw、ddr、noc 等）直接排除，避免去调总线频率。
4. **竞技档 GPU**：`sys.gpu_force=1` + `sys.gpu_min_pct=45`，上限写到硬件标称、下限抬到 45%，退出后按备份还原；均衡 / 省电档同时还原上限与下限。
5. **限频基准**：没有 `available_frequencies` 的节点，基准优先取模块第一次改动前记录的原值，避免省电档连续进入时 60% × 60% 越切越低。
6. **游戏满血**：进游戏放开 CPU 与 GPU 的逻辑改为同一套通用发现，老内核与 pwrlevel / gpufreq 平台也能生效；退出按备份还原。

## 十八、v1.20.2 帧率反复横跳修复

1. **看门狗不再在游戏里重放档位**：旧版每 300 秒执行一次 `apply_profile`，开头就是 `cpu_restore_all`，等于把游戏满血上限周期性地打回均衡 85%，表现为每隔几分钟掉一次帧。现在游戏模式直接跳过重放。
2. **游戏退出去抖**：识别不到游戏要连续 3 轮（约 15 秒）才还原；游戏加载、切后台回消息、系统弹窗导致的短暂前台切换不再触发"最高刷 ↔ 90Hz"来回切。
3. **分级温控加回差与停留**：回落带从 3℃ 放大到 4℃，且阶段切换后 30 秒内不再回落；升阶段仍立即执行，避免 44℃ 附近 0/1 阶段反复写频率上限。
4. **温度回落主动降阶段**：旧版只在 ≥44℃ 时调用分级温控，温度降下来后没人把阶段收回 0，GPU 下限与 CPU 上限会一直停在限频状态。现在游戏内每轮都交给分级温控判断。
5. **游戏中手动切档**：切档会先还原再按新档写上限，现在切完自动补回游戏满血与 `sched_util_clamp_max=1024`，不会切完就掉帧。
6. **手动刷新率优先**：显示页设过上限后记录到 `dm.manual`，档位切换与看门狗复核都以手动值为准；游戏退出时下限一并还原，不会把屏幕钉死在最高刷。
7. 温控阶段与游戏满血涉及的 GPU 节点改用统一解析层，老 kgsl / MTK 平台也能正确撤下限、回上限。

## 十九、v1.20.3 王者荣耀锁 90Hz 与全机型最高帧率

王者锁 90 不是"刷新率没拉满"，而是三层里只做了一层：

1. **只写 settings 压不住应用投票**。游戏自己调 `setFrameRate(90fps)`，DisplayManager 按内容切到 90Hz 模式，`peak_refresh_rate=120` 形同虚设。
2. **系统上限与面板档位不是一回事**。HyperOS 有时把 144/165 收在底层增强档，`dumpsys display` 只报 120，旧代码就把 120 当成本机最高。
3. **游戏退出/切档时底层锁残留**，会导致下一个场景被钉在最高刷，看起来像"刷新率乱跳"。

本版做法：

- **面板上限三层探测**：`dumpsys display` 的 fps 表 + `SurfaceFlinger` 的 DisplayMode 表取较大值（过滤 240Hz 以上虚拟档），60 / 90 / 120 / 144 / 165 / 185 全部按机器真实模式上报，面板没有的档位不会硬写。
- **底层 1035 锁帧**：竞技档、游戏模式、手动把上限设到面板最高时，按物理分辨率挑最高模式，`service call SurfaceFlinger 1035 i32 <mode>` 钉死显示模式，压住应用自己的 90fps 投票；每次锁完回读 `cur:` 实际刷新率，读不到或偏差超过 3Hz 就判定未锁上并自动退回 settings，不会谎报成功。
- **退出还原**：记录进游戏前的模式 ID，退出游戏、切回均衡/省电、视频模式、`optctl reset` 都会还原原模式，不会把屏幕永久钉在最高刷。
- **系统级帧率覆盖**：进游戏时额外下发 `cmd game set --mode 2 --fps <面板最高> <包名>`（Android 13+ FPS 调节接口），游戏内每 60 秒复核一次；ROM 没实现这条命令时只提示一次并回退到锁帧，不影响其他功能。
- **状态可见**：`optctl display status` 增加 `DM_RATE_NOW`（实际刷新率）与 `DM_RATE_SUPPORTED`（真实档位）；`optctl gamerate status` 增加 `GAME_NOW_HZ`；显示页补 185Hz 档位。
- 适配范围：面板真实存在的模式才生效；120Hz 屏不会凭空出现 144/165，165/185 需要机器本身有该显示模式（含超频 DTBO）。

## 二十、v1.21.0 动态刷新率 / 充电旁路 / 内存管理

本轮参考社区里小米 KernelSU 模块常见的高频需求，新增三项通用能力，每项都有独立页面：

### 1. 动态刷新率（独立页「动态刷新」）
- 触摸时切到上限，松手静止 N 秒后切到下限；上限默认取面板最高（60–185 自动识别），下限 30/60/90/120 可选。
- 触摸节点从 `/proc/bus/input/devices` 按名称关键词自动发现（高通/MTK/各家触控 IC 都覆盖），用 `getevent` 只读监听，不抢占输入事件；没有节点或没有 `getevent` 时页面直接标「不支持」，不会把屏幕卡在最低档。
- 切换先写 settings（peak/min/user/miui + 关智能刷新），上限档再叠 SurfaceFlinger 1035 底层锁；静止档解除底层锁，避免残留。
- 游戏、视频前台自动让位给已有策略；息屏不动作；关闭后交回档位策略并还原。
- 独立 2 秒调度循环 + 守护 15 秒兜底，静止 3 秒这类粒度不会被主循环拖成十几秒。

### 2. 充电旁路（独立页「充电旁路」）
- 按机型探测 `input_suspend` / `charge_disable` / `battery_charging_enabled` / `charging_enabled`，有哪个用哪个，一个都没有就标「不支持」，不硬写未知节点。
- 开启时记录原值，关闭按原值还原；守护每 60 秒复核一次，防止系统服务改回。
- 重启后自动关闭并恢复充电，避免旁路状态让电池长期亏电；页面显示电池状态、实时电流、电量与控制节点。

### 3. 内存管理（独立页「内存」）
- 读取 `/proc/meminfo`、`/proc/swaps`、`/sys/block/zram0`，展示物理内存、页缓存、交换/ZRAM 与压缩占用。
- swappiness 60/100/150/200 四档，改前备份原值；`vfs_cache_pressure` 可调；支持 `drop_caches=3` 回收页缓存与 `compact_memory` 内存压缩。
- 全部走 `/proc/sys/vm`，不依赖 SoC；`optctl reset` 会还原 swappiness 并清理三项新功能的状态。

### 页面与命令
- 顶部导航新增「动态刷新」「充电旁路」「内存」三页，各自独立状态卡与开关，不改动原有总览/调度/温控/显示/维护页。
- 命令：`optctl dynrefresh status|on|off|min|max|idle|hold`、`optctl bypass status|on|off`、`optctl mem status|swappiness|pressure|reclaim|compact|reset`。


## 二十一、v1.21.1 全机型 / 全处理器适配巡检

这一轮不再新增功能，只把各模块里"默认这台机器长这样"的地方改成能力探测 + 安全回退。

### 充电与电源
- **充电上限单位自适应**：`charge_control_limit` 在不同厂商分别是 µA（如 3000000）和百分比（100）。旧代码停充写 80、恢复写 100，在 µA 节点上等于一直停充。现在按原值量级判断：大数值按 µA 写 0 停充、按备份原值恢复；小数值仍按百分比处理。
- **插电检测补全**：除 `ac/usb/wireless` 外，扫描 `dc/main/pcb` 及全部 `power_supply/*/online`，避免非标准命名的机型误判"未插电"。
- **容量单位自适应**：`charge_full_design` 有的内核给 µAh（5000000），有的直接给 mAh（5000）；以 20000 为界自动换算，不再把 5000mAh 算成 5mAh。
- **循环次数补扫**：`bms`、`BAT0` 以及任意 `power_supply` 子目录里的 `cycle_count` 都能读到。
- **充电旁路全量探测**：不再写死 `battery/` 四个节点，遍历全部 `power_supply` 目录；发现节点后先写回原值做 no-op 探测，只读节点会被排除，避免"显示支持但写不进去"。

### 内存与存储
- **ZRAM 多设备**：不再固定 `zram0`，按 `disksize` 自动选主设备（部分机型 swap 在 `zram1`）；`mem_used_total` 缺失时回退 `mm_stat` 第三列。
- **IO 调优过滤虚拟盘**：在原有 `loop/ram/zram` 基础上排除 `dm-*`、`md*`、`nbd*`、`rbd*`，避免把参数写到 device-mapper 虚拟设备。

### 温控与调度
- **温度区回退**：优先跳过电池/充电/USB/外壳区；若过滤后没有任何区（部分机型只暴露 `skin` 或 `pa`），退回全量（仅排除电池与充电），温度墙不会因找不到 zone 直接失效。
- **温度墙让位游戏**：游戏模式已有 44/47/50/53℃ 四级策略，温度墙在游戏内不再重复压频，避免 70% 与 90% 两套上限互相打架。
- **电池上限让位旁路**：旁路开启时跳过电池养护 tick，避免 60 秒后把旁路的停充状态改回去。

### 显示与刷新率
- **动态刷新优先**：`dr.conf` 开启时档位应用与看门狗直接跳过，不再每 5 分钟覆盖一次动态刷新目标（表现为周期性抖一下）。
- **档位合并 SurfaceFlinger**：显示状态里的 `DM_RATE_SUPPORTED` 不再只信 `dumpsys display` 的 60/90/120，和 SF 模式表合并去重，144/165/185 机型能正确显示。
- **手动刷新率补齐 MIUI 键**：显示页设上限时同时写 `user_refresh_rate` / `miui_refresh_rate` / `is_smart_fps=0`，避免只写 `peak_refresh_rate` 在部分 HyperOS 机型不生效。
- **触控 IC 关键词扩充**：新增 ilitek / himax / jadard / chipone / sitronix / zinitix / imagis / hideep / nvt / ft5 / gt9 / sec_touch 等，动态刷新对非主流触控方案也能识别。

### 验证
- 全部脚本 `sh -n` 通过；桩环境验证：µA 节点停充写 0、恢复写回 3000000；`dc/online=1` 判定已插电；`zram1` 被选为主设备；`skin` 单区回退后温度墙读到 40℃；`DM_RATE_SUPPORTED=60,90,120,165`；旁路扫描到 `battery/input_suspend` 与 `charger/charge_disable`；动态刷新开启时 `refresh_apply` 直接返回。


## 二十二、v1.21.2 刷写失败修复

本轮只改安装链路，不动运行逻辑。

### 已修复
1. **update-binary 权限**：旧包里该文件是 `0666`，部分 Magisk/KernelSU/APatch 管理器解压后直接执行会因无执行位失败。现固定 `0755`，并规范全包权限（脚本 0755、配置/网页 0644、二进制 0755）。
2. **框架安装失败假成功**：`install_module` 返回非 0 时旧代码仍 `exit 0`，管理器显示成功但模块没落盘。现在返回非 0 会打印提示并转入内置安装流程。
3. **内置流程模块不落盘**：兜底安装只创建了 `/data/adb/modules/<id>` 空目录，模块本体留在 `modules_update`。现在安装结束会移动到正式目录，并校验 `module.prop` 存在，失败明确 abort。
4. **解压工具覆盖不全**：补 `/data/adb/apatch/busybox`、`/data/adb/ksud/busybox`、`/system/bin/unzip`，避免 APatch / KernelSU-Next 上找不到 unzip。
5. **安装阶段资源路径**：`customize.sh` 现在把 `MODDIR` 指向本次解压目录，A-SOUL 与 Uperf 的内置资源能在安装阶段正确找到，不再出现"落地文件失败"。
6. **复制兜底**：`mv` 失败时先试 `cp -a`，再试 `cp -R`，最后才 abort，兼容精简 busybox。

### 验证
- `sh -n` 通过；用替换 `/data/adb` 为临时目录的模拟入口跑内置流程，确认解压、执行 customize、移动到 `modules/<id>`、`module.prop` 校验全部通过。
- 压缩包 `unzip -t` 无错误，`update-binary` 在 zip 内权限为 `0755`。


## 二十三、v1.22.0 浅色壁纸控制台与全管理器刷入加固

### 浅色控制台
- 浅色模式改为「樱雾玻璃」：`bg-wallpaper.jpg` 仍是底层壁纸，不替换、不删除，只叠一层低透明度粉白薄雾保证文字可读。
- 卡片由米黄底改为半透明白磨砂；首页性能主卡同步改为浅色磨砂，不再用深色块压住壁纸。
- 顶栏、底栏、全部功能抽屉、确认弹层、Toast 统一为粉白玻璃；页面标题增加薄雾底板。
- 修复「全部功能」抽屉里标题与说明挤在一行的问题；桌面预览保持 390px 取景，真机 ≤520px 自动铺满 WebView。
- 八个页面、全部开关、档位切换、日志与命令行入口保持原样，深色模式不受影响。

### 刷入加固
- 内置安装流程改为「旧模块备份 → 新模块落盘 → `module.prop` 校验 → 删除备份」；任一步失败自动恢复旧版，不再出现升级把旧模块删没。
- 解压工具覆盖 Magisk / KernelSU / KernelSU-Next / APatch 常见 busybox 路径，并保留系统 `unzip` 兜底。
- 安装权限规范为目录 `0755`、普通文件 `0644`，仅 `update-binary`、`optctl`、开机脚本、A-SOUL 与 Uperf 二进制保留 `0755`。
- 非 arm64 ABI 自动跳过内置 Uperf / A-SOUL 二进制，其余网络、显示、温控、电池、内存优化照常安装。

### 验证
- 全部 shell 脚本 `sh -n` 通过；`optctl version` / `profiles` / `help` 无加载错误。
- 控制台真值门 25/25 通过，八个页面与六个真实界面状态均可切换。
- 压缩包 `unzip -t` 无错误，`META-INF/com/google/android/update-binary` 在包内权限为 `0755`。


## 二十四、v1.23.0 临时 Root 全范围适配与深色夜樱控制台

临时 Root 是“只对当前开机会话提权”的访问方式，不是独立 Root 框架。它的关键差异是：完整重启后 Root 消失，`post-fs-data.sh` 可能完全不执行，部分工具只给 root shell、不提供模块管理器。本模块没有 `system/` 分区文件，也不依赖开机挂载，因此重点是把“开机脚本依赖”拆成“late-load 入口 + 会话内应用 + 手动兜底”三层。

### 覆盖的临时 Root 形态

| 形态 | 入口 | 本模块行为 |
|---|---|---|
| KernelSU late-load（DirtyFrag / GhostLock / TimerRoot / 落花流水等） | `ksud late-load` 拉起 KSU | `late-load.sh` 先落网络参数、写会话标记，并在电池解锁开启时运行期 bind 屏蔽老化 HAL；`service.sh` 由 KSU 自动执行，跳过开机等待直接做运行期应用 |
| 寻风等“面具环境”类工具 | 安装模块后软重启/重新加载 | 能执行 `service.sh` 时按临时会话处理；不能执行时用 `session apply` 手动重跑 |
| 只给 root shell 的工具 | 解压 ZIP 后直接执行 | `temp-run.sh` / `optctl session apply`，不安装模块、不改 boot |
| KernelSU 热安装 | 管理器内刷入 ZIP | `customize.sh` 请求热安装，`hotinstall.sh` 停旧守护并后台提交应用，不必等重启 |
| Shizuku / 无 Root | 只读打开 WebUI | 保持只读预览，不伪装成可用 Root |

### 会话识别与状态
- 新增 `common/session.sh`：按 `KSU_LATE_LOAD` / `KSU_RUNTIME_MODE=late-load` / SELinux `u:r:ksu:s0` / 模块路径 / `post-fs-data` 标记综合判断，输出 `temp`、`stale`、`persistent`、`preview` 四种会话状态。
- 会话标记写入 `$NETOPT_DATA/session.conf`，记录 `boot_id`。重启后 `boot_id` 变化会自动识别为 `stale`，不会把上次临时会话的“已应用”状态误报成当前生效。
- `optctl info` 新增 `SESSION_MODE`、`SESSION_ROOT`、`SESSION_SOURCE`、`SESSION_APPLIED`、`SESSION_NOTE`、`SESSION_LIMITS`，控制台据此显示提示条。

### 命令与入口
- `optctl session status`：查看提权来源、会话开始时间、是否已应用、临时限制。
- `optctl session apply [--bg]`：不重启，立即重跑一次运行期应用；`--bg` 供 WebUI 使用，避免 30 秒 exec 超时。
- `optctl session stop`：停止会话守护，保留已写入改动。
- `optctl session restore`：还原会话改动并清除会话标记。
- `temp-run.sh`：纯 root shell 场景的一键入口；模块没有安装到 `/data/adb/modules` 时，先尝试解压目录内 `.data`，不可写再回退到 `/data/local/tmp/hyperos4_opt`。
- `late-load.sh`：KernelSU late-load 专用，替代不执行的 `post-fs-data.sh`；做网络参数、会话标记与电池老化 HAL 的运行期屏蔽，不强行写 `ro.*`。
- `hotinstall.sh`：KernelSU 热安装收尾，旧守护先停，再后台提交应用。

### 深色夜樱控制台
- 深色模式不再使用纯黑石墨底，改为「夜樱墨玻璃」：`bg-wallpaper.jpg` 仍在最底层，上面压深梅色薄雾，粉色花纹只作为暗处底纹出现。
- 卡片改为半透明烟熏玻璃，hero 保留最深的一层，白字对比度优先；页面标题增加薄雾底板，避免壁纸线条穿过标题。
- 顶栏、底栏、全部功能抽屉、确认弹层、Toast、临时 Root 提示条统一为深梅玻璃；主色仍随档位流动（均衡蓝、省电绿、性能橙、竞技紫）。
- 浅色模式与 `bg-wallpaper.jpg` 均未改动；深浅切换只换 CSS 变量与背景叠层，不动任何功能交互。

### 能力边界
- 临时会话承诺运行期能力：网络参数、DNS、调度/温控/显示/内存、Joyose、更新屏蔽、电池养护、查杀、视频适配、动态刷新、充电旁路等，按运行时节点与系统服务能力执行。
- 临时会话不承诺：`post-fs-data` 的 initrc/preinit 注入、`ro.*` 早期只读属性、依赖下一次开机的模块挂载。电池解锁改为运行期 bind 屏蔽 HAL 并 stop 老化服务，重启即随内存挂载一起消失。
- 重启后 Root 消失，所有易失节点/属性由系统自然恢复；配置仍保存在数据目录，重新提权后 `session apply` 会按配置重放。

### 验证
- 全部新增/修改脚本 `sh -n` 通过。
- `KSU_LATE_LOAD=1` 桩环境下 `optctl info` 输出 `SESSION_MODE=temp`、`SESSION_ROOT=KernelSU Late-Load`；`session status` 能读到 `boot_id` 与限制说明。
- `session apply --bg` 能写入 `session.state=running` 并返回，不阻塞 WebUI。
- 控制台新增临时会话提示条：浅色模式为暖橙玻璃、深色模式为半透明琥珀；`bg-wallpaper.jpg` 未替换、未删除。
- 压缩包结构、权限与 `update-binary` 仍按 v1.22.0 的刷入链路校验。


## 二十五、v1.24.0 临时 Root 全范围续作

本章接第二十四章，继续把“临时 Root 不是一种 Root，而是一类只对当前开机有效的提权方式”落实到代码里。

### 提权来源识别
- `common/session.sh` 不再只用 SELinux `u:r:ksu:s0` 判断 late-load。持久 KernelSU 的 `su` shell 也可能在这个域里，旧写法会把每次普通 Root 误标成临时会话。
- 现在按 `KSU_LATE_LOAD`、`KSU_RUNTIME_MODE=late-load`、`KSU`/`KSU_VER`/`KSU_NEXT`/`SUKISU`/`REKSU`/`BAKASU`/`FINASU`、`/data/adb/ksu|suksu|bakasu|finasu`、APatch、Magisk、纯 root shell 逐级识别，输出 `KernelSU Late-Load`、`KernelSU`、`APatch`、`Magisk`、`Root Shell`。
- `service.sh` 后跑时可能拿不到 `KSU_LATE_LOAD`，会话标记里保留最初的 `late-load` 来源，状态仍显示 `KernelSU Late-Load`。
- 没有 `post-fs-data` 会话标记时，`service` / `optctl` / `info` 直接判 `temp`，不再用“开机 5 分钟内就是持久 Root”的启发式，避免面具环境刚提权被误判。

### 会话来源保留
- 同一开机会话里，`service.sh` / `optctl` 继续沿用最初的 `late-load`、`hotinstall`、`temp-run` 来源，不再被覆盖成泛化的 `service`/`optctl`。
- 重启后 `boot_id` 变化仍判 `stale`，不会继承上一会话的“已应用”。`optctl session status` 增加“会话来源”一行；控制台提示条显示“KernelSU Late-Load · late-load”这类来源组合。

### 电池解锁在临时会话的落地方式
- 持久 Root 继续在 `post-fs-data.sh` 里赶在 HAL 启动前屏蔽 BAA。
- 临时会话已经开机，`late-load.sh` 改为对 init 命名空间做运行期 bind 屏蔽，并 `ctl.stop` 老化服务、结束残留进程；只改内存挂载与运行状态，重启自然还原。
- 该动作仅在 `unlock=on` 且非安全模式时执行；失败会写 warn 日志，随后由 `service.sh` 的运行期流程继续重试。

### 热安装与纯 root shell
- `customize.sh` 仅在安装器设置 `KSU_HAS_HOT_INSTALL=true`（KernelSU 支持热安装）、模块没有 `system/` 且存在 `hotinstall.sh` 时请求 `MODULE_HOT_INSTALL_REQUEST=true`，并指定 `MODULE_HOT_RUN_SCRIPT=hotinstall.sh`。不支持的管理器不会收到请求，自动回退到重启生效。
- `hotinstall.sh` 先停旧守护，再后台提交 `optctl session apply --bg`，不超过安装器 30 秒等待。
- `temp-run.sh` 继续支持解压目录直接运行；数据目录在 source 之前回退，避免 `NETOPT_DATA` 已按默认路径算好。

### 能力边界
- 临时会话可用：网络、DNS、调度、温控、显示、内存、Joyose、更新屏蔽、电池养护、查杀、视频适配、动态刷新、充电旁路；KernelSU late-load 路径下，电池解锁还可用运行期 bind 屏蔽 HAL。
- 临时会话不可用：initrc / preinit 注入、`ro.*` 早期只读属性、依赖下一次开机的分区挂载。代码与日志明确标注，不伪装成功。

### 验证
- `sh -n` 覆盖 `common/session.sh`、`late-load.sh`、`hotinstall.sh`、`temp-run.sh`、`optctl`、`service.sh`、`customize.sh`。
- `KSU_LATE_LOAD=1` 桩环境下 `optctl info` 输出 `SESSION_MODE=temp`、`SESSION_ROOT=KernelSU Late-Load`、`SESSION_SOURCE=late-load`。
- 持久 KSU 桩环境（`KSU=true`、无 `KSU_LATE_LOAD`）输出 `SESSION_ROOT=KernelSU`，不再误标 late-load。
- `session apply --bg` 在临时会话写入 `session.state=running` 后返回，完成时写 `done` 与 `applied=1`。

## 二十六、v1.24.1 控制台默认浅色

- `webroot/index.html` 的根节点静态写为 `data-theme="light"`，`theme-color` 同步为 `#f7eff4`。即使脚本尚未执行，首帧也不会先闪一下深色。
- `initTheme()` 改为“只有记录里明确是 `dark` 才用深色”，其余情况（首次打开、清过缓存、WebView 隔离存储、读取异常）一律浅色。系统深色模式不再影响默认值。
- 手动点右上角按钮仍可切到深色，并写入 `h4_theme`；刷新后保持用户选择。
- 浅色仍为樱雾玻璃，`bg-wallpaper.jpg` 未替换、未删除；深色夜樱只是可选主题。
- 已用 390×844 校验：默认浅色、点按钮变深色并可持久化、清空 `localStorage` 后回到浅色，无脚本报错。

## 二十七、v1.24.2 应用等待不再卡死

### 问题现象
真机上点“应用档位”后，界面会停在“后台仍在应用…这段时间可以正常使用手机”，按钮全部无响应，只能退出 WebUI 重进。

### 原因
- `doApply` 只靠 `pollState` 的 40 次轮询收尾。后台 `optctl apply` 若被管理器掐断（临时 Root 下尤其常见），`apply.state` 会永久停在 `running`，轮询也拿不到 `done`。
- 等待层没有关闭入口，期间 `busy=true`，所有按钮都被拦掉，看起来就是“卡死”。
- 等待层底色写死深色 `rgba(5,6,8,.70)`，浅色模式下像一层黑纱。

### 改动
- 等待层可点任意处关闭：关闭时复位 `busy`、恢复按钮、清掉开关的 busy 动画，提示“后台仍在继续，稍后下拉刷新”。
- 应用流程加 28 秒硬兜底：超时自动收尾并提示已提交，不再无限转圈。
- 页面级操作（调度/温控/显示/维护等）加 25 秒 `Promise.race` 兜底，桥接无回调也能自己结束。
- 等待文案加副行“应用较慢时点任意处可先关闭等待”。
- `optctl apply_state_get` 记录 `ts` 心跳；`running` 超过 3 分钟无更新一律返回 `stale`，控制台与状态行都不会再被上次的残留状态绑住。
- 浅色模式等待层改为 `rgba(250,246,241,.72)` 粉白玻璃，文字改深色，转圈描边加深。

### 验证
- 桩桥接模拟 `APPLY_STATE=running` 常驻：4 秒后文案切到“后台仍在应用”，副行出现；点击等待层立即关闭，按钮恢复可点，无脚本报错。
- 默认浅色下等待层为浅色玻璃，不再是黑纱。

## 二十八、v1.24.3 卡顿治理与视频高刷

### 一、控制台卡顿

- 主因是卡片背景模糊：首页十余张 `.card` 每张都带 `backdrop-filter: blur(26px)`，盖在固定的整屏壁纸上。WebView 每次滚动都要对这些大区域重新做高斯采样，越往下滑越费，真机表现为滑动发涩、点按钮慢半拍。
- 卡片不再做背景模糊，改用更深一档的渐变底色保证正文对比，阴影收敛到 `0 12px 30px`，并加 `contain: layout style` 隔离重排范围。
- 顶栏 18→12px、底栏 30→16px、底部浮条 24→14px、抽屉 24→14px、确认层 18/20→10px、页头 18→20→10px；主视觉卡与深色主视觉卡直接去掉模糊（面积最大，收益最高）。
- `--blur` 变量三处定义统一为 `blur(14px) saturate(1.2)`，其余仍在用变量的层级跟着降。
- 新增「流畅模式」（显示页）：关闭全部半透明模糊、循环光带动效与网格纹理，开关状态存 `localStorage.h4_lite`；`navigator.hardwareConcurrency <= 4` 或 `deviceMemory <= 3` 的机型默认自动开启。也可用 `?lite=1` / `?lite=0` 强制。
- 流畅模式下顶栏、底栏渐变尾部由透明改为实底，避免内容从半透明区透出来压字。
- 顺带修掉浅色主题下开关打开仍显示为关闭的样式优先级问题（`html[data-theme="light"] .sw` 压过 `.sw.on`）。

### 二、视频平台跑不上高刷

- 旧逻辑把所有视频 App 的刷新率上限钳到 `video_hz`（默认 90），B 站与 YouTube 还被算进“长视频”，在长视频省电打开时直接压到 60。120Hz 屏上，看 120fps 内容也只有 60/90，正是“视频平台不可高刷新率运行”。
- 新增高刷平台名单（抖音、快手、小红书、B站、YouTube、知乎视频等），这些平台不再套 90Hz 固定值。
- `video_hz` 增加 `0 / auto / peak` 语义，默认改为 `0`（跟随屏幕峰值）；`60 / 90 / 120` 仍可手动锁上限，超出面板峰值自动收敛。
- 长视频名单只保留影视剧平台（爱奇艺、腾讯、优酷、芒果、Netflix、Disney+ 等），B 站、YouTube 移出。
- 进入视频模式时除 peak/user/miui 外同时写 `min_refresh_rate`，并在目标等于面板峰值时补一层 `SurfaceFlinger 1035` 锁帧，压住播放器自己投的 60/90fps 投票；退出时交回档位策略并还原底层模式。
- 控制台视频刷新率抽屉新增「跟随屏幕」选项，显示页文案同步改为“按面板峰值放开”。

### 验证
- 390×844 浅色/深色、流畅模式开与关：`.card` 上 `backdrop-filter` 计算值均为 `none`，深色 `.card` 不再命中 `var(--blur)`，无脚本报错。
- 纯函数验证：`refresh_max=120` 时抖音/B站输出 120，爱奇艺在省电打开时输出 60，`video_hz=90` 时抖音输出 90，`video_hz=120` 且省电关闭时爱奇艺输出 120。

## 二十九、v1.24.4 功耗巡检与修复

### 一、查出来的耗电点

1. **智能刷新被全档关闭（最贵的一处）**：`refresh_apply` 对每个档位都写 `is_smart_fps=0`，等于把 MIUI 的智能刷新关掉，面板恒定停在 peak。均衡档 peak=90 时，看静态内容、读电子书也一直是 90Hz，比系统默认（静止回落 60）多耗一截。
2. **视频模式把面板钉在峰值**：上一版为了让视频"跑满高刷"，进了视频就写 `peak=min=峰值` 并关智能刷新，播 24fps 视频也按 120Hz 刷，整段播放都在最高功耗。
3. **守护心跳不区分亮息屏**：统一守护恒定 15 秒唤醒一次，夜里待机也不停。
4. **动态刷新的 2 秒调度循环**息屏照跑，一晚多出上千次唤醒。
5. **参数复核与安全查杀不看屏幕状态**：息屏时仍然每 5 分钟重放参数、每 30 分钟全量扫 /proc。
6. **切档残留 min=peak**：备份文件缺失时（清过数据、首次落地），上一档写的 `min_refresh_rate=peak` 不会还原，切回均衡也继续钉死最高刷新。
7. **Wi-Fi/蓝牙常扫**在均衡档保持系统默认开启。
8. **息屏锁屏时视频模式不退出**：`video.mode` 与抬起的 `sched_util_clamp_min` 会一直留着。

### 二、改动

- 新增 `refresh_smart_fps`：日常/省电档写 `is_smart_fps=1`（按画面在 peak 与 min 之间升降），只有性能/竞技档、以及手动把上限锁到面板峰值时才写 0。新增配置 `smart_fps=auto|on|off`，`optctl power smartfps` 与显示页「智能刷新」卡片可改。
- 视频模式：只放 `peak` 上限，`min` 压到最低可用档（通常 60），保留智能刷新；不再写 `min=peak`、不再做 1035 底层锁帧，滑列表仍能冲到峰值，静止画面自动回落。
- 守护心跳：亮屏 15s、息屏 45s；参数复核实屏 900s；安全查杀只在亮屏执行（息屏延后，不丢任务）；息屏检测到 `video.mode` 直接退出并还原。
- 动态刷新 2 秒调度循环：息屏改 15 秒。
- `refresh_apply` 非性能档加兜底：`min_refresh_rate` 若仍高于最低档（备份缺失的残留），显式压回 60。
- 均衡档关闭 Wi-Fi/蓝牙常扫（切到性能/竞技或"全部还原"会还回原值）。
- 新增 `optctl power status`：一屏打印档位、面板峰值、peak/min/智能刷新实际值、守护心跳、视频模式、动态刷新、待机省电、常扫、Wi-Fi 省电、充电上限、温控解锁、Uperf 状态，并给出针对性提示。

### 三、验证
- 桩环境（面板 120Hz，`settings` 写入落库）：
  - balanced → `peak=90 / min=null / smart=1`
  - powersave → `peak=60 / min=null / smart=1`
  - performance、gaming → `peak=120 / min=120 / smart=0`
  - `smart_fps=off` 强制时 balanced 也写 0，`smart_fps=on` 时 performance 也写 1
- 视频：抖音（跟随峰值）`peak=120 / min=60 / smart=1`，爱奇艺（长视频省电）`peak=60 / min=60 / smart=1`，退出后回到档位值。
- 残留场景：手工把 `min_refresh_rate` 写成 120 并删掉备份，`refresh_apply balanced` 后回落为 60。
- `optctl power status` 在桩环境输出完整清单，无脚本报错；`sh -n` 覆盖全部改动脚本。

## 三十、v1.25.0 更新屏蔽重做与临时 Root 稳定性

### 一、这次修的是什么

两个问题叠在一起：一是「屏蔽系统更新」沿用 `pm disable-user` 冻结更新客户端；二是电池解锁/温控解锁里用 `kill -9` 强杀厂商服务。两者在**临时 Root（late-load）**下都会把系统界面拖崩，表现就是「开一下模块，手机自己重启」。

- 冻结 `com.android.updater`：HyperOS 的更新客户端是常驻系统组件，被冻结后它注册在 system_server 里的 binder 反复重连，部分机型直接表现为系统界面被 watchdog 拉起。业界实测结论也是「可卸载、不建议冻结」。
- `kill -9` 厂商 HAL：SIGKILL 之后，充电/电量/温控客户端手里握着的是一个死 binder，下一次查询就抛异常，system_server 连带重启。
- 运行期改 `ro.*`：`ro.build.version.incremental` 这类属性在 system_server 初始化时已被读进内存，运行期强改会让 PackageManager 前后不一致，是「刷完模块重启一次」的经典来源。

### 二、更新屏蔽的新实现

1. **主手段**：`pm uninstall --user 0` 把更新客户端对当前用户移除（等同系统设置里可回滚的卸载），恢复用 `cmd package install-existing --user 0`。不冻结进程、不改系统分区，重启后依然有效。
2. **网络层兜底**：取更新客户端的 UID，用 `iptables` 的 `owner --uid-owner` 在 OUTPUT 链上挂 `H4OTA` 链，只拦 80/443。即使系统把包重新装回，下载也走不通。开启时按幂等写入（`-C` 判断后 `-A`），关闭时整链清空删除。
3. **版本号伪装（可选，默认关）**：学的是「改增量号让 OTA 查不到更新」的思路，但只在 `post-fs-data`（持久 Root 的早期阶段、Zygote 之前）通过 `resetprop -n` 给 `ro.build.version.incremental` 与 `ro.mi.os.version.incremental` 加 `-h4ota` 后缀；运行期不写、临时 Root 直接跳过并记日志。这样既拿到了「查不到更新」的效果，又不会出现属性前后不一致导致的系统重启。
4. **OTA 安装保护**：`/data/ota_package`、`/data/ota` 下存在待安装 zip 时，本次完全不动作，避免把 update_engine 正在做的事打断。
5. **开机重试**：开机阶段 PackageManager 可能没完全就绪，移除失败会在 5 秒后重试，最多 3 次；仍失败则保留网络层拦截并明确报错，不再假装成功。
6. **去掉 `set-enabled 3` 兜底**：`DISABLED_UNTIL_USED` 是「首次使用才启用」的中间态，HyperOS 的更新服务会反复尝试拉起它，反而是不稳定因素。

新增 `optctl update-spoof on|off|status`，控制台「屏蔽系统更新」下方多了「版本号伪装」开关（说明文案同步改正，不再写「改写运行时版本号」）。`optctl update-block status` 会打印移除的包、UID、网络层状态、当前增量号与候选包。

### 三、稳定性修复

- `bu_kill_hal` 不再 `kill -9`，统一走 `bu_stop_services`；后者只允许停名字里带老化语义（antiaging / batteryaging / baa 等）的服务，其他一律拒绝。
- 温控解锁对 `mi_thermald` 改为 `safe_stop_service` 优雅停止，`killall` 只作兜底且去掉 `-9`。
- `safe_stop_service` 黑名单补入 `update_engine`、`ota`、`installd`、`zygote`、`system_server`、`vold`、`netd`、`servicemanager`、`apexd`。
- `post-fs-data.sh` 只调用 `update_spoof_early`（早期），`service.sh` 只做移除与拦截（运行期），两者职责不再交叉。

### 四、验证

- 桩环境（`pm` / `cmd` / `iptables` / `am` / `getprop` 全部打桩）：
  - 首次 `update-block on`：`pm uninstall --user 0 com.android.updater` 执行一次，状态文件写入 `removed=/uids=/netguard=on`，iptables 依次判断并挂 `H4OTA` 链、80/443 REJECT。
  - 二次 `update-block on`：只回读状态，不再触发 `pm uninstall`（幂等）。
  - `update-block off`：`pm install-existing --user 0` 装回，iptables 链被 `-F`/`-X` 清掉，状态文件删除，`update_is_on` 回到 `off`。
  - `update-spoof status`：正确输出配置值、当前增量号与目标增量号。
- `sh -n` 覆盖 `common/update.sh`、`common/battery_unlock.sh`、`common/functions.sh`、`common/custom.sh`、`post-fs-data.sh`、`optctl`。

## 三十一、v1.25.1 控制台加载加固

### 一、现象

真机打开模块 WebUI 后整片白屏，状态栏正常、连顶栏与标题都没有，属于「页面根本没画出来」而不是「数据没取到」。

### 二、处理

1. **首帧能力检测**：在 `<head>` 最前面放一段极小脚本，判断 `backdrop-filter` 是否可用、UA 里 Chromium 主版本是否低于 110。任一不满足就直接给 `<html>` 加 `lite compat`，整页改走实底、无模糊路径——旧 WebView 上「玻璃卡片叠壁纸」是最容易把渲染层压垮的组合。
2. **样式兜底**：补 `top/right/bottom/left` 版 `.stage`（`inset` 老内核不认）、`@supports not` 覆盖、`html.compat` 与 `html.nocss` 两组实底规则。这样即使模糊、`dvh`、`env()` 全部失效，正文依旧可读。
3. **6 秒启动看门狗**：主界面 6 秒内没画出有效高度时，把失败原因（脚本报错或"未完成首屏渲染"）、UA、以及「打开极简版」入口直接铺在页面上。白屏变成可读的诊断信息。
4. **极简版 `webroot/lite.html`**：零壁纸、零模糊、零外部资源，纯静态样式 + 一个执行桥接。可读版本/档位/会话/更新屏蔽状态，可执行「重新应用当前档位」「屏蔽/恢复系统更新」。它也是判断根因的开关：极简版能开而主页面白屏 → 渲染兼容问题；两个都白 → 模块目录里的文件没被加载（重装即可）。
5. **流畅模式不再反悔**：主脚本原先把 `lite` 按核心数/内存重新 `toggle`，会把首帧判定的兼容状态撤掉；现在检测到 `compat` 就强制 `lite`。

### 三、验证

- Chromium 390×844：主页面 `#app` 高度 844、`bootFail` 保持 `display:none`、无 pageerror；`lite` 正常置位。
- 极简版：无桥接时正确显示「未注入（只读预览）」与 UA/内核版本/核心数，按钮点击不报错。
- 交互回归：两个开关点击均走只读预览提示，无脚本异常。

## 三十二、v1.26.0 档位实效修正（真机采样定位）

### 一、采样里看到的事实

主人给的四份采样（抖音 14/21/33 行，王者荣耀 419 行，1 秒一格）：

- 抖音：FPS 均值 46.7 / 47.1 / 36.5，三次都伴随 4~17 次卡顿，CPU 温度最高 95.6 / 97.3 / 97.6℃；CPU0-3 恒定 2400kHz、CPU4-7 恒定 3300~3730kHz，而 CPU 占用只有 45%~56%。**频率被钉在最高，负载却不高**——不是游戏场景，是模块自己加的算力地板。
- 王者荣耀：FPS 均值 71.2（中位 77），卡顿 65 次、大卡顿 18 次；CPU 占用均值 **92.2%**，而 CPU0-3 只有 2000kHz、CPU4-7 只有 2900kHz，GPU 大部分时间 169~174MHz，温度 96.6℃。CPU 顶格、GPU 闲着、频率还被压着——这是**均衡档 85% 上限**的特征，游戏模式根本没生效。

### 二、改了什么

1. **视频模式不再抬算力下限**：删掉 `sched_util_clamp_min=512` 与 `_rt_default=512`。视频硬解不需要 50% 的算力地板，这一条就是抖音 97℃ → 硬件热降频 → 45fps 的链条起点。
2. **省电档删掉全局天花板**：`sys.uclamp_max=384` 等于把全机算力锁在 37.5%，滑动、解码、切应用全部顶格，是"省电档一开就卡"的直接原因；只保留 `cpu_max_pct`，并从 65% 调到 72%（仍旧低于均衡档）。
3. **性能档**：去掉 `uclamp_min=512`，CPU 下限 50%→35%。重载场景本来就会自己冲高频，地板只在待机时白烧电、常态把温度顶高。
4. **竞技档**：`uclamp_min` 768→640，下限 65%→55%，保留 GPU 不降档与 boost。
5. **均衡档**：CPU 上限 85%→92%。85% 在 8 核机上正好把大核压到 2900kHz，一旦游戏识别失败就永久封印。
6. **前台识别重做**（王者没进游戏模式的根因）：
   - 先读 `dumpsys activity activities` 的 `mResumedActivity`（3 秒缓存）；
   - 退回 `/proc` 时只取 `top-app` 且 `oom_score_adj` 最优先的主进程，不再"谁 PID 小就是谁"；
   - 包名统一折叠 `:子进程`（`com.tencent.tmgp.sgame:MSF` → `com.tencent.tmgp.sgame`），这是名单比对一直失败的直接原因。
7. **游戏温控改结温口径**：80℃ 撤 GPU 下限 / 85℃ 90% / 90℃ 80% / 94℃ **75%**。旧版第 4 档写的是"回到档位上限"，等于在 96℃ 把频率放开，然后靠硬件强制降频，帧率就在 71↔90 之间抖。
8. **温度墙默认打开**：85℃ 触发、压到档位上限的 75%，阈值范围从 36~50 放宽到 30~100（旧范围是外壳温度口径，跟结温对不上，等于永远不触发）。

9. **清掉旧版残留**：换档后如果新档位不带 `uclamp_max/min`，`cpu_apply_profile` 会兜底把 `sched_util_clamp_max` 抬回 1024、`sched_util_clamp_min` 抬回 0。旧版省电档写下的 384 会一直留在 `/proc` 里，光删配置项救不回已经写进内核的值。

### 三、预期

- 抖音：不再全程满频，温度应从 95℃+ 回落到 80℃ 出头，硬件热降频消失，60fps 视频不再掉到 45。
- 王者：识别成功后进游戏模式（CPU 上限 100%、GPU 不降档、刷新到面板峰值），CPU 占用应从 92% 降下来、GPU 参与渲染，帧率稳定在面板上限附近；94℃ 以上按 75% 收，不再出现"96℃ 还在满血"。
- 省电档：去掉 37.5% 天花板后不再整机发卡，续航差异主要来自频率上限与常扫关闭。

### 四、验证

- 四份 `profiles/*.conf` 重新解析：键名、数值范围全部通过（92/72/35/55/640/1024）。
- `appwatch_norm_pkg` 与 `mResumedActivity` 解析用真实日志行验证：`com.tencent.tmgp.sgame:MSF` → `com.tencent.tmgp.sgame`，`com.ss.android.ugc.aweme` 正常。
- `sh -n` 覆盖 `appwatch.sh`、`gamefps.sh`、`functions.sh`、`thermalguard.sh`、`cpu.sh`。
- 伪造 cpufreq 树（policy0 2400MHz / policy1 3300MHz）跑四档：均衡 `2200/2900`、省电 `1600/2000`、性能 `2400/3300 + min 35%`、竞技 `min 55%`，与配置一致。
- 残留回归：手工把 `sched_util_clamp_max` 写成 384、`sched_util_clamp_min` 写成 512，再切均衡档，两个值分别回到 1024 与 0。

## 三十三、v1.26.1 充电速度专项（7W 慢充定位）

### 一、现象

真机充电统计：8550mAh 电池、34.91%、电池温度 41.1℃、充电功率 7.18W，2 分 56 秒只涨 1%（+0.2Wh），功率曲线在 2.5~10W 之间反复掉落。原装充电器 + 5G 亮屏下，这个数字明显低于该机应有的 30W 以上。

### 二、定位

充电功率不是模块直接写节点限的——全仓检查过，模块没有任何一处写 `constant_charge_current` / `input_current_limit`。真正的问题在两条旁路：

1. **`uperf/script/powercfg_once.sh` 末尾 `killall -9 mi_thermald`**。`mi_thermald` 在 HyperOS 上不只做 CPU 温控，**高压直充（67W/90W）的协商也由它参与**。每次 uperf 应用（开机、切档）都会把它 SIGKILL 一次，充电 IC 拿不到协商结果就退回 5V/2A 保守档，正好是 7~10W。
2. **`uperf/script/platform_special.sh` 写 `/proc/mtk_batoc_throttling/battery_oc_protect_stop`**。这个节点在充电链路里，写 `stop 1` 会让充电 IC 丢掉过流保护状态，部分 MTK 机型会顺势降档。

### 三、改动

- `powercfg_once.sh`：新增 `thermal_kill_allowed()`，只有 `NETOPT_KILL_THERMALD=1`（温控解锁强模式）时才允许杀 `mi_thermald`，默认一行不动；`disable_userspace_thermal` / `restart_userspace_thermal` / 脚本末尾三处统一走这个开关。
- `platform_special.sh`：删掉电池过流保护节点的写入。
- `service.sh`：启动时调用 `battery_ensure_thermal_running`，发现 `mi_thermald` 没在跑就请求拉起（`thermal_unlock=on` 是用户显式选择，保留不干预）。
- `common/battery.sh`：新增 `charge_diag` / `charge_repair` / `battery_ensure_thermal_running`。
- `optctl`：新增 `charge diag`、`charge repair`。
- 控制台：充电上限抽屉里加「诊断充电速度」按钮，诊断结果直接铺在页面上（`optctl` 不可用时给出终端命令）。

### 四、怎么用

```
optctl charge diag      # 看谁在限制：电池/充电器节点、实时功率、mi_thermald 状态、模块改过什么
optctl charge repair    # 一键修复：拉回 mi_thermald、还原充电节点、清停充状态
```

`repair` 之后要**重新插拔一次充电器**，快充协议需要重新握手。

### 五、边界

- 电池 41℃ 以上、亮屏 5G 场景，厂商本身会把功率压到 10~15W，这是温控行为不是故障，模块不去对抗它。
- 模块不会去"提高充电电流"。快充功率由充电器、线材、充电 IC 与电池温度共同决定，硬写电流节点在真机上是烧电池和充电 IC 的做法。

## 三十四、v1.26.2 充电提速与旧残留回滚

### 一、为什么删了代码还是慢

v1.26.1 把写充电节点的代码删了，但**代码删掉不等于内核里的值回来了**。旧版 uperf 往 `/proc/mtk_batoc_throttling/battery_oc_protect_stop` 写过 `stop`，这个值会一直留到重启；如果用户开过充电上限又关掉，`charge_control_limit` 也可能停在某个百分比。所以 `charge repair` 现在会主动把这些写回安全值，而不是只"以后不再写"。

### 二、真正能提速的那条路

厂商充电策略是按**电池温度**分档的：一般 38℃ 以下满速、38~42℃ 半速、42℃ 以上再降。电池温度 = 环境温度 + 充电发热 + 整机功耗发热。前两项模块碰不了，第三项可以。

`optctl charge boost on` 的做法：插电期间

1. 性能/竞技档临时降到均衡档（常态高频是纯发热）；
2. 温度墙阈值收紧到 75℃（CPU 一热就压频，少给电池添热）；
3. 如果游戏满血或视频高刷在跑，先退出来。

拔电自动恢复原档位与阈值。这不是"硬写大电流"，但它是模块唯一站得住的提速杠杆。

### 三、怎么验证

```
optctl charge watch 10     # 改前先采 10 次，记下平均功率
optctl charge boost on
optctl charge watch 10     # 过 5 分钟再采一次
```

电池温度掉到 38℃ 以下时，功率通常会明显上一个台阶；如果温度不动、功率也不动，说明限制不在温度这一侧（线材、充电器协议或充电口），那已经不是模块能解决的范围了。

## 三十五、v1.27.0 去重与旧残留清理

### 一、重复的配置键

`save_config` 里 `ota_spoof` 被写了两遍：一次在开头那批布尔项里，一次在末尾带注释的那批里。配置文件里出现两个同名键，读的时候后者覆盖前者，行为上是"碰巧一致"，但任何外部脚本按行解析都会踩坑。删掉前者。

顺带核对过 `joyose_sync` / `gameenhance_target` / `thermal_target` 这三个档位键——它们看着像残留，实际是 `service.sh`、`optctl` 里"档位覆盖全局开关"的联动入口（切到竞技档强制开温控解锁之类），保留。

### 二、被统一守护取代的旧循环

v1.9.0 把这些独立轮询并进了 `daemon.sh`，但函数体一直没删，六个函数全仓 0 处引用：

| 函数 | 状态 |
| --- | --- |
| `battery_guard_loop` | 完整实现还在，会和 daemon 抢着写充电节点的重复实现 |
| `appwatch_loop` | 空壳，只打一行日志 |
| `autoswitch_loop` | 空壳 |
| `av_loop` | 空壳 |
| `watchdog_loop` | 空壳 |
| `updatecheck_loop` | 真循环，但没人调用（daemon 里有每日检查并落盘） |

六个全部删除。`battery_guard_loop` 是重点：它和 daemon 里的 `battery_guard_tick` 是同一件事的两份实现，留着迟早有人改错一份。

### 三、用户机上真正需要清的是配置

代码里的死键删完，用户 `/data/adb/hyperos4_opt/config.conf` 里那些历史版本写下的键还在：`cc=`、`qdisc=`、`profile_wifi=`、`joyose_sync=` 之类（这些是 v1.8 之前 parser 读的，现在 schema 里没有）。它们读不进来，但会让人以为"这些还能配"。

新增 `config_schema_keys`（当前合法键的唯一真源）与 `config_prune`：

- 先扫描旧配置，统计不属于 schema 的键，打印删了哪些；
- 再用**内存里的当前值整份重写**配置（而不是逐行删），顺带把重复键、过期注释一起清掉；
- 开机时比对 `versionCode`，变了才跑一次，不会每次开机都写盘。

手动入口：`optctl config prune`、`optctl config keys`。

### 四、验证

拿一份故意做脏的配置（含 `joyose_sync`、`gameenhance_target`、`thermal_target`、`cc`、`qdisc`、`profile_wifi`、重复 `ota_spoof`）跑 `config_prune`：

```
removed=6 -> joyose_sync gameenhance_target thermal_target cc qdisc profile_wifi
```

`profile=powersave`、`charge_limit=80`、`ota_spoof`（取最后一次）全部保留，输出配置只剩当前 schema 的键，重复键消失。

> 注意：上面那三个 `*_sync` / `*_target` 键虽然在 `config.conf` 里已经不是合法键（档位文件里另有同名键，由 `apply_profile` 直接读取），清理时会把用户配置文件里的副本删掉，不影响档位联动。

## 三十六、v1.28.0 体检：WebUI 加载、充电链路、调度残留

这一版是按"把模块当产品审一遍"的方式做的，逐项说明改了什么、为什么改。

### 一、控制台里两套浅色皮肤

`index.html` 里 `html[data-theme="light"]` 出现了两次：49 行是早期米黄皮（10 个变量），565 行是现在的樱雾玻璃（11 个变量，多一个 `--blur`）。后者在层叠顺序上完全覆盖前者，也就是说前者的 10 个变量从来没被浏览器用过一次。`html[data-theme="light"] #app{...}` 同理，91 行那份整套背景与阴影被 578 行完整替换。

两处都删掉，并留一行注释说明为什么删，避免以后有人看着"变量好像少了"又加回去。删前用 Chromium 逐条比对过计算样式，浅色界面像素级一致。

### 二、306KB 的图标

顶栏 logo 与抽屉头像是 `<img src="icon.png">`，而 `icon.png` 是 1024×1024、305981 B。这两个位置实际显示尺寸是 34px 和 44px，等于每次打开控制台都要解一张 4 倍多余的大图。换成 `icon-96.png`（18719 B），并补上 `width` / `height` 与 `decoding="async"`：前者让浏览器在图片到达前就占好位，后者避免解码阻塞首帧。省下约 287KB 的解码与内存。

### 三、更新屏蔽漏了 IPv6

`update_netguard_apply` 只建 iptables 链 `H4OTA`，按 updater 的 UID 把 80/443 reject 掉。问题在于只拦 IPv4：现在运营商普遍双栈，系统更新下载优先走 IPv6，这时候链上一条规则都不命中，屏蔽形同虚设。

改法是把落规则抽成 `update_netguard_one`，对 iptables 与 ip6tables 各跑一遍（先探测 ip6tables 是否存在，老内核没有就静默跳过），`update_netguard_clear` 同样两族一起清，避免只删 v4 留下 v6 的孤儿链。

### 四、充电：一个动作跑两遍

`bu_apply_runtime` 里连着调 `bu_kill_hal` 和 `bu_stop_services`。这两个函数是同一份实现的两个名字（一个历史别名），所以每次应用都会把老化服务停两遍，日志重复、`stop` 次数翻倍。删掉一次调用。

### 五、充电：白名单把充电协商服务也停了

`bu_stop_services` 的白名单里有一条 `*baa*`，本意是放行 BAA（电池老化）相关服务，但通配太宽，`BAA-charger` 这类名字里带 BAA 的充电协商服务也被放过了。这类服务一停，充电 IC 谈不成高压直充，真机表现就是插原装充电器只有 7W —— 和 v1.26.1 里 `killall mi_thermald` 是同一类事故。

改成两级判断：名字里带 `charger` 的一律拒绝停止，除非它同时带 `aging`（`charger_aging`、`aging_charger`）；其余仍走原来的老化语义白名单。

### 六、临时 Root：bind 屏蔽 HAL 导致软重启

`bu_apply_early` 原本无条件 `bu_prepare_stubs` + 对充电 HAL 的配置目录做 bind 挂载（把真实 xml/json 盖成空桩），然后优雅停服务。这在 post-fs-data 阶段是安全的：HAL 还没起来，起来就读到空策略，等于"关掉老化功能"。

但临时 Root（late-load / DirtyFrag / TimerRoot 等）进来时 HAL 早就跑起来了。此时把它的配置文件换成空桩，下一次 init 重启该 HAL（崩溃重启、`ctl.restart`、厂商自愈都会触发）就会读到空策略，binder 对象失效，客户端反复重连 —— 表现就是"一开模块就重启"。

改法：`bu_apply_early` 里判断 `NETOPT_SESSION_TEMP`，临时会话跳过 `bu_prepare_stubs` 与全部 `bu_mask_file`，只做节点写入 + 优雅停老化服务。`late-load.sh` 在调用前置 1，`post-fs-data.sh` 开头显式置 0，避免环境变量从上一次会话串过来。

### 七、切档把显示设置擦掉

`optctl apply` 里"游戏增强随档位关闭"的分支会顺带跑 `dm_reset_all`：删 `peak_refresh_rate` / `min_refresh_rate`、`wm density reset`、动画缩放归 1、字体缩放归 1。而 `apply_profile` 在这之前刚刚按档位写好显示设置，于是切到省电档（`gameenhance_target=off`）就把用户的高刷、密度、动画一遍擦平。

显示归位本来就该只由「全部还原」和显示页自己负责，删掉这次调用，并把原来错位的 `rm thermalguard.state` 一并规整。

### 八、顺手修的一处文档不一致

v1.27.0 的 `module.prop` 说明里写着"删掉 `joyose_sync` / `gameenhance_target` / `thermal_target` 三个死键，四份档位各删 3 行"，但代码与档位文件里这三个键是活的（`apply_profile` 读它们做档位覆盖全局开关的联动）。README 第三十五章写的是对的，说明文字是错的，已改正，免得下次有人照着说明去删。

## 三十七、v1.28.1 插充电器导致临时 Root 重启

### 一、触发链还原

用户报告：临时 Root 会话下一插充电器，设备重启。

插充电器在 HyperOS 上不是一个孤立事件，它是一条协商链：插电 → 内核 uevent → init 重新确认充电 HAL → 充电 HAL 向 `mi_thermald` 查询当前热档位 → 按热档位决定充电电流与电压 → 高压直充握手。这条链上任何一个 binder 对端是"半死"的（进程被停、binder 对象失效但客户端还握着句柄），vendor HAL 就会崩溃循环，而 init 对连续崩溃的 critical 服务的最终处理就是重启整机。

模块此前在临时会话里做了两件危险的事：

1. `bu_stop_services` 停 `batteryantiaging` / `BAA-charger`（v1.28.0 只挡住了名字带 `charger` 的，`batteryantiaging` 这个名字不带，仍会被停；它注册了充电相关回调，插电时同样会被唤醒协商）；
2. `thermal_apply` 停 `mi_thermald`（v1.26.1 修的是"默认不杀"，但温控解锁 `thermal_unlock=on` 时仍然会停）。

两者在持久 Root 的开机早期（服务还没被客户端引用）是安全的；临时会话里系统已完整启动，所有客户端在线，停掉就是埋雷，插充电器是引信。

### 二、修复

1. **`common/functions.sh`** 新增 `session_temp_runtime`：`NETOPT_SESSION_TEMP=1`（late-load / service.sh 导出）或 `SESSION_MODE=temp`（session.sh 判定）任一命中即临时会话，全模块统一用这一个判断。
2. **`bu_stop_services`**：临时会话直接跳过所有 stop，只保留节点写入（节点写入是内核态，不涉及 binder）。
3. **`thermal_apply`**：临时会话跳过温控服务停止，只保留 props + 平台节点。
4. **`service.sh`**：`SESSION_MODE=temp` 时导出 `NETOPT_SESSION_TEMP=1`，守护子进程（daemon_main 是 service.sh 的子 shell）天然继承。
5. **双保险**：`battery.sh` 新增 `charge_thermal_rescue` —— 临时会话 + 插电窗口内发现 `mi_thermald` 没在跑（旧版本停的、或系统自行重启过的残留状态）立即 `ctl.start` 拉回；守护每 60 秒随电池轮询跑一次。也就是说即使有历史残留，插着电的状态下充电协商链路永远有人应答。

### 三、离线验证（`work/plugtest/`）

五个场景桩测全部符合预期：

| 场景 | 预期 | 结果 |
| --- | --- | --- |
| 临时会话 + 服务在跑 | 不出现任何 STOP | ✅ 只有跳过日志 |
| 持久会话 + 服务在跑 | `batteryantiaging` 停、`BAA-charger` 拒绝 | ✅ |
| 临时会话 + 插电 + mi_thermald 停着 | 立即拉回 | ✅ |
| 持久会话 + mi_thermald 停着 | 不动（由温控解锁语义决定） | ✅ |
| 临时会话 + 未插电 + mi_thermald 停着 | 不动 | ✅ |

### 四、副作用评估

- 电池解锁在临时会话里只剩节点写入（`bu_zero_aging` / `bu_restore_fcc` / `bu_restore_fv` / `bu_double85_off` 仍在 `bu_apply_runtime` 里跑），不再停服务。停服务带来的那部分"解锁"在临时会话里本来就不完整（没有 bind 屏蔽，服务重启就恢复），宁可少做不可做错。
- 温控解锁在临时会话里保留 props 与 `/sys/kernel/thermal/ttj` 等节点写入，效果与持久模式基本一致，只少了停服务那一下——而那一下正是重启来源。
- 持久 Root（正常开机）行为完全不变。

## 三十八、v1.28.2 息屏满速充电

### 一、先说清楚充电功率由谁决定

HyperOS 上的充电不是模块"写一个大电流"就能变快。实际链路是：充电器 → PD/PPS/小米私有协议握手 → 充电 IC → 电池。模块既不能改协议，也不能越过充电 IC 写电流（写了也是被拒绝或者更糟）。

模块真正能影响功率的只有三件事：

1. **协商链路是否活着** —— `mi_thermald` 在 HyperOS 上不只管温度，插电时它还要给充电 IC 一个"热档位"，充电 IC 按这个档位决定放多少电流。它停着，充电就退回 5V/2A。
2. **有没有留下限流节点** —— 模块自己没写过电流节点；历史版本写过的（`battery_oc_protect_stop`、`charge_control_limit`）由 `optctl charge repair` 回滚。
3. **热预算给谁** —— 充电 IC 会看电池温度分档（一般 <38℃ 满速、38~42℃ 半速、>42℃ 更低）。息屏时没人用机，把 SoC 压下来，主板和电池温度就低，充电 IC 自己会放行更高档。

第 3 条是"息屏"独有的红利：亮屏压档用户立刻感觉到卡，息屏完全无感。

### 二、先修掉一个一直在压制功率的老问题

`thermal_apply` 在温控解锁开启时会 `stop mi_thermald`。这个动作对"解除温控限制"的收益接近零——真正的温控阈值早就被同一函数里那批 `persist.sys.*` / `ro.vendor.*` props 关掉了——但代价极大：它同时是快充协商的一端。

于是出现过这种组合：用户开了温控解锁 → `mi_thermald` 停着 → 息屏插一晚上 → 只充进 20%~30%，第二天抱怨"模块让充电变慢"。

改法：

- `thermal_apply` 默认**保留** `mi_thermald`，只在显式配置 `kill_thermald=1` 时才停（并明确提示快充会失效）；
- `battery_ensure_thermal_running` 去掉"温控解锁就早退"的短路，任何配置下发现它没在跑都拉回；
- 临时 Root 会话本来就不停（v1.28.1 的会话判定）。

### 三、新增「息屏满速充电」

`charge_fullspeed=on|off`，默认 off，控制台充电抽屉里可切，命令行 `optctl charge fullspeed on`。

生效条件三者同时成立：**开关开 + 息屏 + 插电**。此时：

- 确认 `mi_thermald` 在跑（协商链路）；
- CPU 临时降到省电档（上限 72%），息屏无感；
- 温度墙收到 75℃；
- 退出游戏满血 / 视频高刷（这些会钉住频率下限与刷新率）。

亮屏、拔电、关闭开关，任一发生立即恢复原档位与温度墙。

**与「充电提速」的交接**：两个开关可能同时开。守护顺序是「提速 → 插电救援 → 满速」，满速进入时会在状态文件里记 `boost=1`，退出时交还给提速要求的均衡档而不是直接回原档；提速在满速生效期间也不再抢档位。实测写序列（性能档 + 两个开关全开）：

```
插电息屏：balanced（提速）→ powersave（满速）
亮屏    ：balanced（交还提速）
拔电    ：performance（提速释放，回原档）
```

不会出现"拔电后停在省电档"或"亮屏后停在均衡档、原档是竞技"这类残留。

### 四、诊断：直接回答"为什么没到最高功率"

`optctl charge diag` 新增「限流源判定」，逐条排：

| 检查项 | 命中时的结论 |
| --- | --- |
| 满速正在生效 | 主动降温换功率，属预期 |
| 充电旁路开启 | 电池不充放，功率只够整机运行 |
| 充电上限配置 | 到点停充，想充满执行 `optctl charge off` |
| `mi_thermald` 不在跑 | 协商失效，功率退回 5V/2A，执行 `optctl charge repair` |
| 电池 ≥41℃ | 厂商策略主动降到 10~15W，降温比任何参数都有效 |
| 系统智能充电/电池保护键 | 会主动降速或停在 80%，需在系统电池设置里关 |

最后一项只做**探测与提示**，不擅自修改系统设置——那是用户自己的电池策略，模块不应该替用户决定。

### 五、期望与边界

- 息屏满速能拿到的是"你这套充电器 + 充电 IC 在当前温度下允许的功率"，不是充电器的标称峰值。120W 头在电池 30% 以下、温度 35℃ 才可能跑到接近峰值。
- 电量高于 80% 后，任何手机都会自然降功率（恒压阶段），这不是模块能改的。
- 如果诊断里没有命中任何一条，但功率仍明显偏低：先换原装线（线材 e-marker 不达标是最常见的 7W 来源），再看充电器是否支持这台机器的私有协议。

## 三十九、v1.29.0 竞技模式全核满血

### 一、"拉满"到底该拉什么

竞技档此前是 `cpu_min_pct=55 / gpu_min_pct=45`：下限抬了一截，上限本来就是 100%，看起来很像"已经在跑最高频"。但它和"帧率稳定"是两件事：

- 下限 55% 只保证频率**不低于**这个点，负载一低调度器立刻往下收，帧时间就跟着起伏；
- 更关键的是：**`uperf` 在跑时整套静态频率写会被跳过**（`cpu_apply_profile` 里有一条 `uperf_running` 就让路）。默认配置 `uperf=on`，也就是说竞技档的频率设置从来没真正生效过——用户点的是"竞技"，实际跑的是 uperf 的 fast 档。

真正让帧时间平的做法是**锁频**：让每个 cpufreq 策略组的 `scaling_min_freq == scaling_max_freq == 硬件标称`。频率不动，帧时间分布自然就紧。代价明确：功耗和发热都按满频算。

### 二、竞技档现在做什么

`profiles/gaming.conf`：

```
sys.cpu_min_pct=100
sys.cpu_max_pct=100
sys.cpu_cores_all=1      # 新增：present 里的核心全部 online
sys.lock_freq=1          # 新增：锁频 + 独占调频
sys.gpu_max_pct=100
sys.gpu_min_pct=100      # GPU min=max=硬件标称
sys.uclamp_min=768
```

`cpu_apply_profile` 对应新增两个动作：

1. `cpu_all_cores_online`：按 `/sys/devices/system/cpu/present` 展开核心号，把 `online` 写回 1。核心数变化会让调度器的算力模型跟着变，这一点在团战切换场景下尤其明显。
2. `cpu_lock_max_freqs`：把每个策略组的 `scaling_min_freq` 拉到与当前 `scaling_max_freq` 相同（写不进去就跳过，不报错）。

### 三、和 uperf 的交接（这一版最容易出错的地方）

锁频和动态调度天生冲突：uperf 在负载低谷会把频率压回去，锁频立刻被抹掉；模块再写回来，两者来回拉锯，用户看到的是**比不锁频更抖**。所以竞技档下 uperf 必须让位：

- 进入竞技档：写标记 `$NETOPT_DATA/uperf.suspended`，`uperf_stop`；
- 在三个"会偷偷把 uperf 拉起来"的地方都加了守卫：`service.sh` 开机启动、`optctl uperf on`、`uperf_sync_profile`（它发现守护没跑会自己 start，这是旧行为）；
- 退出竞技档：**先**按新档位写好频率，**再**清标记并 `uperf_start`。顺序反了会出现"uperf 先跑起来 → 静态还原被跳过 → 竞技档满频留在机器上"。
- `optctl reset` 一并清标记，避免"还原了但动态调度没了"。

### 四、游戏温控：竞技档优先保 GPU

旧逻辑 80℃ 第一件事就是撤 GPU 下限。对帧率稳定性来说这是最不该动的一刀：GPU 频率上下跳，帧时间立刻抖。现在：

| 温度 | 其它档位 | 竞技档 |
| --- | --- | --- |
| 80℃ | 撤 GPU 下限 | 只记录，不动频率 |
| 85℃ | CPU 上限 90% | CPU 上限 90%（min 随之下移，仍是锁频形态） |
| 90℃ | CPU 上限 80% | CPU 上限 80% |
| 94℃ | CPU 上限 75% | CPU 上限 75% |

关键在于温控压上限时**同步压低 min**（`cpu_apply_max_pct` 新增的行为）：整体下移一级频率，仍然是"不平移、不抖动"，只是锁在更低的点。温度回落时 `cpu_lock_max_freqs` 把 min 拉回 max，不会出现"上限回去了、频率还被按着"。

另加一条：退出游戏后如果当前档位仍是竞技档，`gf_restore` 会把锁频补回来——否则"进游戏锁频、退游戏掉频"，再进游戏又要等一次调度。

### 五、离线验证

8 核桩（policy0 小核 1.8G、policy4 大核 3.2G，cpu4-7 初始 offline，uperf 在跑）：

| 步骤 | 期望 | 结果 |
| --- | --- | --- |
| 切竞技 | 8 组 min=max=标称、cpu4-7 online、uperf 停止、标记写入 | ✅ |
| 温控 90% | 大小核整体下移到 1.5G / 2.8G，min=max | ✅ |
| 切回均衡 | min 还原为 0.3G / 0.5G、标记清除、uperf 重新拉起 | ✅ |

### 六、使用提醒

竞技档是"用功耗换确定性"：满频 + 全核在线，发热和耗电都会明显上去。它适合插着电打一局，不适合日常挂着。日常想要"高但不烫"用性能档即可。如果真机仍然掉帧，先看诊断里的温度：94℃ 以上时任何厂商机器都会被硬件强制降频，这时候继续加频率没有意义，得先把温度压下来（散热背夹、别边充边玩、或者用「息屏满速」那种把热预算让出去的做法）。

## 四十、v1.30.0 控制台 · 漫画分镜皮肤

### 一、这版只动皮，不动骨

壁纸（`bg-wallpaper.jpg`）与图标（`icon-96.png`）一个字节都没改：壁纸仍垫在最底层，上面压一层白色纸面让它隐约透出；图标仍在原位置原尺寸。所有 DOM 结构、ID、JS 钩子、桥接逻辑、功能开关全部原样——`index.html` 里被替换的只有皮肤层（原「樱雾玻璃 / 夜樱墨玻璃」两个主题块），约 300 行换 300 行。

### 二、界面语言

| 元素 | 原玻璃皮 | 漫画皮 |
| --- | --- | --- |
| 卡片 | 半透明白 + 22px 圆角 + 柔和投影 | 纯白纸 + 4px 墨线 + 直角 + 4px 套印硬阴影 |
| 通知 | 半透明蓝底条 | 对话气泡：18px 圆角 + 双层伪元素画的中空尾巴 |
| 档位选中 | 半透明蓝底 | 漫画红实底白字 |
| 底栏选中 | 蓝字 + 浅蓝底 | 漫画黄块 + 墨线 |
| 开关 | 胶囊 + 圆滑块 | 方轨 + 方滑块，开=漫画黄 |
| 仪表环 | 细环 + 辉光 | 6px 墨线环 + 漫画红进度，无辉光 |
| 动效 | 220–420ms 弹性 | 按下即位移吃掉阴影，≤100ms 跳切 |
| 背景 | backdrop-filter 全屏采样 | 零模糊，仅一层静态渐变纸面 + 6px 网点（12% 不透明度） |

深浅色共用同一套纸面：浅色纯白，深色仅把纸面换灰白，墨线与色彩不变。`theme-color` 同步改为白/灰白。

### 三、性能账

漫画皮是这版附带的性能优化：全部 `backdrop-filter` 清零后，WebView 每帧不再对壁纸做高斯重采样——等于把「流畅模式」的效果变成默认，而且不用牺牲视觉层次（墨线与硬阴影是纯 border/box-shadow，合成成本远低于模糊）。浮动波纹动画全部关闭，`prefers-reduced-motion` 行为不变。

### 四、兜底与降级

- `lite.html`（极简诊断页）同步换成墨线卡片 + 硬阴影 + 漫画红按钮，仍是零依赖零模糊；
- `html.compat`（老 WebView）兜底底色从米黄改纯白；
- `noscript` / `bootFail` 看门狗页面底色同步改白、链接改漫画蓝；
- 流畅模式 `html.lite` 的顶栏/底栏 `!important` 底色统一为白纸。

### 五、验证

Chromium 390×844（2x）实测：首页/深色/调度页/充电抽屉/竞技选中态 5 张截图，像素采样确认卡片纯白 `rgb(255,255,255)`、卡片边缘 4px 墨线、底栏选中块漫画黄、深浅色同皮；无 JS 报错；结构未动（`.stage` fixed、sheet 定位正常，此前一次错误替换把基础布局误删导致 sheet 飞到页面 30000px 外，已从 v1.29.0 包恢复后重做并加锚点校验）。

### 六、已知取舍

- 网点纸面目前铺满全屏（12% 不透明度，静态一层，无逐帧成本）。若真机上觉得文字底噪明显，下一步可把网点限制在卡片外露的纸面区域。
- 漫画风与 HyperOS 官方语言差异极大，这是明确选择的断裂式改版；回退只需把皮肤块换回 v1.29.0 的两个主题块。

## 四十一、v1.30.1 社区入口

### 首页新增「社区 · 加入我们」分镜格

位置在作者卡正下方、页脚之上，首页一屏内可见。样式沿用漫画皮：漫画黄网点底（radial-gradient 网点，与纸面网点同规格但叠在色底上），卡片本体仍是 4px 墨线 + 套印硬阴影，在整页白纸面里是最显眼的一格。

两枚大按钮（各占半幅，窄屏 <360px 自动单列）：

| 按钮 | 动作 |
| --- | --- |
| 加入 QQ 群 | 复制群号 `1054931641` → toast 提示 → 350ms 后尝试 `mqqopensdkapi://card/show_pslcard` 直接拉起 QQ 群卡片（已装 QQ 且 scheme 可用时）；未唤起时按 toast 提示在 QQ 内搜索群号 |
| 作者 GitHub | 新开 `https://kzuau.github.io/` |

复制走两条路：优先 `navigator.clipboard`，异常时降级 `execCommand('copy')` 隐藏 textarea 方案（KernelSU WebView 对 clipboard API 的支持参差）。拉起 QQ 延迟 350ms 是为了让 toast 先露脸，避免页面刚弹提示就被 QQ 接管。

按钮细节：图标块 44px 墨线方框、群号与域名做成黑底黄字的「标签牌」（mono 字体），按下位移吃掉阴影，与全站交互一致。

### 兜底同步

`lite.html` 极简页新增「社区」小节，静态展示群号与 GitHub 链接——极简页不依赖 JS 也能看到入口。

### 验证

Chromium 390×844 实测：社区卡截图（按钮排版、群号标签、图标块正常）；模拟点击 QQ 按钮确认 toast 文案与复制路径无异常；无 JS 报错。

## 四十二、v1.31.0 作者标记与防二改

### 一、设计目标

模块被二改（塞广告、挖矿脚本、改署名重新分发）后，用户需要有能力一眼鉴别手里的包是不是作者原版。这套机制分三层：**分散水印**（鉴定来源）、**打包签名清单**（检测篡改）、**运行时校验**（开机自动 + 手动 + 界面展示）。

### 二、作者标记（指纹）

固定标记 `H4OPT-KZUAU-ORIGIN-MARK-7C2F9A` 冗余分布在：

| 位置 | 形态 |
| --- | --- |
| 33 个 shell 脚本（common/ 31 个 + 根目录全部） | shebang 后一行注释，含作者名、署名要求与主页 |
| `webroot/index.html` | head 注释、body 尾注释、CSS 块注释三处 |
| `webroot/lite.html` | head 注释 |
| `module.prop` | `originMark` / `authorSite` / `authorQQ` 三个键 |
| `common/authorsig.sh` | `AUTHOR_MARK` 常量（同时是函数库） |

删掉任何一处，其余位置仍可鉴定。标记在打包时进入 `sig.manifest` 的哈希覆盖范围——删标记本身就会触发校验告警。

### 三、sig.manifest 签名清单

作者打包时对模块内**全部 238 个文件**（排除 zip 与清单自身）计算 SHA-256，生成 `sig.manifest` 随包分发。清单不加密——目的是**检测篡改**而非保密：二改者可以重算清单，但那等于承认"我改过"，因为官方渠道的清单哈希与包哈希对不上（包 sha256 在 README 与发布页公示）。

### 四、运行时校验

- **开机自动**：`service.sh` 加载 `authorsig.sh`，静默比对清单，结果写 `$NETOPT_DATA/sig.state`，正常与异常都进运行日志；
- **手动**：`optctl verify` 全量复查，被改文件逐个列名，异常时打印原版获取渠道（GitHub 主页 + QQ 群）并以非零码退出；
- **控制台**：首页作者卡内新增「作者签名校验」状态行——通过（绿盾）/ 已改动（整行变漫画红，列出改动数与原版获取渠道）/ 无清单（提示完整重装），配「重新校验」按钮；
- **极简版**：`lite.html` 增加「作者签名」小节读取同一状态。

### 五、容错边界

| 场景 | 行为 |
| --- | --- |
| 老版本 v1.30.x 覆盖安装 | 无清单 → 显示「未安装清单」，提示完整重装，不误报 |
| 用户自己改脚本 | 正常显示改动数（本就告知用户本人改动可见） |
| 系统toybox 无 sha256sum | `no-sha256`，不阻塞开机 |
| 临时 Root 会话 | 不额外校验（service.sh 按会话模式跳过重活，校验只在正常开机跑） |

### 六、桩测记录（解压 v1.31.0 包到 /tmp/m3）

1. 原版 → `ok` / 状态词「通过」
2. 追加两行到 optctl 与 common/battery.sh → `changed:2`，`sig_changed_files` 精确列出两个文件
3. 删除 webroot/lite.html → `changed:3`（删除也计入）
4. 从包内恢复 → `ok`
5. 移走清单 → `no-manifest`（老版本路径不误报）

### 七、打包顺序约束（维护者必读）

`sig.manifest` 必须在**所有文件定稿之后**生成，任何后续改动（包括 README）都会使清单失效。正确顺序：改代码 → 写 README → 生成清单 → 打 zip。重打包脚本已内置此顺序。
