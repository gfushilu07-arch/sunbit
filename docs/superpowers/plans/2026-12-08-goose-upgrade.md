# Sunbit 同步 Goose 052dc6ff 的实施方案

2026-12-08，六项实施与验收均已完成。已确定的产品决策是 **v1 前直接用 `linear` 取代 `own`**。升级后的工具链拒绝旧的类型限定写法，仓库内的标准库、样例和测试在同一候选版本完成迁移。下文记录了消费、借用和协程的集成决策。现行编译器的行为仍以 [Sunbit 规范](../../sunbit-spec.md) 为准。

## 固定版本与更新范围

| 角色 | 提交 | 用途 |
| --- | --- | --- |
| 共同祖先 | `f31704ffd3770f1d68c7359ff1f3b7c52c88f32b` | 区分继承实现和两边各自的改动 |
| Sunbit 起点 | `ffd5a36e79c8f833ac347a86462c061f0c51e9aa` | 包含已审计的协程帧复用和格式化顺序修复 |
| Goose 目标 | `052dc6ff8d749decc0346ee1bb73dc2772385115` | 12 月 8 日核对的 `aardappel/goose:master`，本次整仓合并固定使用该 SHA |

两边从共同祖先分别新增 123、122 个提交。上游改动 544 个文件。以这两个端点运行 `git merge-tree --write-tree --name-only --no-messages ffd5a36e 052dc6ff`，得到 35 个冲突路径。它们包括编译器核心、构建、5 个既有测试和 Tree-sitter。自动合入的文件也须审查，尤其是上游新加的线性检查器和协程后端，以及 Sunbit 单独维护的工程锁和宿主 I/O。最终集成提交必须能通过 `git merge-base --is-ancestor 052dc6ff HEAD` 和 `git merge-base --is-ancestor ffd5a36e HEAD`。[上游提交](https://github.com/aardappel/goose/commit/052dc6ff8d749decc0346ee1bb73dc2772385115) · [完整上游差异](https://github.com/aardappel/goose/compare/f31704ffd3770f1d68c7359ff1f3b7c52c88f32b...052dc6ff8d749decc0346ee1bb73dc2772385115)

## 已采用的语言行为

| 场景 | Sunbit 写法与行为 | 验收边界 |
| --- | --- | --- |
| 声明消费形参 | `fn close(reader: linear Reader) -> i64`。标准库管理的文件、套接字等资源继续显式移交具名值，如 `file::close(take r)`。 | 旧声明 `reader: own Reader` 报错。新声明通过；重复消费和移交后使用均报错。迁移提示只针对旧限定符位置，普通标识符按上下文解析。 |
| 声明短借用 | 将 `reader: const own Reader&` 迁为 `reader: const Reader&`，在标准库认可的资源类型上检查借用来源和逃逸。调用方仍写 `file::read_into(r, …)`。 | 同一句柄连续读取后可关闭。借用不能存入可逃逸字段、返回给调用者或交给消费形参；`linear const T&` 在 Goose 表示线性引用，不能用作旧短借用签名的机械替换。 |
| 池与结构体字段 | 对 Goose 的池句柄按上游规则以形参类型决定消费；可置空字段用 `take(s.conn)` 取出、`replace(s.conn, v)` 换入新值。Sunbit 的前缀 `take r` 表示移交具名资源。 | 上游连接表示例原样运行，空字段可重新填入，覆盖仍持有值的字段报错。文件和网络的原生令牌继续由标准库创建；普通结构体组合这类句柄另见[已有立项条件](../../../TASKLIST-2026-12-08.md)。 |
| 返回资源或错误 | 保留标准库 `Opened reader`、`Created writer` 及 `match take result`。Sunbit 对指定结果类型扩展上游线性规则。 | 成功分支取得一次所有权，失败分支只取得错误。覆盖网络泛型打开结果和通道传递 Reader；用户不能通过仿造类型或 `trusted fn` 获得宿主句柄。 |
| 手动和异步协程 | Sunbit 对外沿用 `yields`、`receives`、`coro::resume` 和 `async/await`。保留登记清理后携带句柄跨暂停的规则。上游 `yield/resume` 声明、帧字面量和可复制帧作为对照，逐例记录对应或差异。 | 冷帧丢弃、暂停后取消和正常结束都按有效登记逆序清理；同一资源只关闭一次。文件已提交写入的进度仍在取消前交付。 |

Goose §5.5 将消费义务记在类型和控制流上，字段可置空；§7.16 限制挂起时仍持有的线性局部值和待执行的 `defer`。其池实现说明了哪些代码适合直接复用。Swift 5.9 的 SE-0377 同样区分读取句柄与消费句柄，可用来检查短借用迁移是否改变了 API 的意图。上述方案给普通池值采用 Goose 规则，给 Sunbit 的宿主资源保留显式转移和取消契约；跨二者的泛型调用必须按实参类型检查，不能绕过消费义务。[Goose 规范](https://github.com/aardappel/goose/blob/052dc6ff8d749decc0346ee1bb73dc2772385115/docs/goose_spec.md) · [池和连接表样例](https://github.com/aardappel/goose/blob/052dc6ff8d749decc0346ee1bb73dc2772385115/samples/33_linear_handles.goose) · [Swift SE-0377](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0377-parameter-ownership-modifiers.md)

## 开发顺序与验收

- [x] **1．建立两份可重跑的基线。** 从包含上述 Sunbit 起点的提交建立 `codex/goose-052dc6ff` 集成分支。在分开的构建目录构建原 Sunbit 和固定版 Goose。分别记录 Sunbit 的文件复制、TCP、帧大小、旧锁工程结果，以及 Goose 连接表和手动协程样例的输出与退出码。对 5 个冲突测试逐个记录两边断言和已修复的缺陷，尤其是 `fixed_assignment_defer` 的旧值可见性。在开始合并前就能用各自的编译器重现这些结果。
- [x] **2．合并完整上游并恢复工具链构建。** 在集成分支合并目标 SHA，保留双亲历史。先协调 `CMakeLists.txt`、`src/ast.h`、`src/clone.h`、解析、类型检查、C 生成和驱动之间的接口，审计上游自动纳入的源码。验证 `bit version`、最小程序的 `bit check/run/build` 和兼容驱动 `goose`。核对 `src/blessed.txt` 中 gfx/audio/ui 从 v2 到 v5 的联动、CI 的内建库配置、JIT 调试栈与 macOS 共享库安装名。运行时改动用本次构建重新生成 `src/runtime_inline.h`。本阶段构建成功即可进入语义集成。
- [x] **3．统一线性检查并迁移源码。** 以 Goose 的 `src/typecheck_linear.h` 跟踪普通线性值，整合 Sunbit `src/ownership.h` 的名义身份、显式转移和延迟清理。明确每条消费由哪个阶段记账。同步迁移 `stdlib/file.goose`、`io.goose`、`net.goose`、`channel.goose`、泛型实参、示例、夹具和 Python 中内嵌的源码。核对 formatter、dump/round-trip、LSP 签名及诊断；用 `python tree-sitter/build.py --check` 从语法源重建并验证解析器。给旧限定写法留一个应拒绝的用例，历史版本说明可继续引用旧拼写。以上表五类操作的正反例复核，特别检查普通整数、引用或自定义类型伪造宿主资源的路径。
- [x] **4．整合协程并复审编译器回归。** 对照上游 `src/typecheck_coro.h`、`src/codegen_coro.h` 与 Sunbit `src/coroutine.h`，让每个函数只进入一种帧生成流程。对上游 `test/coroutines/` 的用例逐项记录原样通过、等价改写通过，或因哪条 Sunbit 规范应当拒绝。重跑 Sunbit 带 Reader 的帧、递归等待、格式化顺序、`defer`、TCP 和文件取消用例，比较 JIT 和原生的 `-O0/-O2`。在同一 ABI 下重测帧字节数。复核两边重叠的类型、生命周期及优化修复，在原断言通过后移除相应的已知失败标记。[Sunbit 帧测量](../../../bench/coroutine_counter/frame-sizes.md) · [原生 I/O 验收](../../../test/filecopy_cli.py)
- [x] **5．验收工程模式和四平台候选。** 用新 `bit` 运行源码基线、独立 LSP、按文件测试，以及工程锁和注册表回归。对不含旧限定写法的工程（如 `logq`、`packidx`）保留原锁离线重建，核对锁字节和程序输出。另选一个声明旧类型的依赖，验证旧源码报错、迁移源码后通过；若依赖固定在 Git 修订，显式更新到迁移后的修订。用同一集成 SHA 的 CI 和候选工作流验收 Windows x64、Linux x64、macOS arm64/x64；逐包核对架构、摘要、解包后的离线重建和工具输出。[工程回归](../../../test/project_test_cli.py) · [解包验收](../../../test/release_project.py)
- [x] **6．更新规范和上游基线。** 全部验收通过后，记录集成 SHA、Goose SHA、候选链接、Sunbit 差异及前述迁移示例，更新 `docs/sunbit-spec.md` 和当前任务清单。保留现有候选及其原配标准库供回退。若集成失败，继续使用原 Sunbit 分支和候选；失败用例及冲突处理留在集成分支，待复验后再合入。

本地检查可从以下命令开始。在集成检出根目录执行，`build-upgrade` 为该检出自己的单配置构建目录。

```sh
cmake -S . -B build-upgrade -DCMAKE_BUILD_TYPE=Debug -DGOOSE_BUILTIN_LIBS=all
cmake --build build-upgrade
python3 test/run_tests.py --exe build-upgrade/goose --profile baseline --cc native --require-clang
python3 test/filecopy_cli.py --exe build-upgrade/bit
python3 test/tcp_cli.py --exe build-upgrade/bit --driver
python3 test/project_lsp.py --exe build-upgrade/bit
python3 test/project_test_cli.py --exe build-upgrade/bit
```

源码基线应无新增意外失败，资源反例须在预期位置拒绝。应用验收按原有断言核对输出和关闭次数。四平台使用工作流配置的编译器、后端和产物路径，结果随候选记录。[测试指南](../../testing.md) · [CI](../../../.github/workflows/ci.yml) · [候选工作流](../../../.github/workflows/release.yml)

## 集成基线实测 · macOS arm64

使用两份固定提交的源码分别构建 Debug 编译器，并为每个编译器指定同一修订的标准库。Goose 的 `samples/33_linear_handles.goose`、`34_coro_patrol.goose` 和 `35_coro_server.goose` 均退出 0，输出分别为 8、22、19 行，与上游 expected 文件逐字节比较。连接表最终有 0 个活连接。Sunbit 的 filecopy 和 TCP 驱动验收通过，21 个帧布局中 copy 为 24,823 B、reuse 为 4,907 B。logq 和 packidx 均从原锁离线重建，前者计数 1，后者返回与 Git 相同的偏移，锁字节一致。

| 冲突夹具 | Sunbit 起点 | 固定版 Goose |
| --- | --- | --- |
| fixed_assignment_defer | -O2 输出 7，最终断言 42 | 同一结果 |
| cycle_temporary_literal_argument | 拒绝变量大小元素的临时数组转切片 | 对 Sunbit 保留的夹具给出相同拒绝 |
| nonreturning_call_destination | 拒绝 Pair 赋给 i64 | 对 Sunbit 夹具检查成功，须保留 Sunbit 检查 |
| named_result_field_link_conversion | 断言自引用及空可选根，通过 | 上游版验证元素间链接和命名返回，输出 3 2 2 2，保留两种覆盖 |
| relative_shadowed_function_view | 同名内层值不延长外层引用，通过 | 对 Sunbit 夹具报告外层 saved 仍被使用，须保留精确绑定 |

### 协程用例与上游差异

集成编译器逐一对固定版 Goose 的 14 个 `test/coroutines/*.goose` 执行了 `bit check`。这些文件均使用 Goose 的声明或帧协议，原样检查均退出 1。下表列明差异及 Sunbit 回归入口。Sunbit 的手动帧是冷构造、具名驱动的帧；无须为上游帧布局引入第二套运行时。重跑原件时从目标 SHA 取源并使用相同修订的 Goose 和标准库。上游的迭代器、声明错误、样例和格式化预期可由该提交完整恢复。[原始用例目录](https://github.com/aardappel/goose/tree/052dc6ff8d749decc0346ee1bb73dc2772385115/test/coroutines)

| 上游文件（省略 coro_ 和 .goose） | 在 Sunbit 的验证方式 |
| --- | --- |
| generator、control、locals | Sunbit 声明使用 `yields`；显式恢复和局部状态由 `test/codegen/coroutine_resume.goose`、`coroutine_control.goose` 验证。 |
| calls | 手动子帧由调用者显式驱动。异步子任务用 `await`，递归等待由 `test/codegen/async_recursive_await.goose` 验证。 |
| frames、frame_borrows、pools、task_table | Sunbit 的帧使用编译器生成的私有类型。普通源码不能按字段构造、复制持有资源的帧或持有调用者的临时借用。用 `coroutine_owned_reader.goose`、`coroutine_suspended_cleanup.goose` 和 `test/errors_tc/coroutine_borrowed_input.goose` 核对。池本身另用上游样例 33 原样验证。 |
| globals、threads | 冷全局帧见 `test/codegen/coroutine_cold_global.goose`。Sunbit 不将拥有资源的帧作为可复制线程消息，异步调度遵循任务执行器契约。 |
| answer_refused、result_unfinished、resume_finished | Sunbit 用 `receives` 声明输入，通过 `Step.Done` 取得完成值；用 `test/runtime/coroutine_send_fresh.goose`、`coroutine_resume_completed.goose` 验证驱动顺序。 |
| deprecated | 上游组合修饰符和帧字面量按原文遭拒；Sunbit 的普通函数弃用诊断继续由既有用例核对。 |

### 合并后的语义复验

双亲合并提交为 `c9764ecd`。普通池和整数句柄由 `typecheck_linear.h` 按消费形参跟踪。文件、网络等宿主类型由解析器按标准库声明识别，控制流检查记账，特化后的调用检查核对短借用和显式移交。文件关闭的 LSP 签名与标准库源码均显示 `linear file::Reader`，旧限定符有独立拒绝用例。原锁重建试验还固定了一个使用旧拼写的 Git 依赖：新工具链报告迁移错误，锁字节保持原样。将依赖迁移后显式运行 `bit lock --update 包名`，随后可离线构建。

两处上游夹具按已采用的 Sunbit 规则归类。调用即使终止也要满足声明的结果类型，因此覆盖多种目的地的上游程序进入类型错误用例。变更数组布局时只检查实际存储的相对引用，指向长度头的直接返回与转发返回都在移动前报告运行时错误。指向元素、元素内字段或空目标均通过。其余回归涵盖泛型回调持有切片、同名局部声明、常量展开中的前向兄弟函数以及每次迭代前重新读取可空变量。[多种调用目的地](../../../test/errors_tc/nonreturning_call_destinations.goose) · [直接返回数组](../../../test/runtime/named_result_whole_link_conversion.goose) · [转发数组](../../../test/runtime/named_result_prefix_link.goose) · [泛型回调](../../../test/errors_tc/shrink_before_funval_call.goose)

集成版的连接表、文件读取、Reader 帧、递归等待、格式化顺序、嵌套清理和帧复用用例均逐项比较 JIT、原生及 `-O0/-O2` 的输出与退出状态。相同 ABI 下，21 项帧大小逐项与升级前一致。普通线性句柄可以在协程的同步块内取得并消费，仍持有时暂停会报告该绑定。标准库文件句柄登记关闭后可跨暂停。[普通句柄](../../../test/errors_tc/coroutine_linear_handle.goose) · [同步块与恢复](../../../test/codegen/coroutine_resume.goose) · [文件资源](../../../test/codegen/coroutine_owned_reader.goose)


### 最终验收

双亲合并后的语义修复为 `8b03719f`。Windows 的 MSVC Debug 实测发现，2,000 层普通调用链在第 1,994 层触发栈保护。集成版将递归环的迭代工作移出普通调用路径，保持原有栈预算、保护余量和测试深度。macOS arm64 Debug 的函数入口反汇编显示，`CheckSpecBody` 的单层栈帧从 1,408 B 降到 192 B。原来的 2,000 层用例通过，6,000 层深嵌套仍得到正常诊断。包含此修复和迁移指南的候选源码为 `80ce96584d90974201a7f02f3ad8bfac62e6b982`。macOS arm64 源码基线运行 19 组、6,790 项通过。按测试器既有范围，TinyCC 跳过 45 个夹具和两个线程示例。独立 LSP、工程测试、注册表、缓存与锁事务均通过。四平台下载件的摘要、架构、离线构建和实际输出见[逐平台记录](../../design/sunbit-project-packages.md#snapshot-80ce965-四平台候选验收)。[四平台候选](https://github.com/gfushilu07-arch/sunbit/actions/runs/48022640380) · [同一提交 CI](https://github.com/gfushilu07-arch/sunbit/actions/runs/48022634484)
