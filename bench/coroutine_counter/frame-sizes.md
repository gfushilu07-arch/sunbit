# 协程暂停点与帧大小

2026-12-04，在 macOS arm64 上对照提交 `8d7e1bce` 和本次优化。两个编译器构建使用同一套 CMake 配置，输入均为仓库中的原始程序。用 `bit -O0 -g` 生成 C，按构造函数的源码位置识别每个特化，再用 Clang 22.1.4 读取目标 ABI 的结构体字节数。每次调用分配一个固定大小的帧，列在同一行的所有暂停点共用表中的大小。内嵌子帧计算在父帧内。执行器独立分配的递归帧、流缓冲和运行时 I/O 缓冲有各自的存储。这里的数值只衡量单个编译器帧。

从同一份源码目录运行两次即可对照，输出列依次为声明位置、函数名和字节数。脚本在临时目录中生成 C，需在 PATH 中有 Clang，也可通过 `--clang` 指定。[测量脚本](frame_sizes.py)

```sh
python3 bench/coroutine_counter/frame_sizes.py /path/to/before/bit
python3 bench/coroutine_counter/frame_sizes.py /path/to/after/bit
```

### 暂停与恢复时还需要哪些值

下表的行号对应源码。最后一列列出恢复或取消清理仍需使用的源值，另注明由执行器持有的操作。程序计数器、结果接收槽及内嵌驱动的内部状态包含在字节数中。[文件复制](../../examples/filecopy/main.goose) · [异步流](../../test/codegen/async_stream_storage.goose) · [递归任务](../../test/codegen/async_recursive_await.goose)

| 函数与暂停点 | 优化前 B | 优化后 B | 恢复或清理所需的值 |
| --- | ---: | ---: | --- |
| `copy`，24 打开源，28 创建目标，33 读取，39 写入 | 24,831 | 24,823 | 打开源时等待返回 Reader。创建目标时须保有 `reader`。读取时保有 `reader`、`writer`，写入时另有 `part` 和块内进度 `done`，以便短写后继续。退出时 defer 写回 `close_status`。`confirmed` 和 `unconfirmed` 是全局变量。 |
| `large`，10 交付 Batch | 4,816 | 4,816 | 恢复后返回 `b.words[599]`，当前实现保留整个 `b`。 |
| `reuse`，19、23 请求下一项，27 关闭流，29 组出口 | 14,541 | 9,733 | 两次请求之间保有 `sum`、`s`、组和循环进度。关闭时 `s` 已移交，下一轮仍需累计值和循环进度。组退出后交付 `sum`。`Yield b` 和 `Done n` 均在各自分支内用完。 |
| `waiting`，36 循环检查点，38 交付 | 32 | 32 | 检查点保留循环进度。交付后只需完成和执行已登记清理。 |
| `child`，45 请求下一项，47 组出口 | 58 | 58 | 组管理生产者。收到的 `item` 在组出口前打印，外层 defer 在取消时也会执行。 |
| `cancel_pending`，53 检查点，55 等待子任务，56 组出口 | 64 | 64 | 检查点保有 `g`、`h` 和循环进度。join 已消费 `h`，组继续负责清理。 |
| `self_cancel`，64 交付，65 组出口 | 16 | 16 | 已取消的 `inner` 组和已登记的 defer 决定退出路径。 |
| `read_cancelled`，71 请求下一项，73 组出口 | 58 | 58 | 组持有生产者，正常恢复才会读取 `item`。 |
| `chain`，5 检查点，7 等待递归子帧 | 40 | 40 | 基例恢复后直接返回 1。递归路径上 `child` 已移交，恢复后使用新收到的 `value`，原参数 `n` 已用完。 |
| `even`、`odd`，13、17 相互等待 | 各 17 | 各 17 | 直接传回独立子帧的完成值。 |
| `cold_only`，构造后直接丢弃 | 16 | 16 | 无暂停点，作为冷帧对照。 |
| `grouped`，28 等待子任务并退出组 | 48 | 48 | 组清理和 join 的完成值。子任务句柄已移交。 |
| `pending`，36 定时等待或 37 递归等待 | 16 | 16 | 每一层均已登记 `dropped()`，取消时逐层执行。 |
| `cancelled`，40 等待子任务并退出期限组 | 32 | 32 | 期限组和等待中的递归链。 |
| `launch`，48 等待子任务并退出组 | 72 | 72 | `operation` 已转入子任务，join 消费 `child` 后组仍需清理。 |
| `relay`，51 等待 `launch` | 96 | 96 | 直接传回子任务的完成值。 |

### 实现与验证

`reuse` 的 `Yield b` 含 600 个 i64，共 4,800 字节。`Done n` 再占 8 字节。旧状态机会将两个匹配值各复制到一个永久帧字段，然后才执行分支。现在，固定大小且不含借用和资源的匹配值在同步分支中直接使用，字节数共减少 4,808（33.1%）。`filecopy` 同样省下 `Written result` 的 8 字节。生产者 `large` 在交付后仍读取 `b`，所以它的帧仍需 4,816 字节。

