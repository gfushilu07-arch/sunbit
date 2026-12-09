# Sunbit 0.1 能用于哪些工程

[Multica SUNB-21](https://multica.ai/sunbit/issues/01a25a5b-7a62-7061-957a-339982f03333) 用独立客户端与原锁工程检验 0.1 的开发范围。以下记录区分源码回归、下载工具链实测和仍需验证的生产需求。2026-12-09 维护者决定继续 0.1，暂不进入 v1 稳定化。

| 场景 | 现有证据、运行环境 | 已验证的结果和仍需验证的部分 |
| --- | --- | --- |
| CLI、解析和文件处理 | [四平台候选与回退](sunbit-v1-review.md#snapshot-97d00b2-四平台验收)，[filecopy 回归](../../test/filecopy_cli.py) | 原锁的 logq 和 packidx 升级、回退结果一致。文件独占创建、提前返回和关闭失败有专门回归。不能从这些路径推断所有第三方格式及设备均已覆盖。 |
| 常驻 TCP 服务 | [countd](../../examples/countd/README.md)，[独立客户端](../../test/countd_service.py)，目标与结果见下节 | 可以反复接受连接、限制单次请求时长、拒绝超限输入并继续服务。按请求数正常退出已验证。运维信号触发的有序退出仍待开发，多客户端并发吞吐、TLS 与长时间运行待验。 |
| C 库互操作 | [动态库调用回归](../../test/extern_dylib.py)，[宿主 TCP 驱动测试](../../test/tcp_cli.py) | [Windows、Linux 和 macOS 的源码 CI](https://github.com/gfushilu07-arch/sunbit/actions/runs/48282303705) 包含动态库加载、缺失符号和显式释放测试。countd 通过标准库间接使用 libuv。独立第三方库升级、回调跨线程与卸载顺序，仍需在实际下游工程逐平台验收。 |
| 依赖交付 | [包作用域验收](../../test/release_package_scopes.py)，[原锁应用重建](../../test/release_project.py) | 四平台候选覆盖应用与测试依赖、签名索引和离线重建。跨组织运行注册表、密钥轮换与恢复仍由 [SUNB-14](https://multica.ai/sunbit/issues/01a25588-e910-7871-ab01-940c11909ecf) 跟踪，多约束选版由 [SUNB-15](https://multica.ai/sunbit/issues/01a25588-ee18-770e-b631-f468aee58d6b) 跟踪。 |

## countd 的设计取舍

[libuv v1.53.0 TCP 示例](https://github.com/libuv/libuv/blob/v1.53.0/docs/code/tcp-echo-server/main.c) 展示按连接处理 EOF、写入完成和关闭回调。Sunbit 已封装同版本的 libuv，本例只使用公开的 `net` 和 `task` 接口，以 `defer` 登记资源清理。[Tokio mini-redis 的 server.rs](https://github.com/tokio-rs/mini-redis/blob/3d93b42bc363220f85af4fc9e1bebd35b588a4a3/src/server.rs) 独立管理监听、每个连接及关闭通知。[Tokio 的停机说明](https://tokio.rs/tokio/topics/shutdown) 把接收停止条件、通知任务、等待任务结束分开。这次在独立客户端测试中分别观察请求清理和进程退出，无需为工程增加第三方依赖。

每个已接受的 socket 明确移交给一个子任务。父任务同时等待子任务和三秒定时器，超时便取消子任务，等待作用域清理后再接受新连接。大小限制只控制计数，内存不随请求总长增长。超限时继续读取到 EOF，使正常半关闭的客户端仍能收到完整错误回复。监听句柄在服务退出时释放，主程序在执行器返回后才打印正常停机结果。

## 如何复验以及第一个运维缺口

先用[示例说明](../../examples/countd/README.md)启动本机回环服务。自动用例用同一个进程处理七个独立连接，检查每次四字节回复和 EOF、超时关闭、最后的成功请求以及退出码。它还校验原锁未改变。原生程序在清空工具路径的环境中运行。可用 `--target` 验证产物架构。

同一份工程另配已验收的 `snapshot-97d00b2`，用 macOS arm64、macOS x64（Rosetta）、Windows x64（RTX 3060 实机，MSVC 19.44）和 Linux x64（Ubuntu 22.04，WSL2，GCC 11.4）四份工具链验证。每个目标的 JIT 与原生均通过 `-O0`、`-O2`，本机源码构建也通过。独立客户端均收到预期回复和关闭，服务正常打印 `STOP 7 3`，退出 0，编译产物架构与锁文件均已核对。这是旧候选运行新项目的结果，本次没有生成新候选。

在 macOS 和 Linux 上，另一项实测启动不设请求数上限的原生进程，等待 `READY` 后向它发 SIGTERM。操作系统终止进程，Python 观察到退出码 `-15`，进程没有打印正常路径上的 `STOP`。现有任务取消可以关闭单个请求，公开标准库尚未提供可与网络等待一起使用的运维停止通知。该结果未验证 Windows 控制台事件的语义。后续 [SUNB-22](https://multica.ai/sunbit/issues/01a25a77-d45c-73b1-882b-804acb2d8e47) 将分别验收空闲与有在途请求时的停机、资源清理及退出状态。
