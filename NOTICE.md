# 第三方组件声明

本模块在作者自有代码之外，打包了以下第三方组件。它们保留各自原始许可证，
下列信息用于合规归属，不改变其原始授权条款。

| 组件 | 仓库内位置 | 许可证 / 来源 | 说明 |
| --- | --- | --- | --- |
| Uperf 引擎脚本 | `uperf/script/`、`uperf/config/` | Apache License 2.0（文件头部标注） | 按前台应用动态调度 CPU/GPU 的运行时脚本与 SoC 配置 |
| BusyBox | `uperf/bin/busybox/busybox` | GNU General Public License v2.0 | 精简 POSIX 工具集，供模块脚本在受限环境下调用 |
| SQLite3 | `joyose/bin/sqlite3` | 公有领域（Public Domain） | 本地云控策略数据库读取工具 |
| A-SOUL 线程优化二进制 | `uperf/modules/asoul_affinity_opt/AsoulOpt` | 保留原作者全部权利 | 线程亲和性优化的原生可执行文件 |

## 许可证要点

- **Apache License 2.0**：允许商业使用、修改与再分发，须保留版权声明与许可证文本。
- **GPL-2.0**：BusyBox 的衍生再分发须同样以 GPL 条款开放对应源码。
- **公有领域**：SQLite3 代码无版权限制，可自由使用与修改。

如发现归属标注与原始许可证不一致，以组件源码头部与其官方仓库声明为准。