编译器在源码分支内有等待、具有控制转移的语句或任务登记时保留原来的帧路径，借用和资源沿用原来的检查。即使匹配值只在跨暂停的 defer 中读取，也需要保留。其他局部变量和等待结果槽仍按现有布局分配。帧属于编译器私有实现，现有源码可直接重新构建。[分配与降低](../../src/coroutine.h) · [分支返回值与取消清理回归](../../test/codegen/async_match_payload_lifetime.goose)

macOS arm64 基线通过 6,322 项检查。TinyCC JIT 和 Clang 原生在 `-O0`、`-O2` 均得到相同结果。异步流累计值为 15，20,000 层递归返回 20,001，期限取消后 12,001 层清理各执行一次。新增回归用例在正常匹配时打印 41，在取消分支中由 defer 打印此前绑定的 7。文件复制专项覆盖短写、取消与关闭错误。[递归预期输出](../../test/expected/async_recursive_await.out) · [文件复制验收](../../test/filecopy_cli.py)

Rust 1.88 的 MIR 按暂停点分析局部变量的存储需求，并把借用纳入判断。LLVM 20.1.8 的 CoroFrame 分析值的定义和使用之间是否经过暂停点。Tyler Mandry 的实现文章说明了控制流和析构路径怎样影响结果。Sunbit 在已有的分支降低阶段可以直接证明这一类绑定的生存期，无需新增后端依赖或改变执行器。[Rust 1.88 实现](https://github.com/rust-lang/rust/blob/1.88.0/compiler/rustc_mir_transform/src/coroutine.rs) · [LLVM 20.1.8 实现](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/llvm/lib/Transforms/Coroutines/CoroFrame.cpp) · [Tyler Mandry 的程序分析说明](https://tmandry.gitlab.io/blog/posts/optimizing-await-2/)

### 生命周期互斥的子帧与匹配结果 · 2026-12-08

使用 `65adbea4` 的编译器作基线，按文件开头的脚本测量相同输入，两次均用 macOS arm64、Clang 22.1.4、`bit -O0 -g`。下表单位为每个父帧的字节数，子帧的缩小也会传递到内嵌它的父级。

| 程序 / 函数 | 优化前 B | 优化后 B | 复用与隔离的依据 |
| --- | ---: | ---: | --- |
| `async_stream_storage / reuse` | 9,733 | 4,907 | 两次 `stream::next` 顺序执行，复用相同特化的子帧，以及同类型的 `Step` 匹配输入。 |
| `async_frame_slot_reuse / nested` | 3,138 | 2,089 | 两次 `packet` 共用子帧和匹配输入。第一个分支绑定的 11 还要在内层暂停时供外层 defer 读取，第二个分支绑定的 22 有独立存储。 |
| `async_frame_slot_reuse / operands` | 2,106 | 1,570 | 两次 `packet` 共用一个 536 B 子帧。两个调用实参在最后一次恢复时同时存活，各自保留，最终输出 `304`。 |
| `async_frame_slot_reuse / cancel` | 3,154 | 2,105 | 内嵌 `nested` 的帧随之缩小。期限到达时先清理第二个子任务，再由父级读取 11。 |
| `filecopy / copy` | 24,823 | 24,823 | 打开、创建、读取和写入使用四种不同的子帧。读取的 `Data part` 在等待写完时仍然存活，两个文件句柄还需供退出清理使用。 |

父级在每个内嵌等待点最多驱动一个子任务。正常完成后先关闭子帧，再进入下一个等待点。取消则依据已保存的程序计数器，关闭当前占用该槽的子帧。复用按函数特化匹配。对于 `match await` 的输入，派发后跨暂停使用的绑定已按值保存，所以下一个派发可以覆盖同类型的临时输入。一般表达式的临时值、资源结果和分支绑定沿用各自的字段，不与该输入混用。对照方法参考 rustc 1.90 的存储冲突分析及 LLVM 20.1.8 的协程帧合并。本次利用现有降低阶段已知的两种生命周期，无需新增数据流分析或运行时依赖。Rust 的 2026 年未来对象压缩项目状态为已接受的研发目标。[rustc 1.90](https://github.com/rust-lang/rust/blob/1.90.0/compiler/rustc_mir_transform/src/coroutine.rs) · [LLVM 20.1.8](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/llvm/lib/Transforms/Coroutines/CoroFrame.cpp) · [Rust 2026 项目目标](https://goals.rust-lang.org/2026/async-future-memory-optimisation.html) · [生命周期与清理回归](../../test/codegen/async_frame_slot_reuse.goose)

修复后的 macOS arm64 基线通过 6,347 项检查。复审核对了脚本输出的 21 个帧布局，其中 4 个变小，其余 17 个尺寸相同。两份新回归及异步流用例在 arm64 和 Rosetta x86_64 的 TinyCC JIT、原生后端上分别通过 `-O0`、`-O2` 输出比对。另在 arm64 上用 Clang ASan/UBSan 编译并执行两份新回归的独立 C 输出。在两个匹配值都已绑定后触发期限取消，两个版本均依次从 defer 读出 22 和 11。文件复制专项再次覆盖了短写、取消和关闭失败。[格式化回归](../../test/codegen/async_expression_format_order.goose) · [槽复用回归](../../test/codegen/async_frame_slot_reuse.goose) · [文件复制验收](../../test/filecopy_cli.py)
