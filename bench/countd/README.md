# countd 连续处理请求时的资源用量

[Multica SUNB-23](https://multica.ai/sunbit/issues/01a25a92-1213-74fa-be6d-8505301b1876) · 2026-12-09 · Sunbit 0.1 源码提交 `68e239b6`，Goose 基线 `052dc6ff`。

**结论**　在三种系统上，对同一服务进程重复发起正常、超限及超时连接，各批结束后的文件描述符或句柄数均保持不变。Windows 加长到 8,772 个连接后，工作集曾上升也曾下降，最后三个批次持平。这些结果支持现有串行回环服务的资源回收行为。它们没有覆盖并发请求、数天运行或其他应用。

## 从源码复验

要复现表中串行服务的数据，请使用提交 `68e239b6` 的 countd 工程及匹配工具链，用本目录的脚本传入 `--project /path/to/old-checkout/examples/countd`。省略该选项会读取当前检出的 `examples/countd`。较新的 countd 使用有界并发，结果应单独记录。先按仓库说明构建含 TinyCC 的 `bit`。从仓库根目录执行以下命令，Windows 将编译器路径换成实际的 `bit.exe`。脚本本身只用 Python 标准库及随系统提供的工具。

```sh
python3 bench/countd/check_sampler.py
python3 bench/countd/steady.py --exe build/bit --output countd.json
python3 bench/countd/steady.py --exe build/bit --output extended.json --backend native --batches 16 --normal 512
```

每个后端在隔离目录使用原锁和独立缓存，按 `--locked --offline -O2` 运行。原生程序在移除工具链路径及库覆盖的环境中启动。每次测量只启动一个无请求数上限的服务，先等到其报告就绪，再预热一整批。原生随后运行 8 个测量批次，JIT 运行 3 个。每批依次发送普通请求（原生 256 个，JIT 32 个）、分别长 65,537 和 131,072 字节的两个超限请求，再留下一个未半关闭的请求等待三秒截止时间。最后发一个 13 字节请求确认超时后仍可服务。客户端逐条检查回复和 EOF。

每批完成后空闲 100 毫秒再采样。最后向仍在监听的同一进程发送 SIGTERM 或 Windows 隔离控制台中的 Ctrl+Break，核对服务报告的接受数、失败数、空 stderr、退出码 0，以及原锁字节。报告中的普通批次应得到 `STOP 2340 27`（原生）或 `STOP 144 12`（JIT）。失败数是预期被拒的超限请求与超时请求之和。

## 实测结果

内存为当前常驻集，单位 KiB。中间列给出预热后到最后一批的范围，最后一列单列终点。每行的描述符或句柄数从就绪到停机前均未改变。各平台原始 JSON 包含进程 PID、耗时、逐批读数、工程文件摘要和实际编译器版本。

| 系统与后端 | 连接总数 | FD / 句柄 | 就绪 → 预热后 | 预热后范围 | 末批 |
| --- | ---: | ---: | ---: | ---: | ---: |
| [macOS arm64](results/macos-arm64.json) 原生 | 2,340 | 11 | 1,920 → 1,504 | 1,440–1,504 | 1,456 |
| macOS arm64 JIT | 144 | 11 | 23,328 → 12,528 | 5,824–12,528 | 5,840 |
| [Linux x64 / WSL2](results/linux-x64.json) 原生 | 2,340 | 12 | 2,228 → 2,296 | 2,296 | 2,296 |
| Linux x64 / WSL2 JIT | 144 | 12 | 24,940 → 25,012 | 25,012 | 25,012 |
| [Windows x64](results/windows-x64.json) 原生 | 2,340 | 175 | 9,380 → 9,472 | 9,472–9,544 | 9,544 |
| Windows x64 JIT | 144 | 169 | 30,276 → 30,368 | 30,368 | 30,368 |
| [Windows x64 原生加长复验](results/windows-extended.json) | 8,772 | 175 | 9,368 → 9,520 | 9,520–9,584 | 9,536 |

首轮 Windows 原生工作集在预热后增加 72 KiB。另起同版本进程，将每批普通请求和批次数都翻倍，工作集一度从 9,584 KiB 回落到 9,528 KiB，最终比预热高 16 KiB，得到 `STOP 8772 51`。没有复现随批次持续增长，因此本轮未调整内存分配策略。macOS 为 Apple Silicon 原生；Linux 是 Windows 实机上的 Ubuntu 22.04 / WSL2。macOS 编译器构建标记中的 `dirty` 包括既有文档改动。各平台使用同一份服务源码与工程锁。

## 指标能说明什么

- macOS 用 `lsof -nP -a -p PID -Ff` 仅计数字编号的描述符，排除工作目录和映射文件条目，`ps -o rss=` 读取当前 RSS。Linux 用 [procfs](https://github.com/prometheus/procfs/blob/v0.16.1/proc.go) 中的 `/proc/PID/fd`，以及 [进程状态](https://man7.org/linux/man-pages/man5/proc_pid_status.5.html) 的 `VmRSS` 近似值。
- Windows 使用 [GetProcessHandleCount](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-getprocesshandlecount) 与 [GetProcessMemoryInfo](https://learn.microsoft.com/en-us/windows/win32/api/psapi/nf-psapi-getprocessmemoryinfo) 的 `WorkingSetSize`。与 [psutil 7.0.0 的 Windows 实现](https://github.com/giampaolo/psutil/blob/release-7.0.0/psutil/_pswindows.py) 对照后复用了仓库的 Windows 计数器结构，避免引入外部 Python 包。`check_sampler.py` 在三种系统均观测到子进程明确打开后又关闭的 32 个资源，以及触及页后的常驻集变化。审计后，校准用例会触及 32 MiB 的匿名映射，再解除映射，分别要求观察到至少 8 MiB 的上升和下降，以捕捉误用峰值的实现。
- 执行器[复用任务槽并释放连接、等待项和任务结果](../../src/runtime/runtime_tasks.h)，暂存的槽表容量可保留至执行器退出。系统工作集还包括分配器保留页、代码以及 JIT 所在编译器的页面。进程采样无法把每一页准确归因，也看不到采样间的瞬时峰值。当前结果没有显示逐批的资源累积，更小的泄漏仍可能低于测量分辨率。多客户端延迟和吞吐需要独立验证。
