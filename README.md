# 澎湃OS 4 全能优化 · HyperOS4-AllinOne

[![Version](https://img.shields.io/badge/version-v1.31.0-2f6fed)](https://github.com/Kzuau/HyperOS4-AllinOne)
[![License](https://img.shields.io/badge/license-MIT-green)](#license)
[![Root](https://img.shields.io/badge/Root-KernelSU%20%7C%20APatch%20%7C%20Magisk-orange)]()
[![Platform](https://img.shields.io/badge/Android-arm64-teal)]()

作者：**KzuAU（鱿鱼炖墨汁）**　酷安：<https://www.coolapk.com/u/45405128>

把「网络协议栈调优」「Joyose 云控定制」「系统更新屏蔽」「Uperf 动态调度」「游戏增强」「温控 / 显示 / 电池养护」合并成一份可直接刷入的 Root 模块，并配一套可视化控制台。所有改动都是内核运行时参数与系统设置项，**不修改系统分区、不改基带固件、不劫持流量，重启即回到系统默认**。

- 模块主页：<https://kzuau.github.io/HyperOS4-AllinOne/>
- 源码仓库：<https://github.com/Kzuau/HyperOS4-AllinOne>
- 更新记录：见 [CHANGELOG.md](CHANGELOG.md)

---

## 一、功能概览

| 板块 | 做什么 | 解决什么 |
| --- | --- | --- |
| 网络协议栈 | BBR 拥塞控制 + fq 队列、收发缓冲、TFO、端口回收、私有 DoT DNS、WiFi 省电、流量节省 | 弱网与丢包下的吞吐、握手与排队延迟、DNS 劫持与解析慢、后台流量偷跑 |
| Joyose 云控 | 按机型写入本地云控策略并冻结云端下发 | 系统云控把性能与温控策略改回默认，调优不持久 |
| 更新屏蔽 | 运行时改写版本增量号 + 出网拦截，让 OTA 判定无更新包 | 系统更新覆盖模块与调优结果 |
| 安全查杀 | 开机 + 定时扫描异常进程、临时目录载荷、高危权限组合；命中直接强停并通知 | 被植入的挖矿 / 远控载荷后台常驻、偷跑流量 |
| 电池养护 | 读取真实设计 / 满充容量与健康度，可设充电上限到点停充 | 长期满电高压导致电池老化；电量计虚标无从判断 |
| Uperf 动态调度 | 按前台应用实时调度 CPU/GPU，切档时同步切换 uperf 模式并回读校验 | 静态锁频一刀切：游戏吃不满、日常空耗电 |
| 游戏增强 | 视频 FRC/VPP/SR、滚动优化、ULL 音频、触感与预取属性增强 | 画质插帧、音频延迟、滚动跟手性默认未放开 |
| 温控解锁 | 温控 props + 节点 / 服务级温控放开（默认关闭） | 高负载降频、亮度压暗来自温控策略 |
| 显示与刷新率 | 刷新率上下限、动态刷新、视频高刷适配、动画 / 密度 / 字体管理 | 面板被系统策略压住高刷 |
| 内存与存储 | swappiness、页缓存回收、内存压缩、IO 预读与统计 | 后台驻留紧张、存储 IO 偏慢 |

在此之上叠加系统层调优：IO 预读与统计、预编译与预加载、触感功耗、温控松紧、待机限制，全部跟随档位切换。

## 二、四个档位

| 档位 | 默认 | 系统侧要点 | 适用场景 |
| --- | --- | --- | --- |
| `balanced` 均衡 | ✅ | CPU 上限 92%、uclamp 封顶 768、刷新按机型自适应、开启待机分级、IO 预读 256KB | 日常长期使用，比官方更省 |
| `powersave` 省电 | | CPU 上限 72%、uclamp 384、GPU 上限 60%、IO 预读 96KB、刷新收到 60Hz、触感低功耗 | 出差、待机、长续航 |
| `performance` 性能 | | CPU 下限 35%、uclamp 512~1024、sched_boost 开、GPU 锁最快档、IO 调度器 none、刷新锁本机最高 | 下载、直播、热点、大游戏 |
| `gaming` 竞技 | | CPU 下限 55%、uclamp 封底 768、GPU 不降档、IO 调度器 none、全核在线、锁频到标称 | 手游、串流、实时语音 |

> 频率改动全部记录在 `backup/` 目录，切档或点「全部还原」按原值写回，节点不存在就跳过。

## 三、快速开始

1. 在 KernelSU / KernelSU-Next / APatch / Magisk 模块页选择「从本地安装」，刷入发布包。
2. 安装脚本只做环境自检与目录权限准备，不改任何系统参数；安装完成后重启手机，优化在开机阶段生效。
3. 默认档位为均衡，默认开启更新屏蔽与云控自动匹配。
4. 在模块列表点击本模块进入可视化控制台，可切换档位、查看运行日志与状态。

## 四、兼容性

- **澎湃OS 4 全机型**：脚本按 `getprop` 实际探测系统版本、内核能力与硬件平台，不锁机型、不锁版本号。
- **骁龙 / 天玑双平台**：自动识别 SoC，CPU 频率按 `scaling_available_frequencies` 取档写入，GPU 依次适配新内核 devfreq、旧 kgsl、Mali 专用节点。
- **缺什么就跳过什么**：内核没有 BBR 自动回退 cubic；没有 fq 调度器就保持系统队列；缺少 `settings` / `cmd` / `iw` / `sqlite3` 时对应功能跳过，不影响其余优化。
- **Root 环境**：Magisk 26+ / KernelSU / KernelSU-Next / APatch。Magisk 无内嵌界面，可用命令行或模块「操作」按钮查看状态。
- **架构**：arm64 为最佳适配，其它架构可安装但部分参数自动跳过。

## 五、命令行

```sh
# 状态与档位
su -c 'sh /data/adb/modules/hyperos4_opt/optctl status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply balanced'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply powersave'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply performance'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl apply gaming'

# 分项状态
su -c 'sh /data/adb/modules/hyperos4_opt/optctl av status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl video status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl battery'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl uperf status'
su -c 'sh /data/adb/modules/hyperos4_opt/optctl update-block off'

# 全部还原
su -c 'sh /data/adb/modules/hyperos4_opt/optctl reset'
```

`apply` 后可加 `--boot`，只写入开机配置、不立即生效。

## 六、回滚

- 界面点「全部还原」：撤销网络参数、系统属性、刷新率、更新屏蔽与云控策略，同时停止 Uperf 守护并清除自动切档 / 自更新检查状态文件。
- 模块页卸载本模块：卸载脚本执行同样的还原流程并清理运行目录。
- 无论哪种方式，重启一次即可完全回到系统默认状态。

## 七、注意

- 屏蔽更新是改写运行时版本号，会让 OTA 认为没有新版本；需要正常升级时，先在界面关掉这一项，再检查更新。
- 云控定制会冻结 Joyose 云端下发；想恢复官方策略，关掉「云控定制」开关即可。
- 性能与竞技档会放开温控并抬高 CPU/GPU 下限，长时间高负载时机身温度与耗电都会明显上升，属于预期行为。
- 首次刷入建议先用均衡档观察一到两天，再按需要切换。

## 八、目录结构

```
HyperOS4-AllinOne/
├── META-INF/com/google/android/   安装入口
├── module.prop                    模块信息
├── customize.sh                   安装自检
├── post-fs-data.sh               开机早期应用内核参数
├── service.sh                     开机晚期应用系统与网络设置
├── action.sh                      模块操作按钮
├── uninstall.sh                    卸载还原
├── optctl                         命令行控制台
├── profiles/                      四个档位配置
├── common/                        公共函数、统一守护、系统调优、云控、更新屏蔽、安全查杀、视频适配、电池养护、Uperf 封装
├── joyose/                        已知机型 + 通用策略库与 sqlite3
├── uperf/                         Uperf 引擎运行时（bin 守护、SoC 配置、初始化脚本、状态标记）
└── webroot/                       可视化控制台页面与图标资源
```

## 九、链接

- 模块主页：<https://kzuau.github.io/HyperOS4-AllinOne/>
- 源码仓库：<https://github.com/Kzuau/HyperOS4-AllinOne>
- QQ 群：`1054931641`
- 作者 QQ：`1218865314`
- 酷安主页：<https://www.coolapk.com/u/45405128>
- 作者主页：<https://kzuau.github.io/>

## 免责声明

本模块仅在运行期调整内核参数与系统设置项，不修改系统分区、不触碰基带固件。刷入与使用带来的一切后果由使用者自行承担；操作前请了解各档位对功耗、发热与续航的影响。
