# Sunbit 首个语言预览版实施计划

本文展开总方案的第 1–4 步，覆盖首个预览版 M1。先行任务的执行结果记录在下方，其余任务按各自验收条件推进。

**交付目标**　开发者从解包目录运行 `bit`，检查并构建一个完全用本语言编写的工具 `logq`，把生成的程序交给没有安装 Sunbit 的用户处理日志。

**架构与技术栈**　沿用 C++20 前端、TinyCC 进程内运行、C 后端、系统 C 编译器与 CMake。应用放入 `examples/logq/`，按第三方项目的方式仅使用公开标准库。编译器回归沿用现有夹具；应用和发行包验收由 Python 标准库驱动。

**设计依据**　[语言设计与调研](../../design/sunbit-direction.md)。Sunbit 工具链的命令名已确定为 `bit`。本计划提议预览阶段沿用 `.goose`，并采用下列 `logq` 接口。任务框用于实施时记录结果。

## 验收用的命令行契约

`logq [--level VALUE] [--count] [FILE|-]`。默认读 stdin。每行是一个 UTF-8 JSON 对象；从 1 开始编号。LF、CRLF 和末行无换行均可。空输入有零条记录，文件结束处的单个换行不额外产生记录；输入中的空行报错。

| 情形 | 可观察行为 |
| --- | --- |
| 无筛选或 `--level VALUE` | 依次输出匹配的原始行，每行以 LF 结束。筛选字段是顶层 `level`，区分大小写，只匹配字符串。缺失或类型不同则跳过；重复键与 `json::member` 一致，取第一个。 |
| `--count` | 成功读完后只输出匹配数和换行，零条输出 `0`。 |
| 参数缺失、未知参数或多余文件 | 退出码 2，stderr 显示用法。`--help` 输出用法并退出 0。 |
| 读文件失败、无效 UTF-8、坏 JSON 或顶层非对象 | 退出码 1，stderr 写输入名和原因；内容错误另带物理行号。遇到首个错误即停。筛选模式中已发出的行有效；计数模式遇错时 stdout 为空。 |
| stdin 读失败或 stdout 报告写入、刷新错误 | 退出码 1，stderr 报告错误。读取失败时只保留先前已输出的完整行。POSIX 管道读端提前关闭时遵循继承的 `SIGPIPE` 处置。 |
| 正常完成 | 退出码 0，stderr 为空。应用运行所需的代码和标准库编入可执行文件。 |

例如输入两行 `{"level":"info","msg":"ready"}` 和 `{"level":"error","msg":"disk"}`，`logq --level error` 输出第二行，`logq --level error --count` 输出 `1`。全程只保留当行、读取块、当行解析节点和计数器，空间随最长记录变化。

## 先行任务 · 上游基线与首版支持范围

- [x] 固定 Goose 提交 `f31704ff`，以 `docs/goose_spec.md` 为基线建立 [Sunbit 规范入口与兼容基线](../../sunbit-spec.md)，分列继承条款、已采纳的差异、已知实现限制和源码兼容范围。
- [x] 用该提交运行现有 baseline，保留平台、工具链版本和结果。逐项审阅 19 个已知失败夹具，记录影响的条款与用户可见后果。已将 12 项列为建议发行阻断、7 项列为兼容限制，并指明回归要求。候选日期取决于后续修复的工期。
- [x] 以该记录作为后续 `bit` 与 Goose 结果比较的共同起点。工具链身份工作和缺陷修复可以并行，候选包验收时统一核对阻断项。

