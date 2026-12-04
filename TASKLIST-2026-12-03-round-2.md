# Sunbit 第二轮开发任务清单

2026-12-04 更新 · 规划基线 `31aed199` · 已完成 14 项，待办 0 项

本轮建议先让用户从发行包取得已经写好的功能，再打通从空目录创建、测试和调试一个独立工程的流程。语言侧优先解决应用里已经出现的关闭错误、暂停表达式和帧存储问题。上一轮的工程清单、锁定、私有只读注册表、Writer 和协程文件复制已完成。[第一轮 21 项验收记录](TASKLIST-2026-12-03.md) · [基线 CI](https://github.com/gfushilu07-arch/sunbit/actions/runs/47112620132)

### 一、先交付可用的候选工具链

四平台候选 `snapshot-b1050d5` 已完成归档检查和仓库外新工程验收。第 3 项记录早期 Writer 和私有注册表基线，第 14 项记录本轮最终候选。[打包入口](scripts/package_release.py) · [本轮候选归档](https://github.com/gfushilu07-arch/sunbit/actions/runs/47327425917)

- [x] **1. 让 `filecopy` 报告目标关闭错误。** 读到 EOF 后先关闭目标，再决定退出状态。注入关闭失败后，空文件和多块文件均退出 1，并报告已确认字节数。短写 733 字节后写入和关闭同时失败时保留写入错误。已核对进度未知、取消、已有目标原字节以及每个已取得句柄的关闭次数。[实现与用法](examples/filecopy/README.md) · [设计依据](docs/design/sunbit-linear-resources-and-coroutines.md#filecopy-的目标关闭错误--2026-12-04) · [验收用例](test/filecopy_cli.py)
- [x] **2. 补齐候选包的示例与注册表工具。** 发行包携带 `filecopy`、`packstat`、`packwhere` 的源码、清单、锁、共享路径包，以及配套的工程生成器、索引检查器和工作流模板。本地解包后在隔离源码和网络的环境中离线构建三个应用。生成的两个独立工程均锁定 `packindex 1.0.0` 的同一源码与索引提交，移走本地索引和库仓库后仍各自重建成功。[包内操作说明](README.md#try-a-sunbit-candidate) · [暂存检查](test/release_retries.py) · [解包验收](test/pack_consumers.py)
- [x] **3. 做一次覆盖 Writer 和格式 2 的四平台候选验收。** Windows x64、Linux x64、macOS arm64、macOS x64 均通过同一提交的解包验收。已核对跨块复制、已有目标保护、Git 索引查询、版本撤回后新锁被拒和旧锁离线重建，并复算四份归档的 SHA-256。[候选运行](https://github.com/gfushilu07-arch/sunbit/actions/runs/47275957196) · [逐平台摘要与输出](docs/design/sunbit-project-packages.md#四平台候选验收--2026-12-04)

### 二、让新工程可以创建、测试和调试

当前源码提供 `bit init`、`bit test` 和 `bit deps`。VS Code 的检查、运行、构建和原生调试按工作区选择清单与锁。独立扩展和文件操作的可移植错误分类已随本轮候选交付。[CLI 入口](src/main.cpp) · [LSP 工程测试](test/project_lsp.py) · [扩展的实参选择](vscode/src/config.js)

- [x] **4. 实现 `bit init`。** 在空目录生成最小可执行工程、入口和可提交的锁，复用现有写锁路径。验收新工程可立即 `bit check --locked --offline`、运行及原生构建；再次初始化、有同名入口、含空格或中文的目录均有确定结果，用户原文件逐字节保留。[实现约定](docs/design/sunbit-project-packages.md#从空目录建立可执行工程) · [工程验收](test/project_cli.py)
- [x] **5. 实现面向应用作者的 `bit test`。** 发现清单旁的 `tests/*_test.goose`，逐个在独立进程运行并汇总。已从工程外用 JIT 和原生后端验证断言行号、编译错误、非零退出后继续运行、零测试及锁文件变更。测试依赖须在应用锁图内，格式 2 的旧锁在注册表撤回后仍可离线执行。[测试入口与锁约定](docs/design/sunbit-project-packages.md#应用作者的工程测试) · [双后端工程验收](test/project_test_cli.py)
- [x] **6. 实现只读的依赖查询。** `bit deps` 列出锁中的直接与传递依赖、来源、版本及提交，注册表节点标明索引地址和提交。`--why <包名>` 展示通向目标的所有相关边，保留不同的请求 ref。已用实际锁定的路径、Git、注册表混合工程核对菱形依赖的两支，并用随包格式 1 旧锁、无源码和无缓存环境验证只读查询。[查询约定](docs/design/sunbit-project-packages.md#查询锁定依赖及其来源) · [验收用例](test/project_deps_cli.py)
- [x] **7. 让编辑器任务与命令行选择同一工程。** 两个工作区打开同名的 `local/dep.goose`，JIT 和原生产物分别输出 41、42。真实 VS Code 和 LLDB 在各自源码的第 3 行停住；错误路径、行号和消息与 CLI 相同。显式文件使用单文件参数，受限模式阻止执行。[实现](vscode/src/config.js) · [双工作区验收](vscode/test/project-host.js) · [复现步骤](vscode/README.md#verification)
- [x] **8. 交付可独立识别的 Sunbit 编辑器扩展。** 在干净 VS Code 配置中安装 `sunbit.sunbit-language`，用旧 `.goose` 工程验证语义高亮、跳转、构建与原生断点。旧配置可逐键迁移至 `sunbit.*`。两个扩展都启用时由 Goose 提供后台服务，工作区禁用 Goose 后由 Sunbit 接管。[迁移和安装说明](vscode/README.md#migrate-from-the-goose-extension) · [本地扩展包](vscode/sunbit-language.vsix) · [验收入口](vscode/test/run_project_host.py)

### 三、推进语言、运行时和标准库

- [x] **9. 给文件操作增加可移植的错误分类。** 同步和异步接口均可区分路径缺失、目标已存在和权限不足，保留原始码及独立的写入进度。macOS arm64 和 Windows 11 x64 实机均在 JIT、原生 `-O0/-O2` 验证了 `filecopy` 的真实路径和权限错误。可控驱动以同一权限码分别返回已知零进度和未知进度。[平台实测值](docs/design/sunbit-linear-resources-and-coroutines.md#文件错误类别与写入进度--2026-12-04) · [验收用例](test/filecopy_cli.py)
- [x] **10. 支持复合表达式中的 `await`。** 异步函数按源顺序求值调用实参、运算和构造表达式，短路和条件只执行选中的路径。macOS arm64 已用 JIT 和原生 `-O0/-O2` 核对实参副作用、按值复制与视图、下标、复合赋值、嵌套和递归等待，以及取消时的清理顺序。[语义与边界](docs/design/sunbit-coroutines.md#表达式中的-await--2026-12-04) · [顺序与取消](test/codegen/async_expression_order.goose) · [位置与值](test/codegen/async_expression_locations.goose) · [控制流](test/codegen/async_expression_control.goose)
- [x] **11. 减少协程帧保存的短命数据。** 同步 `match` 分支中的纯值绑定直接在分支内使用。macOS arm64 同工具链实测，异步流消费者帧从 14,541 减至 9,733 字节，`filecopy` 从 24,831 减至 24,823 字节。已逐项记录暂停位置、恢复及清理所需的局部变量。[前后对照与复测命令](bench/coroutine_counter/frame-sizes.md) · [取消清理回归](test/codegen/async_match_payload_lifetime.goose)

### 四、用 Sunbit 自己校验发行归档

**`sumcheck`** 已随候选包交付源码、工程清单和锁文件。发行工作流生成的 `SHA256SUMS` 同时用于独立系统工具对照和四平台离线重建验收。[现行下载校验说明](README.md) · [校验清单的生产方](.github/workflows/release.yml)

- [x] **12. 增加流式 SHA-256 接口。** 标准库提供 `sha256::init/update/digest`，摘要为可重复读取的 32 字节快照。已用公开向量、填充边界、两种随机分块的大文件和超过 512 MiB 的输入对照独立实现。[接口](docs/stdlib.md#sha256) · [选型与体积实测](docs/design/sunbit-direction.md#发行归档的流式-sha-256--2026-12-04) · [文件验收](test/sha256_stream.py)
- [x] **13. 用 Sunbit 编写 `sumcheck` 工程。** 已用 `snapshot-ea3d704` 的原始清单校验四个工具链归档和四个独立程序，输出与系统 `shasum` 逐字节一致。文件相对清单定位，按 64 KiB 读取。验收覆盖空文件、含空格的名称、单字节篡改、目标缺失、坏清单、退出码和大文件峰值内存。[工程用法](examples/sumcheck/README.md) · [CLI 验收](test/sumcheck_cli.py) · [数据与复测](docs/design/sunbit-direction.md#发行清单校验工具-sumcheck--2026-12-04)
- [x] **14. 用干净环境完成一次新项目验收。** Windows x64、Linux x64 和两种 macOS 架构均从 `snapshot-b1050d5` 的下载归档建项，分别用 JIT 和原生运行包内文档的测试。四台主机都离线重建了 `sumcheck`，移走工具链后校验同批八个文件。仓库外另复测了旧 `logq` 与原锁的迁移。[候选运行](https://github.com/gfushilu07-arch/sunbit/actions/runs/47327425917) · [版本与升级](docs/sunbit-spec.md#新工程测试与发行摘要工具的最低已验收版本) · [归档摘要与复验命令](docs/design/sunbit-project-packages.md#新工程的解包验收--2026-12-04)

### 调研依据与取舍

| 对照资料 | 对本轮的影响 |
| --- | --- |
| [Gleam 1.19.2 的工程生成器](https://github.com/gleam-lang/gleam/blob/v1.19.2/compiler-cli/src/new.rs) 与 [Cargo 随 Rust 1.90 的初始化实现](https://github.com/rust-lang/cargo/blob/rust-1.90.0/src/cargo/ops/cargo_new.rs) | Gleam 把模板和测试依赖放在 CLI 层，Cargo 对已有目录单独处理。Sunbit 复用现有清单和锁实现，首个工程可以在空缓存中离线运行。 |
| [Go 1.25 的归档内容检查](https://github.com/golang/go/blob/go1.25.0/src/cmd/distpack/test.go) 与 [rustc 1.90 的协程变换](https://github.com/rust-lang/rust/blob/1.90.0/compiler/rustc_mir_transform/src/coroutine.rs) | 前者把源包和各平台二进制包分别检查，适合定位遗漏的示例。后者按暂停点分析活跃局部和槽位冲突，为 Sunbit 的帧测量与清理回归提供对照。 |
| [Gamage 等对七种包管理器锁文件的实证研究](https://arxiv.org/abs/2505.04834v3) 与 [Nesbitt 的锁格式设计记录](https://nesbitt.io/2026/01/17/lockfile-format-design-and-tradeoffs.html) | 锁的可读性、维护和合并是实际成本。依赖查询优先解释现有锁中的选择，沿用格式 1、2 和当前缓存。 |

**另行立项的条件。** 普通结构体持有 owner 已在上一轮评审，等出现需要把多个句柄整体移交的公开接口再重开。有跨组织发布需求时再评审公共注册表；有消费工程需要自动选择兼容更新时再评审版本范围。LLVM 后端、完整自举和 TinyCC 线程覆盖分别由实际目标平台、编译器维护成本和具体 JIT 负载驱动。[owner 评审](docs/design/sunbit-linear-resources-and-coroutines.md) · [产品范围](docs/design/sunbit-direction.md)

评审通过后按编号推进。每完成一项，先审计实现和对应验收结果，单独提交，再开始下一项。
