# Sunbit 0.1 能用于哪些工程

[Multica SUNB-21](https://multica.ai/sunbit/issues/01a25a5b-7a62-7061-957a-339982f03333) 用独立客户端与原锁工程检验 0.1 的开发范围。以下记录区分源码回归、下载工具链实测和仍需验证的生产需求。2026-12-09 维护者决定继续 0.1，暂不进入 v1 稳定化。

| 场景 | 现有证据、运行环境 | 已验证的结果和仍需验证的部分 |
| --- | --- | --- |
| CLI、解析和文件处理 | [四平台候选与回退](sunbit-v1-review.md#snapshot-97d00b2-四平台验收)，[filecopy 回归](../../test/filecopy_cli.py) | 原锁的 logq 和 packidx 升级、回退结果一致。文件独占创建、提前返回和关闭失败有专门回归。不能从这些路径推断所有第三方格式及设备均已覆盖。 |
| 常驻 TCP 服务 | [countd](../../examples/countd/README.md)，[独立客户端](../../test/countd_service.py)，目标与结果见下节 | 可以反复接受连接、限制单次请求时长、拒绝超限输入并继续服务。按请求数正常退出已验证。[四平台候选](sunbit-v1-review.md#snapshot-cad2e06-四平台验收)已验证运维信号触发的有序退出。[三种系统的连续连接测量](../../bench/countd/README.md)未见句柄随批次累积。[并发回归](countd-bounded-concurrency.md)已覆盖四个在途连接、补位和满载停机。[四客户端实测](../../bench/countd/README.md#多客户端吞吐与延迟)给出了纯快速与混合负载的吞吐和快速请求 P95。TLS 及数天运行仍待验。 |
| C 库互操作 | [动态库调用回归](../../test/extern_dylib.py)，[宿主 TCP 驱动测试](../../test/tcp_cli.py) | [Windows、Linux 和 macOS 的源码 CI](https://github.com/gfushilu07-arch/sunbit/actions/runs/48282303705) 包含动态库加载、缺失符号和显式释放测试。countd 通过标准库间接使用 libuv。[dbtables 的 SQLite 实测](../../examples/dbtables/README.md)覆盖四种目标的只读查询，以及 macOS arm64 的动态库升级与回退。跨线程回调和进程内卸载顺序仍待下游工程验证。 |
| 工程测试与自动化 | [工程测试命令](../packages.md) · [JSON 报告回归](../../test/project_test_json.py) | 源码工具链可按文件选择测试、指定优化和调试模式，并输出格式版本 1 的 JSON。若测试子进程退出时清单或锁与初始快照不同，驱动终止并提示重跑。已有报告可供 CI 和 AI 工具读取。 |
| 依赖交付 | [包作用域验收](../../test/release_package_scopes.py)，[原锁应用重建](../../test/release_project.py) | 四平台候选覆盖应用与测试依赖、签名索引和离线重建。跨组织运行注册表、密钥轮换与恢复仍由 [SUNB-14](https://multica.ai/sunbit/issues/01a25588-e910-7871-ab01-940c11909ecf) 跟踪，多约束选版由 [SUNB-15](https://multica.ai/sunbit/issues/01a25588-ee18-770e-b631-f468aee58d6b) 跟踪。 |

## countd 的设计取舍

[libuv v1.53.0 TCP 示例](https://github.com/libuv/libuv/blob/v1.53.0/docs/code/tcp-echo-server/main.c) 展示按连接处理 EOF、写入完成和关闭回调。Sunbit 已封装同版本的 libuv，本例只使用公开的 `net` 和 `task` 接口，以 `defer` 登记资源清理。[Tokio mini-redis 的 server.rs](https://github.com/tokio-rs/mini-redis/blob/3d93b42bc363220f85af4fc9e1bebd35b588a4a3/src/server.rs) 独立管理监听、每个连接及关闭通知。[Tokio 的停机说明](https://tokio.rs/tokio/topics/shutdown) 把接收停止条件、通知任务、等待任务结束分开。这次在独立客户端测试中分别观察请求清理和进程退出，无需为工程增加第三方依赖。

每个已接受的 socket 明确移交给一个子任务。父任务同时等待子任务和三秒定时器，超时便取消子任务，等待作用域清理后再接受新连接。大小限制只控制计数，内存不随请求总长增长。超限时继续读取到 EOF，使正常半关闭的客户端仍能收到完整错误回复。监听句柄在服务退出时释放，主程序在执行器返回后才打印正常停机结果。

## 如何复验以及第一个运维缺口

先用[示例说明](../../examples/countd/README.md)启动本机回环服务。自动用例用同一个进程处理七个独立连接，检查每次四字节回复和 EOF、超时关闭、最后的成功请求以及退出码。它还校验原锁未改变。原生程序在清空工具路径的环境中运行。可用 `--target` 验证产物架构。

同一份工程另配已验收的 `snapshot-97d00b2`，用 macOS arm64、macOS x64（Rosetta）、Windows x64（RTX 3060 实机，MSVC 19.44）和 Linux x64（Ubuntu 22.04，WSL2，GCC 11.4）四份工具链验证。每个目标的 JIT 与原生均通过 `-O0`、`-O2`，本机源码构建也通过。独立客户端均收到预期回复和关闭，服务正常打印 `STOP 7 3`，退出 0，编译产物架构与锁文件均已核对。这是旧候选运行新项目的结果，本次没有生成新候选。

旧版服务在 macOS 和 Linux 接收 SIGTERM 后退出 -15，未打印正常路径上的 `STOP`。这个实测缺口由 [SUNB-22](https://multica.ai/sunbit/issues/01a25a77-d45c-73b1-882b-804acb2d8e47) 开发。新源码的空闲和在途停机分别要求 `STOP 0 0` 和 `STOP 2 1`，已接受请求的资源清理后才退出。[新接口、覆盖平台及复验方法](sunbit-stop-notifications.md)。

串行服务还有一个可复验的延迟问题。在 macOS arm64 原生服务上，先让一个已接受的连接不发送 EOF，再让第二个连接发送 4 字节并半关闭。第二个客户端等了 3.003 秒才收到计数，服务最终正常输出 `STOP 2 1`。[SUNB-24](https://multica.ai/sunbit/issues/01a25a9f-a400-7264-8fe4-0078062c23d8) 已实现四个连接的并发上限，慢请求未结束时其他客户端可以完成。[选择依据与实测](countd-bounded-concurrency.md)。

## Sunbit 客户端与服务端的互操作

[SUNB-26](https://multica.ai/sunbit/issues/01a25aea-b8d1-77c1-9396-f52e1b53b5d5) 增加了 [countctl](../../examples/countctl/README.md)。以下数据对应提交 `9ce3c45d` 的回环版客户端，使用 `snapshot-cad2e06` 随附的编译器和标准库离线重建客户端和服务端。Windows x64 实机、Ubuntu 22.04 / WSL2、macOS arm64 及 Rosetta 上的 macOS x64 均通过了 JIT 与原生的 `-O0`、`-O2`。每组都向同一服务进程提交空文件、5 字节二进制文件和 65,536 字节的满长文件，客户端分别打印 `0`、`5`、`65536`，服务端输出 `STOP 3 0`。独立对端还逐字节核对了请求内容，并验证客户端拒绝截断、额外数据、错误计数和缺少 EOF 的回复。原锁保持不变。`snapshot-cad2e06` 归档未随附这个客户端。

2026-12-10，源码提交 `4f5479ec` 增加了 `countctl --address IP PORT FILE`。这个版本需要带 `net::parse_ip` 的编译器和标准库。macOS arm64、macOS x64（Rosetta）及 Linux x64（WSL2）已实测 IPv4 和 IPv6 双向收发。Windows x64 实机已验证地址解析、IPv4 收发和 IPv6 连接错误。该机上的 Python 对照程序连接 `::1` 同样返回 `WinError 10013`，随后托管 Windows x64 在新候选中完成了 IPv6 成功收发，四个平台均通过包内回归。[Windows 验收记录](https://multica.ai/sunbit/issues/01a25efd-6f0c-73ec-ad15-ada295b640c4) · [归档摘要与升级回退](sunbit-v1-review.md#snapshot-10d9ee0-四平台验收)