本地 macOS arm64 baseline 已完成，5,995 项通过、24 次预期失败、0 项意外失败。[环境、跳过项与复跑命令](../../sunbit-spec.md#基线验证与复跑)

## 任务一 · 可辨认、可安装的 Sunbit 工具链

- [x] 在 `test/cli_paths.py`、`test/resource_paths.py` 或相邻的独立测试中固定用户入口。在含空格的解包路径和独立的空工作目录运行 `bit version`、`bit check hello.goose`、`bit run hello.goose`、`bit build -o hello hello.goose`。验证版本含 Sunbit 版本及可追溯的 Goose 基线，两种运行方式都得到同一行输出。首次验证应指出尚缺的发行入口。
- [x] 在 `CMakeLists.txt`、`src/main.cpp`、`src/version.cpp` 及负责路径的现有实现接入可执行文件名 `bit`（Windows 为 `bit.exe`）、版本和帮助信息。沿用同一套编译阶段。预览版使用独立的 `SUNBIT_HOME` 和默认缓存目录；在 `src/toolchain.h` 的 `GooseHome()` 入口统一解析供构建和包管理使用的目录，测试显式目录、默认目录与标准库发现。保留可运行上游回归的 `goose` 兼容入口或构建产物，让现有调用者继续可用。
- [x] 在 `scripts/package_release.py` 中适配发行文件与资源定位，盘点现有检查对 `goose`、`GOOSE_HOME` 和 build 目录的假设。`vscode/src/config.js`、`vscode/package.json` 使打包出的扩展在用户未指定编译器路径时查找 `bit`。打开同一份含 Tab 和非 ASCII 字符的错误源码，CLI 和 LSP 的位置各按自己的列编码指向同一处。
- [ ] 在原生平台执行现有 baseline（`python3 test/run_tests.py --exe <编译器路径> --profile baseline --cc native --require-clang`），在 Linux 沿用现有 sanitizer 配置。与先行任务保存的基线结果比较，记录新增失败、意外通过和已确认的修复；一次夹具可对应多个测试执行。

## 任务二 · 用本语言实现日志查询工具

- [x] 新建 `test/logq_cli.py`，用真实子进程以字节形式断言 stdout、stderr 和退出码。先写上表的例子，以及坏行前已有匹配输出、计数中途报错、空输入、空行、缺字段、重复键、非对象、合法非 ASCII 与非法 UTF-8 的用例。
- [x] 新建 `examples/logq/main.goose` 作为参数、输入和退出码入口；`examples/logq/query.goose` 处理单行。通过 `import os;` 使用公开接口。stdin 用 `read_line_status(out)` 区分正常结束与读取错误，普通文件用 `read_file(path, offset, max, out)` 按 64 KiB 分块，保留跨块的行片段。该 API 每块重新打开文件，预览验收使用内容固定的普通文件。加入恰好跨块的 CRLF、多字节字符、超出一个块的单行、末行无 LF 和打不开的文件测试。
- [x] 调用 `json::parse`、`json::member`、`json::as_string`。节点和解码缓冲区限于单行处理作用域，计数器只保存数字。标准库 JSON 解析器接受部分非 UTF-8 原始字节，因此在解析前验证原行编码；合法的 U+FFFD 应通过。匹配时写回原始输入行，保留空格、转义和字段顺序。[现有 JSON 契约](../../stdlib.md#the-document-tree)
- [x] 让同一组用例运行于 `bit run examples/logq/main.goose -- <参数>` 以及 `bit build -o <临时目录>/logq examples/logq/main.goose` 的产物。测试脚本接口定为 `python3 test/logq_cli.py --exe <编译器路径>`。在 `examples/logq/README.md` 给出从空目录构建、管道筛选和错误定位三个可复现示例。

## 任务三 · 验证语言的内存与诊断承诺

- [x] 用 `test/logq_cli.py` 生成固定宽度的 1 万行和 100 万行输入，边生成边写入临时文件，分别在新进程中执行原生 `--count`。计数必须精确；记录平台、编译器版本、优化级别、时间、峰值 RSS、最大行长和读取块大小。用操作系统的峰值进程指标，区分虚拟地址预留与实际驻留内存。
- [x] Linux 原生构建的建议验收线是大输入 RSS 比小输入多出的部分不超过 16 MiB（相同构建、行长和环境，各运行三次取中位数）。这是一项待测目标；超限时定位输入缓冲、JSON 节点或运行时驻留页的增量，保留原始数字。逐行查询和 `--count` 各测一次，前者将 stdout 定向到文件或空设备。
- [x] 在 `test/lifetimes/` 和 `test/errors_tc/` 核对或补齐与应用直接有关的一对用例：能在单行作用域内读取借用的字段；不能把短作用域输入的视图保存到更长寿命的目的地。写入应用文档的每个语言或标准库缺口，都附最小例子、负责层和是否阻挡交付。上游性能数字单独标明来源。

## 任务四 · 从发行包完成第一次用户验收

- [x] 接入 `.github/workflows/ci.yml` 运行应用测试。在 `.github/workflows/release.yml` 和 `scripts/package_release.py` 延用四个目标：Linux x64、Windows x64、macOS arm64 和 macOS x64。产出工具链归档、相应平台的 `logq` 可执行文件和 SHA-256 校验和；包内文档列明 `build` 需要的系统 C 工具链。
- [x] 沿用发行流程现有的“移走构建树”测试。解包后把 `examples/logq/` 单独复制到仓库外，使用包内编译器和标准库构建。把生成的 `logq` 拷到另一个临时目录，移除 Sunbit 的 PATH 和缓存依赖，用同一份输入比对结果。覆盖 Windows 的 `.exe`、路径空格，以及系统找不到 C 编译器时 `build` 的诊断。
- [ ] 先用手动构建产生候选归档与测试结果。验收记录列出四个平台、两条运行路径、已知限制、RSS 原始数据及上游基线；将源码兼容和诊断差异记入项目规范。这个里程碑的完成证据是另一位开发者依据随包说明成功构建并运行首个应用。

## 工作量与关键路径

按一名熟悉 C++ 和编译器工程的开发者估算，工具链身份与路径 3–5 个工作日，CLI 与双后端测试 3–5 日，内存和诊断验证 2–3 日，发行包与四平台验收 3–5 日，顺序总量约 **11–18 个工作日**。估算以能使用现有 CI runner 为前提。先行任务中的基线梳理及阻断缺陷修复需单独估算。任务一启动后工具开发可以用基线 Goose 推进，最终签收使用 Sunbit 候选包。

## 实施记录 · 2026-11-30

`bit` 与 `goose` 共享编译产物，根据启动名选择版本、帮助和缓存。VS Code 保留原扩展设置与 LSP 握手协议，默认通过 `bit` 启动。调研时对照了 rustup 的多名称入口。Sunbit 已有完整编译管线，接入该命令只需要 CMake 和现有 C++ 驱动。[rustup 入口实现，6898ba6d](https://github.com/rust-lang/rustup/blob/6898ba6d347d1ab91bc03d5f352bf3e665e9f1be/src/bin/rustup-init.rs)

上游夹具 `fixed_assignment_defer` 在固定大小值赋值时暴露了内联后提前写回的问题。Sunbit 让这类控制表达式先生成可复制的结果，再写入可观察的目的地。需要最终地址构造的类型继续遵守原有契约。对照 Go 编译器用临时值保持求值顺序的实现，本仓库修复位于 C 代码生成阶段。原用例在 JIT 和原生构建的三个优化级别都输出 `7`。[Go 求值顺序处理，3fabb12e](https://github.com/golang/go/blob/3fabb12ed4319bf21867d5ad5ff0032b9f21c8b1/src/cmd/compile/internal/walk/order.go)

`logq` 的入口与单行查询分别放在 `main.goose`、`query.goose`。JSON 解析与 UTF-8 解码沿用标准库。jaq 将 CLI、查询求值与 JSON 支持分包，Sunbit 的单字段筛选只需要公开的 JSON 树接口和两个源文件。[jaq 工作区结构，126f17a7](https://github.com/01mf02/jaq/blob/126f17a7f3137876aeaa73dd5246811068f767bd/Cargo.toml) · [logq 使用说明](../../../examples/logq/README.md)

复跑工具链契约使用 `python3 test/sunbit_cli.py --bin-dir build`。复跑应用与内存测量使用 `python3 test/logq_cli.py --exe build/bit --measure`。测试将源码复制到仓库外的含空格目录，构建原生程序，单独部署，并清空该程序的 PATH 后验证输出、stderr 与退出码。

macOS arm64 完整 baseline 从 5,995 项通过、24 次 XFAIL 变为 5,997 项通过、20 次 XFAIL，逐组差异来自一个修复。[规范与基线对照](../../sunbit-spec.md#sunbit-预览版验证记录)

内存测量使用固定 35 字节的 JSON 对象，一条记录另加 LF，每 1,000 行有一条匹配。下表为独立进程各运行三次得到的峰值 RSS 中位数。文件读取块长 65,536 字节，原生构建使用 `-O2`。Linux arm64 的两种模式均通过 16 MiB 增量验收线。macOS 用 `wait4`，Linux 用 GNU time 的子进程峰值。本机原始数据和每次耗时保存在 `build/sunbit-preview/{macos-arm64,linux-arm64}/logq-memory.json`。

| 平台 | 模式 | 1 万行 | 100 万行 |
| --- | --- | ---: | ---: |
| macOS arm64 | 计数 | 1.88 MiB | 1.86 MiB |
| macOS arm64 | 行筛选 | 1.86 MiB | 1.86 MiB |
| Linux arm64 容器 | 计数 | 1.40 MiB | 1.40 MiB |
| Linux arm64 容器 | 行筛选 | 1.40 MiB | 1.39 MiB |

正在使用的 `query_line` 在单行作用域内借用解析出的字段并通过类型检查。已有负例 `test/errors_tc/slice_element_inner_local.goose` 将内层行缓冲的切片保存到外层数组，`bit check` 按 §9.2 在赋值处拒绝。JSON 文档树的正例也已纳入完整回归。

已用 macOS arm64 Release 构建内置 physics、gfx、audio、ui 的开发预览归档、独立的 `logq` 与 SHA-256 清单。移走整个构建检出，再将归档解包到含空格的新路径。包内编译器通过 CLI 与 LSP 验收，JIT、重新构建的程序、随包程序各通过 30 个应用用例。Linux arm64 容器通过 CLI 与 60 个应用用例。四目标发行矩阵已接入 CI；本轮尚待 Linux x64、macOS x64、Windows x64 的候选包、Linux sanitizer 和独立开发者验收。

## 0.1.0-dev.1 审计记录

| 审计对象 | 上一版实测 | 本轮改动与验收方法 |
| --- | --- | --- |
| 编译器类型检查 | 单结果初始化和多结果转发各有一个把 `Pair` 当作 `i64` 的用例，均通过 `bit check`。 | 两个用例现在均在第 5 行报告期望 `i64`、实际为 `Pair`。保留原始负例，新增多结果负例及合法的整数拓宽正例。 |
| `logq` 和 `os` | stdin 读取出错时 `--count` 输出 0 并成功退出。把 stdout 接到只读文件时，`--help` 也成功退出。 | 读取失败时保留先前读完的行，抑制最终计数。正常退出前检查 stdout。测试覆盖只读输出、输入中途出错、缓冲区回滚和 POSIX 管道提前关闭。 |
| 已修复的代码生成 | `fixed_assignment_defer` 曾因优化改变赋值顺序。 | JIT 和原生在 -O0、-O1、-O2 均仍输出 7。同一组合下合法的发散控制流和整数拓宽用例均通过。 |
| 发行资源发现 | 源码树中的标准库可能掩盖归档缺件。 | 发行构建清空标准库和 TinyCC 的编译时回退目录。CI 从真实归档解包，并验证单独拷出的 `bit` 能报告缺少标准库，显式指定随包标准库后能检查同一程序。 |

| 0.1.0-dev.1 实测 | 结果 |
| --- | --- |
| macOS arm64 完整 baseline | 19 个分组，5,999 项通过、19 次 XFAIL、0 项意外失败。带断言和四个原生模块，用时 827 秒。 |
| macOS arm64 发行归档 | 从含空格的路径运行包内编译器，移走原构建目录和源检出后通过 CLI、LSP 和 62 项示例检查。`logq` 的 JIT、从随包源码构建的程序、随包二进制各通过 37 项。 |
| Linux arm64 | Docker Desktop 中断后，在 Lima 的 Ubuntu 24.04 容器用 Clang 18.1.3 重新编译。通过 CLI、LSP、JIT 和原生运行时 I/O 检查，两个错配程序均按预期遭拒。`logq` 两条运行路径共通过 74 项。 |
| 编辑器与应用运行时 | macOS 的 VS Code 扩展 42 项全部通过。对 `logq` 生成的 C 和嵌入运行时启用 ASan/UBSan，macOS arm64、Linux arm64 各通过 37 项。 |
| 内存 | 文件输入从 1 万行增至 100 万行，每种规模测三次。计数和筛选两种模式的峰值 RSS 中位数在 Linux 均为 1.625 MiB，在 macOS 均约为 1.84 MiB。 |

日志、内存测量原始值与归档校验和保存在本地 `build/sunbit-preview/0.1.0-dev.1/`。上版与本版生成的 C 均有一条 `frexp` 的指针对齐警告，已运行的用例未报告运行时错误，C 互操作的对齐保证仍需单独核实。Linux 的完整编译器 sanitizer 回归、三个其余发行目标的归档和独立开发者验收仍待完成。

## dev.1 之后的编译器审计

§5.1、§7.5–7.6 的四个引用捕获负例已移除 XFAIL。`bit check --diagnostics json` 在各自的 `nodes.clear()` 所在行报告仍有引用待使用。正例覆盖同名整数遮蔽、初始化次序、同签名函数替换，以及回调参数。TinyCC 和原生程序在 -O0、-O1、-O2 均通过。审计新增一个合法程序误报的夹具，跟踪隐式 `it` 被转交给重载函数时的歧义。显式命名块参数可通过检查。[验证用例与迁移说明](../../sunbit-spec.md#静态函数值的引用捕获--dev1-之后)

全量测试还发现，同时写出 C 文件并运行 JIT 时，TinyCC 曾从错误的目录查找项目头文件。修复后，调用目录、头文件目录、输出目录可以分开。即时运行输出 17，移动源码和生成的 C 后用 Clang 编译，程序仍输出 17。[头文件回归](../../../test/jit_runtime.py)

复核四个引用捕获负例时，诊断仍落在各自的清空操作。复核 C 头文件时发现，命令行传入相对头文件和绝对输出路径时，生成的 C 会从错误位置查找头文件。修复后，含空格的三个目录可使用相对与绝对路径的三种组合。每种组合都实测了 TinyCC 即时运行，以及移动整棵目录后用 Clang 编译运行，两次均输出 17。[路径回归](../../../test/jit_runtime.py)

§4.4、§8.2 的分派赋值已修复。测试覆盖实参顺序、漏赋值的读取、可能重复写入的 `let`、会终止的分支以及内建成员和回调调用。五个原有 XFAIL 已按原始预期通过。[分派规范与兼容记录](../../sunbit-spec.md#枚举分派与确定赋值--dev1-之后)

2026-12-01 再次审计头文件路径和分派赋值。四种相对与绝对路径组合在即时运行和移动目录后的原生编译运行中均输出 17。对三个分支分别赋值、跳过或终止，分派后读取或再次赋值，共 54 种组合，诊断均与预期一致。

§3.8、§6.5 的可空序列已修复。循环体可能把来源重新绑定为 null 时，回到循环头的路径必须已重新判空。覆盖了自然继续、显式 `continue`、`break`、普通返回、下标求值期间提前返回，以及分派调用改变全局绑定。[规范、迁移与验证](../../sunbit-spec.md#可空序列的循环读取--dev1-之后)

§5.4、§7.3 的四个池默认值阻断项已修复。回归覆盖零长度、运行时数量、可写别名和保留原长，正例核对新增元素的构造次数、旧元素内容和从默认值提前返回。已登记的发行阻断夹具全部通过。预览版接下来需要在 Linux x64、Windows x64 和 macOS x64 验收候选包，并由另一位开发者用包内的 `bit` 从源码构建和运行 `logq`。[池默认值规范与迁移](../../sunbit-spec.md#切片池默认值与函数返回路径)

### macOS x64 候选包验收 · 2026-12-01

在 Apple silicon 上使用 CMake 4.2.1 和 Apple Clang 21.0.0 构建 x86_64 Release，最低目标系统为 macOS 13.3，内置 audio、gfx、physics、ui。审计时发现两个选择目标架构的地方。指定 `-DCMAKE_OSX_ARCHITECTURES=x86_64` 后，CMake 的系统处理器仍为 arm64，原配置为 TinyCC 选择了 ARM 后端。修复这一点后，Intel 版 `bit` 在 Rosetta 下调用默认 Clang，生成的 `logq` 又是 arm64。现按 CMake 指定的架构构建 TinyCC，`bit` 按自身架构编译和链接原生代码。两个架构曾指向同一个运行时对象缓存，现在各有独立目录。[CMake 4.2 的目标架构设置](https://cmake.org/cmake/help/v4.2/variable/CMAKE_OSX_ARCHITECTURES.html) · [随包 SDL 的架构选择，fa2c02bb](https://github.com/libsdl-org/SDL/blob/fa2c02bb6e21974a89ea9824bc53c9932abe5f9c/cmake/sdlcpu.cmake) · [TinyCC 固定版本的本机 JIT 条件](https://github.com/TinyCC/tinycc/blob/0fb54300b56512754221d80adda85ddb9815bceb/tcc.h)

本机在仓库外的含空格目录解包，并移走本次构建树。用 `lipo` 核对包内程序与重新构建的 `logq`，再在 Rosetta 下运行。CLI 与 LSP 通过，JIT、重建的可执行文件和随包程序共通过 111 项应用检查，CMake 原生包和 C 扩展也分别通过构建与即时运行。用修复前的 arm64 `logq` 作对照，新的发行检查按预期拒绝该产物。macOS arm64 另跑四模块完整基线，19 组 6,047 项通过、5 次预期失败、0 项意外失败。复跑应用检查可用 `python3 test/logq_cli.py --exe "$package/bit" --project "$package/examples/logq" --native "$package/logq" --macos-arch x86_64`。

手动发行工作流会在四个平台通过后提供合并的 `SHA256SUMS`。标签发布时再次核对下载的文件。macOS Intel 实机、Linux x64、Windows x64 的本版候选包及独立开发者验收仍待完成。本地 macOS x64 归档、独立程序、校验和与日志在 `build/sunbit-preview/macos-x64/` 的对应提交子目录中。

复核 `675c7722` 时，两个架构轮流使用同一缓存构建并运行四次，各自产生正确架构的运行时对象和 `logq`。对 Intel 归档复验了校验和、CLI、LSP 和 111 项应用检查。发行工作流原先读取检出目录的样例，现用 `--samples-dir "$package/samples" --cc native` 读取包内源码、头文件和输入，以仓库中的预期输出校验。补齐了第 32 个样例的两行预期输出。Intel 归档实测通过 32 个原生和 30 个 JIT 样例，两项线程样例属于已有的 JIT 跳过项。分别从解包副本移走源码和标准输入夹具，两次均提前报出缺失文件。

手动运行可指定标签，发行工作流现同时检查事件和引用类型。用同一份工作流的命名脚本和发布条件验证了手动分支、手动标签和推送版本标签三种情况，前两种生成快照，推送版本标签才进入发布作业。[GitHub 工作流分派接口](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event)

### 四个平台的产物识别与 Linux x64 验收 · 2026-12-01

发行矩阵把平台名传给 `test/logq_cli.py --release-platform`。验收先核对包内的 `bit` 和 `logq`，编译包内项目后再核对新生成的程序。macOS 沿用 `lipo`。Linux 和 Windows 分别从 ELF 和 PE 文件头读取格式、位宽和机器类型，随后才运行应用用例。对照了 PyPA packaging 25.0 读取 ELF 标识和 Go 1.25 读取 PE 签名及机器类型的做法，这几项检查可直接用 Python 标准库完成。实测 x64 ELF 和 PE 通过，对应格式的 ARM64 程序均被拒绝。[PyPA ELF 读取实现](https://github.com/pypa/packaging/blob/25.0/src/packaging/_elffile.py) · [Go PE 读取实现](https://github.com/golang/go/blob/go1.25.0/src/debug/pe/file.go) · [Microsoft PE 格式](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)

在 Apple silicon 上用 Lima 2.1.1 与 Rosetta for Linux 运行 Ubuntu 22.04 amd64 用户态，以 GCC 11.4、CMake 3.31.10 构建四模块 Release。第一次解包时 CLI 和应用用例均通过，`samples/16_records.goose` 却在类型检查阶段停住。原版在 Rosetta 和 QEMU 8.2.2 下都超时。GCC 对 `HoldForSequence` 报出了循环条件变量可能未初始化的警告。把访问路径向父节点的推进移到循环体内后，同一 GCC 构建在 `-O0` 和 `-O2` 均能检查并运行该样例。另有两个存活期正例的 JIT 与原生输出一致，18 个应拒绝的用例仍报出预期诊断。已有程序无需迁移。[GCC 对同类条件变量的修复 PR86769](https://github.com/gcc-mirror/gcc/commit/35d40b56eb6e7ac63c790a799d3b367742d58a5e) · [Lima 的跨架构执行方式](https://lima-vm.io/docs/config/multi-arch/)

移走构建树后，从含空格的路径使用包内 `bit` 重建 `logq`。CLI、LSP、111 项应用检查、32 个原生样例和 30 个 JIT 样例通过，两个线程样例为已有的 JIT 跳过项。验收会检查全部四个内置模块，避免缺包导致对应样例被跳过。编译器引用的最高 glibc 符号版本为 2.35。本地归档、独立程序、校验和与验收日志按编译器提交保存在 `build/sunbit-preview/linux-x64/` 下。Linux x64 实机、Windows x64、macOS Intel 实机和独立开发者首次使用仍待验证。

从提交 `a1427e9e` 重新构建后，最终归档通过了上述解包验收，复制到宿主机后再次通过 SHA-256 校验。另用 QEMU 10.0.0 启动 Ubuntu 的 x86_64 Linux 5.15.0-1113-kvm 内核，用归档内的编译器对第 16 个样例进行类型检查和 JIT 输出比对，并确认独立 `logq` 的筛选计数正确。单独尝试 QEMU 8.2.2 用户态翻译时，类型检查成功，执行 JIT 和原生 `logq` 时模拟器均报告内部 SIGSEGV，该执行方式仍有兼容限制。[QEMU 直接启动 Linux 内核](https://www.qemu.org/docs/master/system/linuxboot.html)

复核时用 MinGW-w64 生成同架构的 EXE 与 DLL。原先两者都通过 Windows 产物检查，现在检查 PE 文件头中的可执行映像和 DLL 标志。样例齐备性也改为核对 Git 跟踪的随包文件，覆盖字体、WAD 和其他数据。拿掉 `data/freedoom1-e1m1.wad` 时，即使本机跳过图形样例也会报告具体文件。另复跑了 Linux 归档校验和与 x86_64 内核检查、Intel 包的 111 项应用检查，以及 macOS 上三个循环正例和 18 个拒绝用例。[Microsoft PE 文件头特征](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format#characteristics)

### Windows x64 交叉构建与验收 · 2026-12-01

原构建在生成 `libtcc1.a` 时直接执行目标平台的 `tcc.exe`，macOS 无法运行它。TinyCC 的固定版本支持由宿主机执行、为 Windows x64 生成代码的驱动；LLVM 的交叉构建也区分运行生成工具的主机和产物的目标。Sunbit 现在可以通过 `GOOSE_TCC_FOR_BUILD` 指定同版本、同目标 ABI 的驱动，也支持 CMake 的交叉执行器。编译器内的 JIT 仍链接目标平台的 TinyCC。[TinyCC 固定版本的构建规则](https://github.com/TinyCC/tinycc/blob/0fb54300b56512754221d80adda85ddb9815bceb/Makefile) · [LLVM 20.1.8 的生成工具](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/llvm/cmake/modules/CrossCompile.cmake) · [CMake 4.2 交叉执行器](https://cmake.org/cmake/help/v4.2/variable/CMAKE_CROSSCOMPILING_EMULATOR.html)

用面向 Windows x64 的 MinGW-w64 CMake 工具链配置构建树，令 `GOOSE_BUILTIN_LIBS=all`，并清空 `GOOSE_STDLIB_PATH` 与 `GOOSE_TCC_LIB_PATH`。初次配置生成 `build-win/tcc/config.h` 后，可从仓库根目录执行以下命令。宿主机上的 `cc` 编译生成工具，Windows 上的 C 编译器用于从随包源码构建 `logq.exe`。

```sh
cc -O2 -Ibuild-win/tcc -DTCC_TARGET_X86_64 -DTCC_TARGET_PE -DONE_SOURCE=1 \
  third_party/tinycc/tcc.c -o build-win/host-tcc
cmake -S . -B build-win -DGOOSE_TCC_FOR_BUILD="$PWD/build-win/host-tcc"
cmake --build build-win --config Release
python3 scripts/package_release.py --stage-windows --build build-win --out dist/sunbit
```

把暂存的目录和 `scripts/package_release.py` 复制到 Windows，使用匹配 MinGW ABI 的 C 工具链运行 `python package_release.py --finish --out dist/sunbit`，再归档。此命令用包内编译器生成应用和两份手册，支持重试。原生发行作业继续使用原有打包命令。预验收使用 Windows Server 2022 的 Windows PE（10.0.20348.587）、QEMU 10 全系统模拟和 LLVM-MinGW Clang 23.1.6。JIT、重建程序和随包程序合计通过 99 项 Windows 应用检查。[微软 Windows Server 2022 评估介质](https://www.microsoft.com/en-us/evalcenter/download-windows-server-2022) · [iPXE wimboot 2.9.0](https://github.com/ipxe/wimboot/releases/tag/v2.9.0) · [LLVM-MinGW 工具链](https://github.com/mstorsjo/llvm-mingw/releases/tag/20261117)

从干净提交 `ae69b4c2` 构建的 MinGW 候选包已在上述 Windows 环境中完成打包。在含空格的目录解压最终 ZIP 后，`bit run`、用 `bit build -O2` 重建的程序、独立部署的随包程序各通过 33 项检查。CLI 与 LSP 测试通过，清空 PATH 后从源码构建按预期返回退出码 1，并提示如何指定 C 编译器。ZIP 和单独发布的 EXE 通过 SHA-256 复核，ZIP 摘要为 `4317605288cbf3a76d9fd24384197ff8bfdccf9cfca542b52e8cedfbcd10772c`。产物、校验清单和测试日志位于本次构建的 `build/sunbit-preview/windows-x64/ae69b4c2/`。

Windows 样例通过 27 个原生执行和 25 个 JIT 执行。两个线程样例仅在原生模式通过。另用 `audio_mixer`、`physics_world` 和 `ui_widgets` 验证三个模块，各自通过 JIT、原生编译和原生输出比对。WinPE 中 SDL 未找到可用 GPU，5 个图形样例跳过。使用 SwiftShader 补测时，单帧探针以 `0xC0000005` 退出，未取得渲染输出。Windows 图形验收仍需在有可用图形设备的环境复跑。发行工作流的 Windows Server 2022 / MSVC 构建，以及另一位开发者按随包说明独立重建应用的签收，均待完成。[SwiftShader 软件 Vulkan 实现](https://github.com/google/swiftshader)

### Windows x64 MSVC 候选包 · 2026-12-01

审计发现，单配置生成器仍能在构建根目录找到编译器，即使请求的配置没有为原生模块生成链接响应文件。现在，打包器根据 CMake 生成的内建包表区分纯 Sunbit 包与需要链接的包，后者缺少响应文件时会指出缺失路径。提交 `fcab930a` 也修复了重试时部分替换手册的问题。回归先制造失败，核对上一次的输出，再移除故障重试。macOS 的 111 项应用检查和 Windows 的打包重试均通过。

从 `fcab930a` 的干净检出在 Windows Server 2022 WinPE 10.0.20348.587 中构建，使用微软 x64 MSVC 19.44.35230、Windows SDK 10.0.22621.0、CMake 3.31.10 和 Ninja。编译器及四个内建模块均使用 Release 配置。构建树和内建包源码移走后，从最终 ZIP 解包，通过 CLI/LSP 和 99 项应用检查。随包 EXE、包内编译器重建的 EXE 以及 JIT 分别核对 33 项。无 GPU 环境通过 27 个原生样例和 25 个 JIT 样例。产物与原始日志在 `build/sunbit-preview/windows-x64/fcab930a-msvc/`，ZIP 的 SHA-256 为 `d14ce1673c6c5d2babd6f56b536bfbaf973be51b3c3444a5048bb20c6e890870`。[微软 C++ 命令行构建工具](https://learn.microsoft.com/en-us/cpp/build/building-on-the-command-line?view=msvc-170) · [msvc-wine 的工具链组件选择，5dd11504](https://github.com/mstorsjo/msvc-wine/blob/5dd115047b7ddcbb53cbc8b5b14163a20f4334fe/vsdownload.py)

提交 `d3f0cb37` 让发行工作流显式选择 Visual Studio 2022 x64，让样例的原生编译使用验收指定的 C 编译器，并增加 `--require-gpu`。在 macOS arm64 上强制指定 Clang 时，5 个图形样例在 JIT 和原生模式均通过。在同一台机器上禁用可用的 SDL GPU 后端后，严格模式准确报告 5 个样例缺失并返回 1。[测试命令](../../testing.md) · [SDL 3.4.16 的 GPU 设备实现](https://github.com/libsdl-org/SDL/tree/release-3.4.16/src/gpu)

在同一套 MSVC 归档上，通过 LunarG VulkanRT 1.4.328.1 和 Mesa lavapipe 26.3.1 重跑严格验收。WinPE 使用同一份 Server 2022 评估介质中的 DXGI 组件，虚拟机分配 3,600 MiB 内存。选择 SDL 的 offscreen、Vulkan 和 dummy 音频，使用一个 lavapipe 线程、128 位向量宽度。来自随包目录的全部 32 个样例通过原生执行，30 个通过 JIT，两个线程样例仍受已登记的 JIT 限制。5 个图形样例的两条执行路径全部通过，包括物理样例的 120 帧、3,000 个箱子和截图成功标志。期望来自仓库原有的 stdout 夹具。手动发行工作流选择 `require_windows_gpu` 时，会下载并校验同版本测试驱动。实际本地构建使用 Ninja，GitHub 托管的 VS 生成器作业和独立开发者签收仍待执行。[LunarG 发布文件与 SHA-256](https://vulkan.lunarg.com/sdk/files.json) · [Mesa Windows 26.3.1 发布归档](https://github.com/pal1000/mesa-dist-win/releases/tag/26.3.1)

另行复核先前的 `ae69b4c2` MinGW 包。补齐 DXGI 后，5 个样例都能原生渲染首帧。在单独的较小 WinPE 虚拟机中，运行完整帧数时仍有差异。Mesa 路径的物理样例发生未处理的 `0xC0000005`，异常地址位于 `vulkan_lvp.dll`。Direct3D 12 路径的立方体、Minecraft 和 Doom 通过两种执行模式，物理和 UI 样例未达到原有预期。把同一份 MinGW 包移到通过 MSVC 验收的 3,600 MiB 环境，在相同的 Vulkan 加载器和驱动设置下复跑物理、UI 两个有差异的样例，两者的 JIT 和原生输出全部通过。内存和驱动配置都发生过变化，尚未确定其中哪个条件触发了早先的故障。对照日志为上一候选目录下的 `mingw-comparison.log`。

### GitHub 托管候选包验收 · 2026-12-01

Sunbit 仓库的首个手动候选版是 `snapshot-c234588`。审计时发现 JIT 比对会忽略输出末尾的空行，托管工作流也未设置本地严格验收使用的 GPU 并发数。提交 `c234588a` 让 JIT 保留行末差异，只归一化 CRLF，并让 Windows 严格模式一次运行一个图形程序。已有 Sudoku 和 Life 夹具的末尾空行在两种后端均保留。这次手动运行启用了 `require_windows_gpu`，四个构建作业和校验和作业全部成功，发布作业按条件跳过。[审计提交](https://github.com/gfushilu07-arch/sunbit/commit/c234588a3f4caa3c2a0fb9d72aa7236108ba64cc) · [运行日志与候选产物](https://github.com/gfushilu07-arch/sunbit/actions/runs/46621913846)

| 托管平台 | logq 检查 | 原生样例通过 | JIT 样例通过 |
| --- | ---: | ---: | ---: |
| Windows Server 2022 x64，MSVC 19.44.35230 | 99 | 32 | 30 |
| Ubuntu 22.04 x64 | 111 | 32 | 30 |
| macOS 15 arm64 | 111 | 32 | 30 |
| macOS 15 Intel | 111 | 27 | 25 |

Windows 作业实际使用 Visual Studio 2022 x64 生成器，5 个图形样例均在原生和 JIT 下通过。Intel macOS runner 跳过了这 5 个图形样例。四个平台均保留已登记的两个线程样例 JIT 限制。[Windows 作业](https://github.com/gfushilu07-arch/sunbit/actions/runs/46621913846/job/142553614449) · [Intel macOS 作业](https://github.com/gfushilu07-arch/sunbit/actions/runs/46621913846/job/142553614305)

下载四个工具链归档、四个独立程序和同次运行的清单后，8 项 SHA-256 全部匹配，各平台独立程序与归档内的程序逐字节一致。另在 Apple Silicon 上从下载的两个 macOS 归档各重建并复验 `logq`，Intel 版本通过 Rosetta 执行。两者各通过 111 项检查，对一条 info 和一条 error 输入执行 `--level error --count` 均输出 `1`。独立签收仍需另一位开发者记录运行链接、平台、归档摘要、`bit version` 和查询结果。[复验步骤](../../../README.md#try-a-sunbit-candidate)

### M1 用户签收 · 2026-12-02

项目负责人确认签收候选版 **`snapshot-ce39be6`**，对应提交 `ce39be6907bef26225758f4288119698fbe0abe9`。实机复验由 Codex 按用户指定，通过 Electerm 在另一台 Windows x64 电脑执行。该机运行 Windows build 26200，配备 NVIDIA GeForce RTX 3060，默认检测到中文版 MSVC 19.44.35224。前一候选版在这台电脑上误读编译器版本，原生构建退出码为 3。签收版本修复了这一问题。[版本识别修复](https://github.com/gfushilu07-arch/sunbit/commit/ce39be6907bef26225758f4288119698fbe0abe9)

| 实机操作 | 观测结果 |
| --- | --- |
| 核验归档 `sunbit-snapshot-ce39be6-windows-x64.zip` | SHA-256 为 `458e81c65558dd877184c62ee65b87657dc6d62068bbfb8ed8610b644be99619`，与同次工作流的清单一致 |
| 在解包目录运行 `bit version` | `Sunbit snapshot-ce39be6 (Goose baseline f31704ffd3770f1d68c7359ff1f3b7c52c88f32b, build snapshot-ce39be6, runtime 0420b39890f8)` |
| 在仓库外分别用 `bit build --offline -O2` 构建随包源码，再将两个 exe 复制到独立目录 | 两次构建成功，使用新的工具链缓存。独立目录中只有 `logq.exe` 和 `packidx.exe` |
| 将一条 info 和一条 error 的 JSON 记录交给 `logq --level error --count` | 输出 `1`，退出码 0 |
| 让 Git 生成单对象包索引，用 `packidx INDEX --stdin sha1` 查询其对象 | `packidx` 和 `git show-index` 的偏移均为 `12`，查询退出码 0 |

同一提交的 Windows x64、Linux x64、macOS arm64 和 macOS x64 均通过托管解包验收，四份工具链归档和四个单独分发的 `logq` 文件共八项 SHA-256 全部吻合。Windows 启用严格 GPU 模式。Intel macOS 跳过五个需要 GPU 的样例，各平台沿用两个线程样例的 JIT 限制。候选包由手动工作流生成。[候选包与四平台验收](https://github.com/gfushilu07-arch/sunbit/actions/runs/46817540351) · [源码 CI](https://github.com/gfushilu07-arch/sunbit/actions/runs/46817538657)
