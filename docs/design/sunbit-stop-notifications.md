# 服务怎样等待操作系统的停止通知

[SUNB-22](https://multica.ai/sunbit/issues/01a25a77-d45c-73b1-882b-804acb2d8e47) · 2026-12-09 · Sunbit 0.1 源码工具链。该接口随后随 [`snapshot-cad2e06`](sunbit-v1-review.md#snapshot-cad2e06-四平台验收) 在四个平台通过解包验收。

## 应用契约

在真实时钟的 `task::run` 内调用 `io::enable_stop()`。成功时返回正整数，置位的 `io::STOP_INTERRUPT` 和 `io::STOP_TERMINATE` 表示已订阅的来源。失败返回负数，具体数值随平台变化。在同一执行器重复启用得到同一个掩码。一个 Sunbit 后端实例同时只允许一个执行器持有进程的停止订阅。

| 环境 | 可订阅的来源 | 限制 |
| --- | --- | --- |
| POSIX | SIGINT 和 SIGTERM | 启用时逐个检查。已有自定义处理器、继承为忽略或在调用线程上被屏蔽的信号原样保留。两者都不可用则失败。订阅期间不要从其他库重新配置同一信号。 |
| Windows 控制台 | Ctrl+C 和 Ctrl+Break | 需要连接到控制台。继承的 Ctrl+C 忽略属性、控制台原始模式等仍可阻止 Ctrl+C 实际交付。无控制台的 detached 进程启用失败。Windows 服务控制管理器、关闭控制台窗口、TerminateProcess 不在此接口内。 |
| 虚拟时钟或执行器外 | 无 | 启用失败，不安装处理器。 |

`await io::wait_stop()` 在收到通知后返回 0。通知保留到本次执行器退出，提前到达和重复到达都有效，不计次数。启用前等待、已有其他任务正在等待，都返回负数。撤销等待的任务不会解除整个执行器的订阅，后续任务可以继续等待。提交等待也受执行器原有的 I/O 容量限制。执行器退出时由宿主撤销订阅并回收底层句柄。

应用自行决定收到通知后是否取消或排空工作。[`countd`](../../examples/countd/main.goose) 在发布就绪端口前完成订阅，让服务任务和停止任务竞争。停止先到便取消服务，等待子作用域和 `defer` 清理完成，再输出实际的已接受数和未成功数。已经接受但尚未回复的连接会关闭，客户端可能看到 EOF 或连接重置。正常运维停机退出 0。带正整数参数的有限请求模式不接管进程信号。

## 后端与宿主

沿用项目固定的 libuv 1.53.0 及已有的 I/O 等待、取消和完成回调。操作系统处理器不调用 Sunbit 代码。libuv 在事件循环上报告信号时设置已通知状态，执行器使用已有的请求编号唤醒等待者，取消时也会完成一次。外加的停止通知接口与原文件、TCP 驱动表分开，普通 I/O 不需要启用它。使用新增接口的源码需搭配同一版的编译器、标准库和静态后端。

[libuv 的 Unix 实现](https://github.com/libuv/libuv/blob/v1.53.0/src/unix/signal.c) 在最后一个观察者移除时恢复默认处理方式。因此启用前检查宿主现有处理器，并保存成功订阅的每个信号的完整 [POSIX sigaction](https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html)。解除后恢复原有标志和处理期间的屏蔽集合，即使原处理器是默认动作也一样。[Tokio 1.48 的 Unix 实现](https://github.com/tokio-rs/tokio/blob/tokio-1.48.0/tokio/src/signal/unix.rs) 说明首次注册对进程的持续影响，[Go 1.25 的 signal 包](https://github.com/golang/go/blob/go1.25.0/src/os/signal/doc.go) 将注册和停止通知区分开。Sunbit 的注册寿命随根执行器结束，适用于进程内的 `bit run`。JIT 沿用原有退出清理逻辑。应用强行终止进程不能获得有序退出保证。

Windows 的 [libuv 信号支持](https://docs.libuv.org/en/v1.x/signal.html) 和 [GenerateConsoleCtrlEvent 文档](https://learn.microsoft.com/en-us/windows/console/generateconsolectrlevent) 明确区分 Ctrl+C 与可按进程组投递的 Ctrl+Break。验收在一次性控制台中发送 Ctrl+C，不会向开发者当前终端广播。

## 验收

从仓库根目录执行 `python3 test/countd_service.py --exe build/bit --check-stop`。测试进程独立于服务。空闲服务收到事件后应打印 `STOP 0 0`，先完成一条请求再停在第二条请求时应打印 `STOP 2 1`。后一个用例等到服务报告 `ACCEPT 2` 才发事件。两者均要求连接清理及退出 0，覆盖 JIT 和原生的 `-O0`、`-O2`。

[生命周期用例](../../test/runtime/fixtures/stop_lifecycle.goose) 还检查重复启用、竞争等待、取消后复用、重复通知、解除订阅和恢复进程默认行为。POSIX 额外保留宿主继承的 SIGINT 忽略。Windows 另起 detached 进程验证没有控制台时的启动错误。历史快照的有限请求用例仍可使用同版本示例，不传 `--check-stop`。

本轮在 macOS arm64、macOS x64（Rosetta）、Linux x64（Ubuntu 22.04 / WSL2）和 Windows x64（实机 MSVC）使用同一批新源码构建工具链。四个平台均通过空闲和在途停机、重复通知与解除订阅用例。没有把这次源码验证记作新发行包。
