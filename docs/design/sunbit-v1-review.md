# Sunbit v1 稳定化评审

[Multica SUNB-12](https://multica.ai/sunbit/issues/01a25588-dccb-7991-906a-d3d2be2ec6c7) 于 2026-12-09 评审。建议先把 CLI、解析器和文件处理程序列为 v1 的目标场景。进入稳定化评审意味着维护者开始逐项选择需要长期维护的契约。发布 v1 和打标签另作决定。

| 范围 | 本轮可复验的行为 | 需要维护者界定的边界 |
| --- | --- | --- |
| 源码和标准库 | 旧版 `logq` 和 `packidx` 继续使用原源码。两个文件句柄可以组装、转交，在 `await` 前拆开并各自登记关闭。测试覆盖取得失败、提前返回、恢复与取消 | 列出首个稳定子集的类型、借用、`linear`、`take`、`defer` 和公开标准库接口。标出实验性 API、错误语义及 C 互操作的调用者义务 |
| 存储与并发 | 标准库区分宿主句柄、任务及队列。JIT 与原生对同一清理程序核对输出和退出码 | 分别说明编译器会拒绝什么、运行时检查什么，以及外部代码需要保证什么。内部帧布局、线程调度次序、资源占用和通用二进制 ABI 不在本次承诺内 |
| 工程和包 | 工程清单格式 1 与格式 3 有回归，旧应用的原锁离线可用。路径、Git 和注册表已有各自的规则 | 分别定义旧清单的读取范围、锁格式如何升级、依赖更新与撤回如何通知、能否回退。注册表服务的运营保障另行界定 |
| CLI 和 LSP | `bit` 是产品命令。独立进程同时检查 CLI JSON 和 LSP 在 UTF-8、UTF-16 下对清单、旧锁、资源移动的诊断位置。并行 `sumcheck` 保留清单顺序和退出码 | 区分命令、退出码、结构化字段和可能改善的诊断文案。机器接口的兼容策略应独立于编辑器插件 |
| 平台和交付 | 候选面向 Windows x64、Linux x64、macOS arm64/x64，各自从下载件用原生工具链离线重建 | 公布支持的 OS 和 C 工具链下限、测试频率、支持期及修复流程。跨架构编译、裸机、嵌入式、移动端和更低 OS 版本不从四个下载件推断 |

## 从上一个候选升级和回退

将 `snapshot-9e1eecd` 和本轮归档解压到不同目录，各自保留随附的 `stdlib`、TinyCC 运行时和包。先用各自的 SHA256SUMS 检查下载件。取消自定义 `GOOSE_STDLIB`、`GOOSE_TCCLIB` 和 `GOOSE_RUNTIME` 覆盖。复制旧归档中的 `examples/logq` 到独立目录，保留原 `bit.project` 和 `bit.lock`。以下是 POSIX shell 的可复制示例；Windows 使用相应目录中的 `bit.exe` 和输出文件 `.exe`。

```sh
# OLD 和 NEW 分别指向同架构的两份已解包工具链，当前目录是旧版 logq 工程副本
printf '%s\n' '{"level":"error"}' '{"level":"info"}' > records.jsonl
"$OLD/bit" build --locked --offline -O2 -o logq-old
"$NEW/bit" build --locked --offline -O2 -o logq-new
"$OLD/bit" build --locked --offline -O2 -o logq-back
./logq-old --level error --count records.jsonl
./logq-new --level error --count records.jsonl
./logq-back --level error --count records.jsonl
```

三次均应输出 `1`，改查 `debug` 均应输出 `0`。原锁的 SHA-256 为 `5f1ab633055d2d6f990d4fbc4ef95cec1e3d4a2aecbc962341c7c22d617a4340`。自动验收还对旧 `packidx` 使用两个不同对象偏移，检查每阶段的源码、清单和锁字节。依赖新编译器特性的工程回退时，应同时恢复可在旧版构建的源码和原锁。[解包验收程序](../../test/release_project.py) · [上一候选下载](https://github.com/gfushilu07-arch/sunbit/actions/runs/48226504386)

## 与 Rust 对照，优先补什么

1. **写清安全边界，并验证跨边界的例子。** 现有程序能验证一些具体的借用、移动、取消和清理路径。要让团队放心选用，应说明引用失效、跨线程传值、C 回调与指针、外部资源释放分别由谁负责，并用正反例覆盖组合情况。Rust 的参考手册也单独列出未定义行为和数据竞争；这可用于检查文档是否漏项。[Rust 行为边界](https://doc.rust-lang.org/reference/behavior-considered-undefined.html)
2. **把兼容性变成可执行的承诺。** 由维护者选定稳定 API 和平台矩阵，保留真实下游工程，用候选持续重建，给破坏性修改写出迁移、弃用和回退办法。Cargo 分开讨论可能破坏下游的 API 变化，Go 1 的说明则界定源码保证和例外。Sunbit 可以采用自己的范围。[Cargo 兼容指南](https://doc.rust-lang.org/cargo/reference/semver.html) · [Go 1 兼容范围](https://go.dev/doc/go1compat) · [Rust 平台支持分级](https://doc.rust-lang.org/rustc/platform-support.html)
3. **按目标场景验证生态。** 请独立项目实际完成依赖选择、集成原生库、离线构建、调试、升级和故障恢复，记录首个卡点。当前 [bytecount](../trials/bytecount/README.md) 是自动试用，不能当作第三方采用证明。[sumcheck 双机结果](../../bench/sumcheck/README.md)支持用户显式选并行，不能推广到所有系统负载。更广的异步库、交叉目标和第三方包可按真实需求排序。

一个范围明确的 v1 可以先支持上述应用。Rust 源码、crate 的直接兼容，重写 LLVM 后端、全平台覆盖或达到 crates.io 的规模均无需作为这个版本的前置条件。
