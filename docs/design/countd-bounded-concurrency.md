# countd 如何限制在途连接

[SUNB-24](https://multica.ai/sunbit/issues/01a25a9f-a400-7264-8fe4-0078062c23d8)，2026-12-09。源码 `f21a4b7d` 中，一个已接受但未发送 EOF 的连接，让第二个仅发送四字节的客户端等了 3.001 秒才收到回复。

[Tokio mini-redis](https://github.com/tokio-rs/mini-redis/blob/3d93b42bc363220f85af4fc9e1bebd35b588a4a3/src/server.rs) 在接受连接前等待信号量，一个客户端由一个任务负责。[Go errgroup v0.17.0](https://github.com/golang/sync/blob/v0.17.0/errgroup/errgroup.go) 在达到组的上限后阻塞提交者。[Trio 0.30.0 的 Nursery](https://github.com/python-trio/trio/blob/v0.30.0/src/trio/_core/_run.py) 允许父作用域启动无需单独领取结果的任务，作用域仍负责取消和等待。Sunbit 沿用现有执行器及 libuv，无新增依赖。

服务设四个在途名额，由唯一的接收任务控制。满员时等待任一已接受请求完成，再发起下一次 accept。额外的连接可以留在操作系统的监听队列里，排队时间不计入已接受请求的三秒期限。工作任务独占 socket，从被接受时的单调时刻计算截止时间。成功写回和关闭的任务更新计数，执行器随后唤醒正在等待空位的父任务。达到有限请求数时排空仍在处理的任务，收到运维停止通知时取消整个服务子树。

已有 `g.spawn` 返回可领取一次的句柄，未领取的结果由组出口回收。对持续接受请求的作用域，按连接忽略句柄会留下与请求数相同的任务槽。新增 `g.launch(op)` 只接受无返回值的冷异步操作，子任务结束后立即归还槽。它仍属于原组，失败向父任务传播，提前退出要清理后代。需要结果或要单独取消时继续用 `g.spawn`。

接收任务用 `await task::select(clients.below(4))` 等待组内未结束的直接子任务少于四个。使用执行器已有的组计数和完成通知，无需轮询，也无需让每个连接另外持有一个通道端点。已结束但尚未 join 的任务不计入这个计数。只有组的拥有者可以等待该票据，非正上限、失效的组及其他执行器的票据按已有无效票据规则返回 `task::CLOSED`。

## 如何复验

从仓库根目录运行以下命令。Windows 将可执行文件路径替换为实际的 `bit.exe`。源码 CI 与新候选的解包验收都运行并发用例。

```sh
python3 bench/countd/check_sampler.py
python3 test/countd_service.py --exe build/bit --check-stop --check-concurrency
```

[并发客户端](../../test/countd_concurrency.py)先占满四个名额，再建立第五个连接。它释放最后接受的连接，等待第五个请求回复，然后才让最早的三个客户端发送 EOF 并核对各自的回复。此顺序同时验证补位与请求隔离，旧串行服务无法通过。有限模式接受五个请求后会排空并输出 `STOP 5 0`。

持续模式重复八批，每批检查空闲时的句柄数，最后再次填满并发送系统停机事件。服务只应计入四个已经接受的未完成连接，关闭在途和排队的连接，输出 `STOP 44 4` 并退出 0。macOS arm64、Linux x64（Ubuntu / WSL2）和 Windows x64（MSVC 实机）均覆盖原生、JIT 的 `-O0/-O2`。三台环境在这一组八个采样点分别保持 11 个 FD、12 个 FD 和 169 个句柄。绝对值受运行环境影响。

[任务槽复用、组退出和错误报告](../../test/codegen/async_launch.goose)及[活动数票据、无效票据](../../test/codegen/async_group_below.goose)有独立语言用例。吞吐、连接之间的调度延迟上界以及公网服务行为未在本轮测量。[SUNB-25](https://multica.ai/sunbit/issues/01a25ab0-7487-7d77-bdcb-ef351669f369)已从四个平台下载的候选分别完成复验。[归档摘要、停机结果与回退](sunbit-v1-review.md#snapshot-cad2e06-四平台验收)。
