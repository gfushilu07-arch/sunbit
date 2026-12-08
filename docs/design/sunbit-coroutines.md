# Sunbit 协程、异步 I/O 与结构化并发

完整方案评审稿，2026-12-02，设计起点为 Sunbit 提交 `dc36935f`。手动恢复、带资源的暂停和顺序异步调用链已接入 `bit`，可分别核对 [C1 用例](#c1-工作区原型与对照方法)、[C2 清理规则](#c2-手动协程的资源清理)及 [C3 当前实现](#c3-已接通的异步调用链)。同级任务调度、组退出、子树取消和有界任务槽已接入[任务组](#c3-任务组与取消)。按需异步流已接入[消费与关闭协议](#c3-异步流的实现顺序)。单调计时器、任务组期限以及子任务与定时器的多路等待已接入执行器。有界通道已接入定长值及文件 Reader 的发送、接收与取消清理。第四步的异步文件打开、定位读取、TCP 回环、半关闭和写入取消已经通过[四平台解包验收](https://github.com/gfushilu07-arch/sunbit/actions/runs/47081549373)。第五步从归档内取出两个示例，用空缓存离线重建，再独立运行并核对架构。全部完成条件见[五步验收表](#6-开发顺序和完成条件)。资源类型的创建、移交、借用和消费规则见 [own 设计](sunbit-linear-resources-and-coroutines.md)。既有线程、队列和数据栈的契约见[语言规范](../goose_spec.md)。

## 1. 程序员能用它做什么

一个日志解析器可以逐项交出记录，调用方读够就停。一个网络客户端可以同时发起两个请求、等待结果并给整组操作设期限。异步文件扫描器可以在两次读取之间一直持有一个已打开的文件，消费者提前结束时也能确定文件何时关闭。这三种程序共用编译器生成的无栈协程帧，使用不同的驱动接口。

| 声明 | 如何驱动 | 调用方看到什么 |
| --- | --- | --- |
| `coro fn … yields Y -> R` | 调用者显式 `coro::resume(g)` | `Yield(Y)` 或 `Done(R)`。可进一步声明 `receives X`，与调用者进行类型化的双向交互。 |
| `async fn … -> R` | `await f()` 顺序等待；`g.spawn(f())` 创建同一任务组内可独立运行的子任务 | 成功时取得 R。作用域维护取消与任务失败；领域错误可作为普通的显式结果返回。 |
| `async coro fn … yields Y -> R` | 在异步作用域中按需调用 `await stream::next(s)` | 每次最多交付一个 Yield 或 Done。两次交付之间可等待文件、套接字或计时器。 |

三种调用都是惰性的。实参在调用点按从左到右求值一次并转入帧，函数体首次驱动才开始。`yield` 向消费者交付一个值；`await` 等待被调用操作完成。`await` 即使未实际挂起也是取消检查点。同步函数调用保持原有栈语义。普通代码通过 `task::run(operation)` 建立线程上的根执行器，阻塞至根任务及其后代退出，返回 `Outcome<R>`；禁止在正在运行的同线程执行器上再嵌套 `run`。

### 同步生成器和双向恢复

```text
coro fn count_to(n: i64) yields i64 -> i64 {
    var i = 0;
    while i < n { yield i; i += 1; }
    return i;
}
var c = count_to(2);
// 三次 coro::resume(c) 依次返回 Yield(0)、Yield(1)、Done(2)。
```

双向形式写作 `coro fn counter() yields i64 receives i64 -> i64`。体内 `let delta = yield total;` 交出 total，并在下次恢复时得到 delta。`coro::start(c)` 从入口驱动至第一个 Yield 或 Done；此后用 `coro::resume(c, delta)`。参数类型不对是编译错误，未 start 就发送、重复 start、重入或完成后恢复是带调用位置的运行时错误，优化级别不改变诊断。手动协议不会接收执行器的 I/O 唤醒事件。例如，下面的计数器首次交付 0；发送 3 后交付 3，再发送 0 即返回 Done(3)。

```text
coro fn counter() yields i64 receives i64 -> i64 {
    var total = 0;
    loop {
        let delta = yield total;
        if delta == 0 { return total; }
        total += delta;
    }
}
```

手动协议有两个可以写入函数签名的结果类型。声明 `-> R` 时使用 `coro::Step<Y, R>`，两个分支分别提供 `Yield { value: Y }` 和 `Done { value: R }`。完成时没有返回值则使用 `coro::Iteration<Y>`，其中 `Done` 没有载荷。来自不同函数的相同结果类型可以交给同一个消费者。

### 父子任务与嵌套等待

```text
async fn delayed_value(n: i64, ms: i64) -> i64 {
    await time::sleep_ms(ms);
    return n;
}

async fn sum() -> i64 {
    async scope g {
        let a = g.spawn(delayed_value(20, 10));
        let b = g.spawn(delayed_value(22, 5));
        let x = await task::join(take a);
        let y = await task::join(take b);
        return x + y;
    }
}

let outcome = task::run(sum());      // 成功为 Completed(42)
```

`await f()` 把一个子操作接到当前任务，子操作挂起时还原到执行器，完成后父调用从该 await 返回。`spawn` 将一个尚未启动的操作转交给最近的指定组并入就绪队列；子函数体不会在 spawn 内重入调用者。新建操作若命名保存，由一次 `await take op`、`g.spawn(take op)` 或 `task::discard(take op)` 消费；最后一种只适用于冷操作。调用表达式产生的临时值可直接交付。组已关闭或达到配置的任务上限时，spawn 做冷态清理，再以任务级错误报告 Closed 或 Capacity。

### 异步流和资源

```text
async coro fn block_sizes() yields i64 -> i64 {
    let opened = await io::open_reader("input.ndjson");
    match take opened {
        OpenError code => task::fail(code),
        Opened r => {
            defer file::close(take r);
            var offset: i64 = 0;
            loop {
                let part = await io::read_at(r, offset, 4096);
                match part {
                    Data b => { offset += b.len; yield b.len; },
                    Eof => { return offset; },
                    ReadError e => task::fail(e.code),
                }
            }
        },
    }
}

async fn first_block() -> i64 {
    async scope g {
        let s = g.stream(block_sizes());
        match await stream::next(s) {
            Yield item => { return item.value; },
            Done end => { return end.value; },
        }
    }
}
```

示例中 `Data` 携带有上限的定长块及有效长度，`read_at` 的 4096 是该重载的容量，返回值不借用 OS 缓冲区。正式库亦可另提供转移拥有型缓冲区的重载。消费者拿到第一项就 return；组退出时关闭流、运行已登记的 close、等待宿主资源收尾，然后交付返回值。手动提前关闭写作 `await stream::close(take s)`。流的消费句柄限定在创建它的任务及所在组内，同一流只准有一个进行中的 next；下一次 next 才允许生产者继续，连续生产没有隐式无界缓冲。Done 的最终值只交付一次。

## 2. 任务树、结果与取消

**作用域。** 每个根、子组、子任务和流都有唯一的父级。同一线程可以交错推进多项任务。组持有任务本体，返回的 join 句柄只代表领取结果的权利，只能领取一次且不能逃出组。组正常走到末尾时等待所有子任务；提前 return、break 或错误离开时请求取消尚未结束的子任务，然后等全部退出。结束消费的流在组出口一律关闭，否则生产者可能永远等待下一次 next。组先停止接收任务、关闭流并按出口策略处理子任务，待它们和在途请求都退出，再运行父级即将离开部分的清理和交付结果。对任务组有依赖的资源必须覆盖整个组的词法作用域。

**结果。** `task::run` 的终态是 `Completed(value)`、`Failed(error)`、`Cancelled(reason)`。普通返回的错误枚举也是 value，交给调用者匹配。`task::fail(error)` 是任务级失败，会沿嵌套 await 或 join 退出当前路径，通知所属组，取消同组兄弟；组体在下个检查点或组出口观察失败。组记录独立的子失败，按创建序号报告，保留来源位置；因兄弟失败而取消的子任务不重复计为失败。已提交的失败优先于同组取消；根进程致命错误仍依照现有终止规则。组对等待者发布终态前先完成该任务的清理；用户主动 exit 或进程被强制终止沿用现有进程退出语义。普通结果可由组回收。尚未领取的拥有型结果必须具有已验证的放弃操作，组在退出时负责消费，否则拒绝该类型用于 spawn。

**谁能取消。** `g.cancel()` 非阻塞地请求整棵子树停止，可重复调用。`task::request_cancel(h)` 可借用句柄向单一子任务发请求，join 权利保留。`await task::join(take h)` 取得成功值或传播该任务的终态。若业务希望分别处理每个任务的失败，可在子任务里把该失败编码为普通结果。手动同步生成器由调用者 `coro::close(take c)` 驱动清理，不经过任务队列。

| 请求取消时的位置 | 必须观察到的行为 |
| --- | --- |
| 尚未启动 | 跳过函数体，消费已转入帧的实参并通知等待者。函数体内部尚未登记的 defer 不运行。 |
| 正在运行 | 在下一个 await、异步流的 yield、显式 `await task::checkpoint()` 或任务组出口观察取消。不会从任意指令切走；无检查点的长计算会延迟超时和退出。 |
| 等 I/O、计时器或子调用 | 阻止再次调度业务代码，解除可撤销等待，必要时等待操作系统确认在途操作结束；从最内层子调用开始清理。已经提交的外部副作用按 I/O 契约处理。 |
| 已完成或正在清理 | 完成结果只发布一次。稍后到达的取消请求不改变终态；已开始的清理持续至宿主确认结束，重复通知不能再执行 defer 或再次交付结果。 |

**期限与多路等待。** `async scope g until deadline { … }` 使用单调时钟的绝对期限，继承父期限并取较早者。到期请求取消，原因是 Deadline；返回给调用者前仍须等待清理完成。`await task::select(a, b, …)` 只接受库认证的可撤销“等待就绪”票据，如定时器、通道可读和子任务已结束，返回胜者序号。登记同轮多个就绪票据时从轮转起点选择，提交胜者后注销全部败者；领取消息或 join 结果另作一次操作。通道可读只是提示，若另一消费者已先领走消息，胜者须重新尝试或等待；join 的一次性领取权仍属于原句柄。消费式读取、多字节写入不可直接放进 select。需要并发执行多个有副作用的任务时，分别 spawn，再 select 完成票据；解除票据不会取消对应的任务。

计时器提交 `c51a4272` 在 macOS arm64 的整库回归通过 6,139 项。整组 deadline 到期、已取消子任务的槽复用以及真实计时器对单调时钟的等待均有回归。ASan 与 UBSan 下，两份计时程序各执行十二次；包含流的 Reader 用例记录三次成功打开和三次关闭。

### 多路等待与结果领取

`time::ready_at(instant)` 观察定时器到期，`task::finished(h)` 借用 join 句柄观察子任务终结。`await task::select(a, b, …)` 返回从 0 开始的胜者序号，也可接收一整个定长票据数组。选择过程中不读取消息或领取任务结果。每个任务保存独立的轮转起点：同轮三项都已就绪时，连续选择依次返回 0、1、2。定时器获胜时，仍在运行的子任务照常推进，之后可以 join。

每次等待把观测项登记在等待者的槽中，该槽至多占用一个计时器位置。任务终结或最早的定时器到期时检查已登记的选项，选中一项后撤销登记并归还暂存空间。请求取消或所属作用域退出时也撤销登记。观察子任务的票据保存根执行器身份及任务的槽代次；已领取或跨根的票据报告 `task::CLOSED`。可撤销的就绪通知与不可重做的 I/O 提交之间的边界参考 Tokio 1.48.0 对 select 取消安全性的说明。[Tokio select](https://github.com/tokio-rs/tokio/blob/tokio-1.48.0/tokio/src/macros/select.rs) · [定时器先到、随后领取子任务](../../test/codegen/async_select.goose)

提交 `6572a01a` 在 macOS arm64 通过 6,151 项整库检查。两个根执行器同时存活时，另一线程提交观察票据收到 `task::CLOSED`，原线程仍然领取到 42。嵌套票据无法通过默认值和字节反序列化构造。两个多路等待程序分别经 TinyCC 与原生 Clang 在 `-O0`、`-O2` 验证，原生跨线程程序另在 ASan 与 UBSan 下重复执行。[跨线程用例](../../test/threads/async_observer_domain.goose) · [拒绝构造的用例](../../test/errors_tc/async_select_use.goose)

### 计时与期限

计时接口使用 `await time::sleep_ms(delay)` 和 `async scope g until time::after_ms(delay) { … }`。期限表达式在入组时求值一次，得到执行器单调时钟上的绝对时刻。零延迟 sleep 也是一次让出执行权的机会。若入组时期限已到，应在第一条用户语句之前观察取消，调用方在该出口仍持有的资源需要有清理。嵌套组取父子期限中较早者；子组期限不得延长父组。根结果保留 Deadline 原因，已经提交的任务失败沿用上面的优先级。

测试入口使用 `task::run_virtual(op, max_children)`，与普通执行器共用任务槽、就绪队列和清理代码。虚拟时间从零开始，有就绪任务时保持不动；全部任务都在等待时，推进到最近的已登记时刻。同一时刻先处理到期的组，再按登记顺序唤醒到时的 sleep。真实执行器使用单调时钟，持续有就绪任务时也要在调度边界检查到期事件。

| 场景 | 可观察结果 |
| --- | --- |
| 两个子任务分别休眠 10 ms、5 ms | 两者先运行到暂停；5 ms 的先恢复，10 ms 的后恢复。虚拟测试无需等待墙钟。 |
| 组期限 5 ms，子任务也在 5 ms 到时 | 本轮先观察期限，子任务从暂停处清理，sleep 后的打印执行零次。 |
| 外组 5 ms，内组 20 ms | 整棵活动子树在 5 ms 后按后代优先清理，根保留 Deadline。 |
| 子任务在计时到期前关闭并复用任务槽 | 旧计时通知核对代次，新任务只由自己的等待条件唤醒。 |

Trio 0.30.0 的 MockClock 在执行器空闲时推进到下一次超时。Tokio 1.48.0 的暂停时钟也支持在空闲时推进。Sunbit 使用相同的空闲条件重放上述顺序。libuv 1.51.0 的定时器按事件循环维护的单调时间运行，C4 接平台事件后仍需按语言规定裁定同轮唤醒的先后。[Trio MockClock](https://github.com/python-trio/trio/blob/v0.30.0/src/trio/_core/_mock_clock.py) · [Tokio 暂停时钟](https://github.com/tokio-rs/tokio/blob/tokio-1.48.0/tokio/src/time/clock.rs) · [libuv 定时器](https://raw.githubusercontent.com/libuv/libuv/v1.51.0/docs/src/timer.rst)

当前计时器直接登记在任务或组的槽内，双向链表按到期时刻排列。取消、完成或复用槽时先移除相应登记，同一时刻到期的任务按登记顺序进入就绪队列。期限计算可以显式 await，计算完成后再建立作用域。时长为负按零延迟处理，超出可表示范围时饱和到最大的 i64 纳秒时刻。真实时钟在有任务就绪时也检查期限，全部任务休眠时使用现有宿主单调时钟和睡眠接口。C4 引入宿主 I/O 后，最近到期时刻还需用于限制事件循环的阻塞时间。[可执行的时钟与期限用例](../../test/codegen/async_clock.goose) · [流取消与文件归还](../../test/codegen/async_deadline_cleanup.goose)

## 3. 帧、借用与清理

编译器为每个特化函数生成 C 帧，记录程序位置、跨暂停活跃值、已生效的清理、当前子操作及结果槽。概念状态为“冷 → 可运行 → 运行中 → 等待事件或等待消费者 → 可运行”，另设“清理中 → 终态”。只有所属执行器或手动生成器的唯一驱动者能推进帧。固定值结果放入调用者预留的结果槽。若 Y、X 或 R 转移一个 owner，使用显式 take，将其一次移入有放弃操作的交付槽；退出或取消时，尚未交付的槽由生产侧清理，已领取的槽由消费侧负责。可逃逸的结果不能指向被回收的帧。任务帧在稳定槽中构造；移动冷操作和转交句柄只移动对槽的唯一支配权。直接 await 的已知子帧可内嵌，在会递归等待的调用环上用独立的有界帧池和恢复队列，避免递归 C 调用或无限大的 C 结构体；超出配置限额是可报告的容量错误。每次从恢复函数返回都恢复本次调用的数据栈顶。

| 暂停点上的值 | 静态或运行时义务 |
| --- | --- |
| 整数、定长数组、无借用记录 | 按活跃性提升到帧。挂起时不得有仍在词法作用域内的非固定数据栈局部或待完成的非固定临时值。解析分片应在独立块完成，或移入有明确所有者的外部存储。 |
| 引用与切片 | 允许只读静态数据。指向当前调用栈、帧内字段或可能重分配的池的普通借用一律不能跨暂停。任务之间通过复制可传值或移交受支持的 owner 通信。同步函数在两次暂停间仍可照常短借用。 |
| 文件、套接字等 owner | 挂起前必须已转移，或有类型检查器识别的消费式 defer 负责它。`defer close(take r)` 登记后可交给受信 I/O 操作临时使用，禁止再次移动或关闭。借用 r 的 I/O 操作必须直接 await，禁止先保存冷操作或交给另一个任务。提交时验证独占使用权，以内部记录跟踪宿主使用；归还后才可执行 close。 |
| 尚未启动的拥有型参数 | 惰性构造时注册该类型已验证的冷态清理，例为 Reader 的 close；类型缺少该操作则拒绝该形参。首次进入函数体时将义务交给形参，至下一个检查点须显式登记或消费。若入队失败，库消费传入的冷操作并做同样清理。 |
| 暂停中的 defer | 仅运行控制流实际登记过且仍在作用域内的项，内层优先、同层后进先出、恰一次。条件与循环路径可能不同，只有静态可证明时才能仅凭暂停标签恢复，否则记录活跃位及必要的顺序。defer 体自身禁止 await、yield 和越出清理的非局部返回。 |

手动生成器凡可能保存 owner 或待执行的 defer，其类型承担线性义务。调用者可在构造后写 `defer coro::close(take c);`，之后照常短借用 c 恢复。即使已取得 Done，该 close 仍消费句柄并归还帧槽，已执行的用户清理不会重跑。纯值生成器可直接结束作用域。手动生成器只接纳可同步收尾的资源；需要等待后端回调的清理必须放进任务或异步流。异步任务与流的帧始终由根、父调用或组持有，从而可以等待 OS 完成；用户的同步 defer 只登记逻辑关闭，必须等宿主关闭回调的对象由执行器托管到最后。跨帧的 `return … from` 仅在同一同步调用段内沿用现行规则，企图越过 await、yield 或任务组的跳转静态拒绝。[既有 defer 规则](../goose_spec.md#66-defer) · [所有权方案 B](ownership.md#53-design-b-own-frames-and-cancel)

## 4. 编译器、执行器与宿主 I/O

### C2 的手动帧关闭分派

对每个可能保存 Reader 或延迟清理的特化，构造器要在把帧交给调用方之前确定它的线性类型。即使调用方从未恢复这个帧，也要检查其关闭义务。构造器、恢复函数和关闭函数共享同一份暂停点表。每个表项记录恢复入口及该点已登记的清理序列。两条路径可以恢复到同一个语句却持有不同清理，此时需要不同的暂停标签，或额外的登记状态。C 后端只能在恢复入口与清理状态都相同的情况下合并标签。[当前冷构造与状态合并](../../src/coroutine.h) · [同步 Reader 原型](sunbit-linear-resources-and-coroutines.md#r1-同步文件原型)

| 调用 `coro::close(take frame)` 时 | 生成的代码应做什么 | 验收观察点 |
| --- | --- | --- |
| 刚构造，函数体一次也没进入 | 逆序归还已转入的拥有型实参。 | 构造时的实参副作用各一次，函数体打印零行，每个 Reader 关闭一次。 |
| 暂停在某次 yield | 先记为正在清理，再按该暂停点的登记记录逆序清理，最后归还帧。 | 在每一个暂停点提前退出。同一循环执行多轮，逐轮检查关闭顺序和次数。 |
| 用户已取得 Done | 归还帧。正常完成路径已经执行过该路径上的用户清理。 | 取得 Done 前后分别读取计数，消费帧后计数相同。 |
| 正在执行或清理期间发生重入 | 在驱动调用处报告非法状态。 | 清理函数间接再次驱动原帧时，错误定位到内层调用，清理不会重复进入。 |

异步阶段沿用这份清理记录。在途的文件或网络请求由执行器另外持有。父组请求取消时，执行器先等宿主归还请求和缓冲区，再进入同一个清理入口。这样既可用纯内存事件确定性地测试取消，也可以用真实文件核对句柄何时归还。[libuv 请求取消契约](https://docs.libuv.org/en/v1.x/request.html)

### 各层实现职责

| 层 | 负责什么 | 与现有实现的衔接 |
| --- | --- | --- |
| 前端与类型检查 | 识别三类声明以及 await、yield、作用域和结果类型；分别检查控制效果、资源流、借用根和暂停点。普通高阶函数不能隐藏暂停，接受异步操作的函数须以类型显式表达。 | 从 AST 到已特化函数逐个检查，复用分支/循环流状态以及现有递归调用的临时值检查。诊断同时标出暂停、值来源及未登记清理的位置。[流状态](../../src/typecheck.h) · [调用与临时值](../../src/typecheck_calls.h) |
| C 后端 | 对每种帧生成恢复、完成和清理分派，代码间继续使用具体类型。就绪队列使用编译器分配的任务种类和槽号进行分派。 | 沿用数据栈标记、返回值放置和 defer 生成逻辑，保留源位置供 JIT 与原生诊断；帧布局为编译器私有实现。[数据栈](../../src/codegen_stacks.h) · [清理生成](../../src/codegen_frames.h) |
| 标准库与执行器 | 每个运行线程一个执行器，持有 FIFO 就绪队列、单调时钟、定时器、任务树和待完成请求表。每轮限定恢复批次，穿插处理 I/O，长期计算由显式 checkpoint 让出。 | 使用定额帧和请求槽；满载时异步等待容量或返回接口声明的容量错误。既有 `thread_fn` 的可变数据隔离不变。跨线程只通过满足 §11.2 的扁平消息传递；帧、join 句柄和宿主借用均绑定原执行器。[现有线程运行时](../../src/runtime/runtime_threads.h) |
| 平台适配 | 建议生产基线用 libuv 的 C 接口；libuv 处理 Linux epoll、macOS kqueue、Windows IOCP 的套接字差异。普通文件可在线程池执行，Sunbit 在提交前限制在途数量。计时器和 I/O 另有虚拟时钟及可注入事件的测试后端。 | 手动同步协程无需事件后端。平台后端通过窄 C 接口交付稳定事件与请求 ID。异步工具链发行时打包匹配的本机库，安装后离线核验；测试 TinyCC 的符号装载、原生链接以及 Windows 关闭回调。 |

**防止漏唤醒和重复恢复。** 等待用 `(执行器, 槽号, 代数, 本次等待序号)` 标识。在所属循环中登记等待、复查就绪条件再挂起；已到的完成事件直接消费。跨线程通知只投送消息并唤醒循环，永远不直接调用用户帧。就绪位只允许同次等待入队一次；旧序号的事件不能命中新等待。槽重用须等待所有可能引用旧内存的宿主请求收尾，代数回绕前退役该槽。关闭执行器时先停止新提交，请求取消并排空完成及关闭回调，最后释放池。

**I/O 的提交边界。** `io::read_at` 使用显式偏移和稳定的请求缓冲区，成功后把结果交给 Sunbit。就绪通知后重试读取，遇到 WouldBlock 再登记。按完成通知工作的后端持有请求、句柄和缓冲区直至最终回调。尚未提交时可以取消并确认进度为零。已提交的写按下表交付成功字节数或带进度信息的错误，在后续检查点传播挂起的取消。宿主无法撤销的后台文件请求允许延迟组退出。需要报告刷盘失败时由用户显式 await。[libuv 1.51.0 请求契约](https://github.com/libuv/libuv/blob/v1.51.0/docs/src/request.rst) · [Windows CancelIoEx](https://learn.microsoft.com/en-us/windows/win32/api/ioapiset/nf-ioapiset-cancelioex)

**通道与背压。** 同一执行器上的 `channel::bounded<T>(capacity)` 返回发送和接收端，capacity 必须是正数。队满时发送方等待，队空时接收方等待；最后一个发送端关闭后，接收方读完队列再得到 Closed；接收端关闭会唤醒等待的发送方并归还未提交的值。发送或接收只有在所属循环提交时才改变队列；取消与提交按循环接受事件的顺序裁决。拥有型消息需要已登记的清理操作，以处理关闭时未领取的值。当前注册的资源消息是文件 Reader。跨线程通信继续使用现有类型化队列，异步包装须有就绪通知或受限桥接线程，不能在循环线程直接调用阻塞的 qget。

### C3 递归等待与多项失败

**递归等待。** 每个特化的异步函数作为一个调用图节点，直接 await 形成有向边。无环边继续内嵌子帧。同一调用环上的 await 使用执行器分配的激活记录。每条记录带根内单调递增的身份、调用者链接、类型化的恢复及清理回调和可复用的值存储。执行器用循环推进或弹出这些帧，整条递归链共享一个任务身份。取消时从最内层迭代清理到父层。调用帧的容量独立于 `max_children`，耗尽时应交还本次已转入的实参并报告 `task::CAPACITY`。验收使用直接递归、两个函数互相等待、深层取消和容量耗尽，同时核对 C 调用栈、Reader 关闭顺序及最终槽数。Rust 的异步指南解释了递归等待为何需要间接存储，Sunbit 把间接分配放在编译器和执行器内。[Rust 异步递归](https://rust-lang.github.io/async-book/07_workarounds/04_recursion.html)

递归边的实现分三处落地。类型检查以特化函数为单位记录形成环的 await 边，并在类型推断需要返回类型时使用显式 `-> R`。前端也要识别 `let op = f(...); return await take op;` 产生的冷帧。C 后端在递归边把被调帧交给独立存储，父帧只保存恢复位置。执行器让这一整条链共用同一个任务、任务组和取消原因。就绪队列每次驱动最内层的帧，完成后把结果放入调用者的结果槽，再次入队，逐层返回时也遵守队列公平性。递归中的 `task::fail` 继续向同一个逻辑任务记一条失败记录。

拥有型参数在冷构造时转入帧。若调用者将一个命名的冷操作交给 `task::discard`，须按冷态规则关闭其中的 Reader。达到调用帧上限时，同样先处置本次调用已移交的实参，再以 `task::CAPACITY` 结束。已开始的帧按最深层到根的顺序执行各自登记的清理；子帧若打开了任务组，先排空该组。源码验收应覆盖在 `max_children = 0` 下完成两万层直接与相互等待、源级命名冷帧的消费、深层超时、多个文件的逆序归还，以及运行后帧数归零。当前 `bit` 已可驱动两万层直接及相互等待。一个限时任务在 12,000 层递归后挂起，取消时执行了 12,001 次已登记的清理。无环 await 及既有同步生成器继续使用已有帧布局。[现有 await 类型检查](../../src/typecheck_nodes.h) · [帧及恢复点生成](../../src/coroutine.h)

macOS arm64 的原生验证使用 256 KiB 的线程栈，分别以 Clang `-O0`、`-O2` 关闭内联执行深递归和取消用例。另以地址和未定义行为消毒器执行同样的程序。持有文件的调用链覆盖正常返回、额度耗尽、期限取消和显式失败。CRT 插桩观察到 16 次打开、16 次关闭，每条链均先关闭最深层的文件。额度耗尽时还会关闭已创建、尚未首次轮询的实参。[递归程序](../../test/codegen/async_recursive_await.goose) · [文件与失败来源](../../test/codegen/async_recursive_reader.goose) · [执行器的逐帧推进与关闭](../../src/runtime/runtime_task_calls.h)

**多项失败。** `task::run_report(operation, max_children, virtual_time)` 返回普通根结果和一份可独立保存的失败清单。后两个参数可省略。根任务的创建序号为 0，spawn 和登记流按创建时刻依次编号。每条记录提供任务序号、错误码、创建点、最后一次交给执行器的等待位置、首次失败位置。尚未交出过等待时，等待位置是空文件名和第 0 行。根执行器只给真实发生的错误记一条，直接 await 和父组转发沿用源任务的记录。失败触发的兄弟取消按既有取消语义清理。调用方用 `for f in failures` 遍历，按创建顺序读取，同时可以从普通 `Outcome` 判断哪个错误最先传到根。Python 已实施的 PEP 654 保留并发任务各自的错误；Sunbit 以可遍历的值交付。[PEP 654](https://peps.python.org/pep-0654/) · [失败来源与顺序用例](../../test/codegen/async_failure_report.goose)

只有 `run_report` 为子任务分配报告记录。执行器按创建顺序串起这些记录，成功任务释放槽时解除登记。失败任务的源码信息保留到根作用域清理完毕，随后复制到 Sunbit 的结果存储。记录分配与启动子任务共用容量错误路径。用例在同一调度轮关闭两个被观察的端点，再交换关闭事件对应的观察者，两次必须读到相同顺序的两个失败。三层直接 await 的叶子失败只产生一条，另一个根执行完毕后仍能读取前一份报告。[C 执行器](../../src/runtime/runtime_tasks.h) · [不同错误码和槽释放检查](../../test/runtime/runtime_task_slots.c)

### C3 通道端点与取消的交付边界

固定大小、无借用与所有权的消息可以直接使用 `let tx, rx = channel::bounded<i64>(1);`。两个返回值分别为 `own channel::Sender<i64>`、`own channel::Receiver<i64>`，各自只有一个关闭义务。向子任务传端点写作 `g.spawn(produce(take tx))`，生产者入口可写 `defer channel::close(take tx);`。发送端和接收端均可显式 `channel::clone` 创建另一个端点，每个克隆单独计数。创建失败时执行器报告 `task::CAPACITY`，两个端点须同时发布或同时回收。跨执行器的使用由类型检查及运行时的根身份校验约束。

`await channel::send(tx, value)` 完成时返回 `Sent` 或 `Closed { value }`。`await channel::recv(rx)` 返回 `Item { value }` 或 `Closed`。两个操作只在直接 await 期间借用端点，在运行时保存独立登记。`channel::readable(rx)` 生成给 `task::select` 的就绪票据，队列有值或发送侧已经关闭时即就绪。多个接收者都可能观察到同一次就绪，实际领取由 recv 决定。

| 事件 | 队列、调用方和清理应有的结果 |
| --- | --- |
| 满队列又有发送者 | 环形队列保持容量上限。尚未提交的值保存在发送操作中。接收腾出空间后按登记先后处理等待的发送者。 |
| 关闭最后一个发送端 | 已入队的值仍可按 FIFO 领取，读完后返回 Closed。关闭某个克隆只影响该端点。 |
| 关闭最后一个接收端 | 逐项放弃已入队的值。唤醒等待的发送者，仍在运行的调用者从 Closed 取回尚未提交的值。 |
| 等待中的发送任务被取消 | 执行器先撤销登记。提交前由发送帧清理该值；已经提交时由接收者或队列清理。被取消的业务代码不会再次收到同一个值。 |
| 与计时器竞争、槽复用或跨线程误用 | 败者只撤销观察，队列数据保留。旧票据与外部执行器票据报告 `task::CLOSED`。 |

**将打开的文件送给另一个任务。** 用 `channel::bounded<own file::Reader>(1)` 创建通道。发送写作 `match await channel::send(tx, take reader)`。在 `Sent` 分支，该句柄已归通道或消费者所有；在 `Closed returned` 分支，`returned` 是仍然打开的 Reader，调用方要关闭或移交它。接收写作 `match await channel::recv(rx) { Item input => { … }, Closed => {} }`，其中 `input` 直接绑定为 `own file::Reader`。也可先存结果，随后用 `match take result` 消费。含 owner 的分支必须按值绑定，并在下一次暂停前完成匹配。编译器检查各分支上的关闭或转交义务。[可执行示例](../../test/codegen/async_channel_reader.goose) · [被拒绝的写法](../../test/errors_tc/async_channel_reader.goose)

发送进入执行器后，未提交的句柄由等待记录持有。入队时把关闭义务交给环形队列，出队时再移交给接收记录；调用方通过取消检查后才把句柄移入自己的结果。接收任务恰在出队和恢复之间被取消时，由执行器关闭已出队的句柄。最后一个接收端关闭时，按 FIFO 清空队列，仍在等待的发送者可取回各自的未提交句柄。Tokio 1.52.3 的接收端释放逻辑也逐项清空消息，并执行载荷的析构。Sunbit 的关闭动作来自标准库登记的资源类型。核验同时统计真实 CRT 的打开与关闭次数，并比对顺序。[Tokio 接收端释放实现](https://github.com/tokio-rs/tokio/blob/tokio-1.52.3/tokio/src/sync/mpsc/chan.rs) · [运行时边界测试](../../test/runtime/runtime_task_slots.c) · [文件计数验收](../../test/runtime_io.py)

**所有任务都在等待时。** 当就绪队列为空，执行器先检查能独立产生事件的来源。目前是定时器，C4 接入后还包括已提交的文件请求、套接字及关闭回调。如果这些来源全部为空，而根任务仍在等待，恢复根任务并交付 `task::STALLED`（−3）。退出原有词法作用域时先清理后代，再归还父帧的资源。单独一个等待者不足以判断停滞。Go 1.26.4 的运行时也在判断所有 goroutine 已经阻塞之前检查定时器。Sunbit 判断的是当前线程上的任务树，调用方可检查结果并启动另一棵任务树。[Go 调度器 checkdead](https://github.com/golang/go/blob/go1.26.4/src/runtime/proc.go#L6367-L6468) · [等待与清理用例](../../test/codegen/async_channel_stalled.goose)

下面是端点接口的验收程序。容量为 1，生产者在第二次发送时可能暂停。生产者返回时关闭发送端，消费者只在两个值都读完后收到 Closed，结果应为 `Completed { 42 }`。

```text
async fn produce(tx: own channel::Sender<i64>) {
    defer channel::close(take tx);
    match await channel::send(tx, 20) { Sent => {}, Closed => { return; } }
    match await channel::send(tx, 22) { Sent => {}, Closed => { return; } }
}

async fn total() -> i64 {
    async scope g {
        let tx, rx = channel::bounded<i64>(1);
        defer channel::close(take rx);
        g.spawn(produce(take tx));
        var sum: i64 = 0;
        loop {
            match await channel::recv(rx) {
                Item item => { sum += item.value; },
                Closed => { return sum; },
            }
        }
    }
}
```

Reader 已通过相同的端点接口交付。环形队列跨过末尾后关闭最后一个接收端，运行时按进入顺序关闭剩余的两个真实 Reader。扩展到其他资源时，每个类型还需要登记冷态及未领取时的清理入口。[环形队列和文件句柄顺序](../../test/runtime/runtime_task_slots.c)

运行时以正容量、消息大小和布局建立环形缓冲区，并检查分配大小溢出。发送和接收各用 FIFO 等待队列，登记包含所属根、端点代次和等待任务。提交、取消和关闭都在所属执行器裁决。拥有型消息的验收分别在提交前、入队后、出队尚未领取时触发取消，并逐个核对 Reader 的打开与关闭序号。Sunbit 集成用例在原生 Clang 的两种优化级别均观察到八次打开、八次关闭，包含一次测试输入写入。

Trio 0.30.0 的内存通道分别计算两个方向的克隆，并记录阻塞的发送者及接收者。Tokio 1.48.0 的有界 MPSC 区分等待容量与提交值，单一接收者属于该库的接口约束。Sunbit 采用单执行器提交和显式的双端克隆，沿用现有 C 运行时与分代票据。编译器须先支持将同一个调用的两个返回值分别保留到暂停之后，再接入端点的移动、冷态清理与关闭。[Trio 通道实现](https://github.com/python-trio/trio/blob/v0.30.0/src/trio/_channel.py) · [Tokio 有界发送及容量预留](https://github.com/tokio-rs/tokio/blob/tokio-1.48.0/tokio/src/sync/mpsc/bounded.rs)

协程中的多结果绑定现已接通。`let a, b = pair()` 调用一次，将两项分别存入帧；显式写出多个初始化表达式时从左到右求值。测试在两次 yield 之间用同名局部绑定，并让第二个初始化表达式在 await 后读取第一个值，最终取得 42。成对返回的切片仍受暂停借用检查约束。[多返回值的编译与运行](../../test/codegen/coroutine_multiple_results.goose) · [跨暂停借用诊断](../../test/errors_tc/coroutine_multiple_results_borrow.goose)

固定消息已通过 `bit` 驱动的通道和任务运行时。容量 1 时三个等待的发送者按登记次序交付 10、20、12。最后一个接收端在 3 ms 关闭，第二次发送返回仍由调用者持有的 22；取消正在等待空间的发送者则只留下原先已入队的 20。计时器先于可读通知获胜时没有取走消息，后续 select 仍能在 4 ms 观察到该消息。每个方向独立维护 FIFO，取消持有等待登记的任务时摘除该节点，表中两个端点都释放后归还环形缓冲区。运行时与宿主线程队列各有独立语义。[容量、关闭及取消](../../test/codegen/async_channel.goose) · [克隆、公平唤醒与观察](../../test/codegen/async_channel_fairness.goose) · [大消息的独立存储](../../test/codegen/async_channel_storage.goose)

### C4 已接通的文件定位读取

`await io::read_at(r, offset, max)` 在持有 Reader 的任务上直接等待。offset 以字节计，max 默认为 4096，允许 1 到 4096。成功时 `Data` 带有定长字节数组和有效长度。遇到文件末尾为 `Eof`，无效范围或宿主读取失败为 `ReadError`。等待期间须保留 Reader 并登记清理。程序可在定位读取后继续从原来的顺序位置调用 `file::read_into`。把这个借用操作存入变量或交给另一个任务时，编译器在调用处报错。[标准库](../../stdlib/io.goose) · [源程序及额度、期限用例](../../test/async_io/positioned_read.goose)

每个有真实 I/O 的根执行器延迟建立一个 libuv 循环。每个请求拥有独立的 4096 字节存储，运行完回调才可回收。在途请求的上限由 `task::run(op, max_children, max_frames, max_io)` 的最后一个参数配置，默认 64。超额提交沿任务失败路径报告 `task::CAPACITY`。唤醒由所属线程在调度轮之间交付，票据包含根身份、任务代次和本次请求序号。取消已经提交的读取时，宿主确认完成后才允许语言侧清理 Reader。真实定时器约束底层轮询的最长阻塞时间。[任务端](../../src/runtime/runtime_task_io.h) · [宿主端](../../src/async_io_uv.c) · [可控的取消与重复通知](../../test/runtime/runtime_task_io.c)

构建使用通过签名验证的 libuv 1.53.0 上游源码压缩包。JIT 由编译器提供同版实现，`bit build` 给实际用到该后端的程序静态链接安装包中的归档。macOS arm64 已核对文件末尾、非零偏移、保留原有读取位置、额度耗尽和已提交读取的期限取消。其他目标及网络行为按本节后面的验收表核对。[上游发行来源及校验和](../../third_party/libuv/README.md) · [libuv 文件接口](https://github.com/libuv/libuv/blob/v1.53.0/docs/src/fs.rst) · [取消与最终回调](https://github.com/libuv/libuv/blob/v1.53.0/docs/src/request.rst)

**取得打开的文件。** `let result = await io::open_reader(path)` 后可用 `match take result` 接收拥有型 Reader 或正的打开错误码，也可直接 `match await io::open_reader(path)`。路径在构造时复制，上限与同步文件库一致，为 4095 字节。任务须直接 await 此接口来领取拥有型结果。主机可能在取消已经生效后仍成功打开文件，此时执行器接收文件描述符，待确认后关闭未领取的 Reader。按偏移读取沿用同一个句柄。业务代码领取成功并从匹配分支退出时，原有的移交与登记关闭规则生效。[异步打开及消费](../../test/async_io/open_reader.goose) · [源码示例 filescan](../../examples/filescan/main.goose)

`filescan [--first] FILE` 以 4096 字节为一块向标准输出写原始字节。消费者选 `--first` 时在第一个块后返回，组出口关闭生产者。独立目录测试比较空文件、边界大小、带零字节的多块输入及中文文件名。macOS arm64 的 Clang -O0、-O2 在 ASan 与 UBSan 下分别观测到整文件和首块模式各取得一个 Reader、关闭一次。可控驱动分别在提交后、通知已经排队后取消打开任务，三次成功打开中一份由调用者关闭，两份由运行时在取消后关闭。[CLI 验收](../../test/filescan_cli.py) · [宿主生命周期](../../test/runtime/runtime_task_io.c)

### C4 的 TCP 接口

网络地址是包含地址族、地址和端口的定长值。监听套接字与已连接套接字分别有名义类型 `own net::Listener` 和 `own net::Socket`。二者在所属执行器使用，沿用 Reader 的移交与登记关闭规则。下列调用已接入 `bit` 的 JIT 和原生构建。

| 调用 | 应用观察到的结果 |
| --- | --- |
| `await net::listen(addr, backlog)`、`net::local_addr(listener)` | 成功分支交付监听句柄。端口填 0 时由系统选择，随后可取实际地址启动客户端。 |
| `await net::accept(listener)`、`await net::connect(addr)` | 成功分支交付一条连接。失败或取消时，完成回调和关闭回调由执行器收尾。已经建立且尚未交给业务的连接也须关闭。 |
| `await net::read_some(socket, 4096)` | 依次可能得到带实际长度的 Data、Eof 或 ReadError。非空请求的宿主零字节就绪通知继续等待。读到对端半关闭才交付 Eof。 |
| `await net::write_some(socket, block)` | 成功交付本次提交给本地传输层的字节数，部分成功时下次从该偏移继续。错误包含错误码和进度 `Known(n)` 或 `Unknown`。连接错误后的重试由应用协议判定，库不会重放字节。 |
| `await net::shutdown_write(socket)`、`defer net::close(take socket);` | 半关闭等待先前提交的写完成，随后仍能读对端响应。消费式 close 将逻辑句柄交还执行器，组退出时必须排空关闭回调。Listener 使用同一关闭规则。 |

同一 owner 的借用式操作由持有者直接 await。交给连接处理子任务时移交整个 socket。发送定长块时执行器保存请求所需的字节，至宿主完成才回收。针对 libuv 1.51.0，立即写可报告部分字节数，已排队的写在失败回调中只取得状态码。后者只有在能独立证明进度时才能返回 Known。这个版本的 `uv_cancel` 支持的请求表也不含 TCP 写。取消阻塞在 TCP 写的任务时，后端可以发起句柄关闭以解除等待，等待写与关闭回调，再交付一次结果并回收槽。登记的语言级 close 消费同一逻辑句柄，后端只发起一次物理关闭。[固定版本的流与回调](https://github.com/libuv/libuv/blob/v1.51.0/docs/src/stream.rst) · [请求取消](https://github.com/libuv/libuv/blob/v1.51.0/docs/src/request.rst) · [TCP 地址及连接](https://github.com/libuv/libuv/blob/v1.51.0/docs/src/tcp.rst)

验收程序让服务端在回环地址监听临时端口，客户端分块发送并半关闭写端，服务端读到 EOF 后返回收到的字节数。第二轮让对端停止读取，在写已提交时取消。真实平台记录每端的结果、打开与关闭计数，可控后端另外注入部分成功、未知进度、迟到回调三种情况。每轮退出时检查请求与句柄计数归零。

**套接字与进度交付。** 监听和连接句柄各占一个带代次的执行器槽。listen、accept、connect 的成功结果用 `Opened peer` 领取，错误分支取得负的后端错误码。监听、接收与连接均须直接 await。已发布的句柄可用 `take` 移给同一根执行器的子任务。用 `net::local_addr(listener)` 取绑定后的地址，成功地址的 family 为 4 或 6，宿主查询失败时为 0。IPv4、IPv6 地址都由定长字节和端口构造，IPv6 还可传入 scope。当前读写以最多 4096 字节为一块。非空写在 `Written` 中交付已提交的字节数，应用用这个数更新偏移；空写返回零。[标准库](../../stdlib/net.goose) · [宿主 TCP 适配器](../../src/async_tcp_uv.h)

一旦宿主接受写入，执行器先保留调用方的写进度。任务收到取消时，立即写已取得的字节数仍交给调用者；排队写则等写回调和物理关闭完成。宿主回调只有错误码且无法证明已写数量时，交付 `WriteError { code, progress: Unknown }`。调用者同步处理这一结果后，下一个检查点再传播取消。测试在写阻塞时撤销任务，也让父任务提前返回关闭整组。两种情况下业务代码均先看到两个已提交字节或未知进度，再执行一次清理。[语言级进度用例](../../test/runtime/fixtures/tcp_write_progress.goose) · [真实回环套接字背压](../../test/runtime/fixtures/tcp_backpressure.c) · [libuv 1.53.0 流协议](https://github.com/libuv/libuv/blob/v1.53.0/docs/src/stream.rst)

`tcp-loopback` 监听 127.0.0.1 的临时端口，客户端分两段发送六个字节并半关闭发送方向，服务端每次最多读两个字节，逐字节校验后回复一个字节，再半关闭。真实 TCP 测试另让对端保持不读，直到首次排队写才发起取消。可控后端向同一票据重复投递通知，并分别报告部分成功和未知进度。[可离线构建的 Sunbit 示例](../../examples/tcp-loopback/main.goose) · [CLI 及宿主验收](../../test/tcp_cli.py)

#### C4 本机审计与测量

libuv 1.53.0 在 Windows 上可以先交付多次连接通知，再由应用逐次 accept。适配器逐个计数；回归先连入八个客户端，随后取出八条连接并分别读到 EOF。另一个用例让一端停止读取，直至出现排队写，随后取消并等待宿主确认。可控驱动另行覆盖部分写成功、进度未知和迟到通知。地址查询使用字节复制写回端口与 IPv6 scope，以支持 Sunbit 紧凑布局中的非对齐字段。[Windows 接收队列](https://github.com/libuv/libuv/blob/v1.53.0/src/win/tcp.c) · [等待接收的八条连接](../../test/async_io/tcp_backlog.goose) · [真实背压](../../test/runtime/fixtures/tcp_backpressure.c)

Windows 候选验收通过中文文件名检查从命令行到异步打开的整条路径。Windows 的窄字符 CRT 入口可能在程序启动前就丢失字符。MSVC 原生产物从 CRT 的宽参数表转换到 UTF-8；MinGW 从系统宽命令行取得参数。JIT 使用编译器为源程序转交的参数，嵌入式 C 宿主继续传入自己的参数数组。[MSVC 的宽字符参数](https://learn.microsoft.com/en-us/cpp/c-runtime-library/argc-argv-wargv) · [Windows 命令行解析](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/nf-shellapi-commandlinetoargvw) · [空参数、引号、反斜杠和 Unicode 回归](../../test/sunbit_cli.py)

用 `python3 bench/async_io/compare.py --exe /path/to/bit` 可复测文件扫描。两端使用同一份 libuv、同一 C 编译器和 4096 字节分块，每次新建进程并把输出逐字节与输入比较。`filescan` 的执行器额度为一个子任务、零个递归帧和一个在途 I/O；手写 C 循环也在领取当前结果后才提交下一项，因此两端在途请求的高水位都是一。TCP 示例允许一个服务端子任务和两个同时在途的请求。

2026-12-03 在 macOS 27.0、Apple M1、Clang 22.1.4 上，先各预热一次，随后交替各测 21 次，每次 1 MiB，包含进程启动、打开、读取、写出和关闭时间。测量期间主机另有编译负载。RSS 是本组新进程的最高观测值，吞吐按中位用时计算。[测量脚本](../../bench/async_io/compare.py) · [手写事件循环](../../bench/async_io/file_loop.c)

| 程序 | p50 | p95 | 吞吐 | 峰值 RSS |
| --- | ---: | ---: | ---: | ---: |
| Sunbit `filescan` | 305.11 ms | 909.63 ms | 3.28 MiB/s | 2.25 MiB |
| C 文件循环 | 261.53 ms | 589.78 ms | 3.82 MiB/s | 1.86 MiB |

在发布模式工具链 `25d83a4d` 上另测了 31 次。输入、输出和额度相同，`filescan` 的 p50 / p95 为 23.91 / 72.08 ms，41.83 MiB/s，峰值 RSS 2.22 MiB；C 循环为 21.75 / 75.50 ms，45.97 MiB/s，峰值 RSS 1.84 MiB。

`25d83a4d` 的 Windows x64、Linux x64、macOS arm64 和 macOS x64 runner 均使用解包的 `bit` 完成文件和回环用例。Windows 经实测保留中文参数，八次延后 accept 均取得自己的连接，提交写之后的取消完成了宿主确认。发行验收从归档自带的 `examples/filescan` 和 `examples/tcp-loopback` 取源码，核对独立程序的目标架构；还用 `run_report` 对照任务创建、最近暂停和失败的源文件与行号。[第四步四平台验收](https://github.com/gfushilu07-arch/sunbit/actions/runs/47081549373) · [任务失败位置用例](../../test/codegen/async_failure_report.goose)

## 5. 设计依据和实现成本

| 核对的版本及目录 | 影响本方案的结论 |
| --- | --- |
| Goose 固定基线与 Sunbit 仓库的两份研究稿 | 采用固定大小帧、按恢复点生成 C、复用数据栈规则，以及有资源帧的方案 B。将类型化双向恢复保留给手动协程。组、等待和带背压的流使用标准库协议，编译器负责能否安全暂停。上游笔记是研究提案。[Goose 基线](../sunbit-spec.md) · [协程研究 §4](coroutines.md) · [所有权研究 §5](ownership.md) |
| Trio 0.30.0，核心调度与 nursery 在 `src/trio/_core/_run.py` | 采用父组必须等孩子结束、取消在检查点交付的规则。Sunbit 用显式结果和任务失败两条路径，并规定不可撤销 I/O 的提交边界。无需引入 Python 运行时。[Trio 源码](https://github.com/python-trio/trio/blob/v0.30.0/src/trio/_core/_run.py) · [Nathaniel J. Smith 对结构化并发的论证](https://vorpus.org/blog/notes-on-structured-concurrency-or-go-statement-considered-harmful/) |
| Tokio 1.48.0，`tokio/src/macros/select.rs` | 取消一半时，不同操作保留的进度不同。Sunbit 让 select 只竞争可撤销票据，将实际消费交给胜者，减少重试时丢失部分读写的机会。引入 Tokio 会额外引入 Rust 运行时构建链。[Tokio select 源码与逐项限制](https://github.com/tokio-rs/tokio/blob/tokio-1.48.0/tokio/src/macros/select.rs) |
| libuv 1.51.0，`src/unix`、`src/win`、`src/threadpool.c` | C ABI 与现有后端相容，已有平台实现可以共用。代价是每个平台需交付本机库，文件线程池也可能饱和。与每个平台自写循环相比，先用同一套关闭及过载夹具判断是否还需独立后端。[固定版本源码](https://github.com/libuv/libuv/tree/v1.51.0/src) · [句柄、请求与循环](https://docs.libuv.org/en/v1.x/design.html) |
| Gray、Krishnamurthi、Crichton，OOPSLA 2026，《A Design Space Exploration of Async/Await》 | 作者以不同系统对启动、执行顺序、任务终止等问题的不同答案比较设计。Sunbit 将冷构造、spawn 入队、首次执行、取消请求、清理和可见终态写成独立事件，可逐个构造测试。[作者论文及实验材料](https://cel.cs.brown.edu/paper/a-design-space-exploration-of-aa/) |

## 6. 开发顺序和完成条件

五步顺序执行。每步结束时审计当步的实现、源码兼容性、错误路径和验收结果，修复发现的问题后再进入下一步。跨平台结果分别记录操作系统、编译后端与实际执行的程序。

| 顺序 | 穿过的真实入口 | 验收与退出条件 |
| --- | --- | --- |
| C1 · 协议与 C 状态机 | 新语法经 `bit check`、格式化器、Tree-sitter、LSP 进入已有 C 后端；先实现 `coro fn`，用纯内存驱动器运行。 | 单向生成器输出 0、1、Done(2)；双向生成器能接收不同步长；两个实例交错、零次 yield、错误恢复、同名旧标识符均有用例。与手写 C 状态机比输出、帧大小、恢复成本和数据栈高水位。 |
| C2 · 资源与清理 | 与 Reader 的线性状态检查合流，生成每个暂停点的清理。 | 计数句柄在冷态取消、每个暂停点停止、分支和循环 defer、正常完成后再释放帧时都只关一次。拒绝未预约的 owner、跨暂停的数据栈切片和越界非局部返回。JIT 与原生 -O0/-O2 比较输出、清理顺序、诊断和退出码。 |
| C3 · 任务树与执行器 | `task::run` 驱动真实帧；先以虚拟时钟和可控事件源实现 await、作用域、join、超时、select、通道与异步流。 | 两个子任务交错输出合计 42；检查嵌套调用、提前 return、未领取结果、未启动 stream、失败传播、期限、队满、读半个流后的关闭。枚举通知先到/后到、完成与取消同轮、重复通知和槽复用，断言每个操作至多交付一次，测试结束没有在途请求或未清理帧。 |
| C4 · 跨平台文件与网络 I/O | 打包平台后端，加入文件读取、回环 TCP 收发和单调计时器。在 Linux x64、Windows x64、macOS arm64/x64 从解包工具链构建并运行。 | 异步文件扫描与同步读取逐字节比对；消费者只取第一项也须关闭一次。回环测试覆盖分段读写、半关闭、写入后收到取消、超时与迟到回调；可控后端稳定重现真实 OS 难以强制的竞态。记录队列上限、RSS、高水位、吞吐及延迟分布，与同机手写事件循环比较。 |
| C5 · 仓库外离线构建和发行验收 | 每个目标从同一提交的归档解包。把异步文件扫描和 TCP 回环示例复制到仓库外，在空包缓存下用随包的 `bit build --offline -O2` 重建。将产物及声明的运行库移到独立目录运行，记录后端版本、目标架构和归档校验和。 | 对比 JIT 与独立进程的输出和退出码。任务诊断可定位创建点、挂起点和失败根因。保留旧导入、`thread_fn`、队列和 `logq`、`packidx` 的原测试。沿用[既有归档验收](sunbit-direction.md#m4-首项交付--两个应用的版本与发行包验收)。 |

**兼容和启用。** 新语法按声明前缀及上下文解析，`await`、`yield` 仅在相应函数体中有新含义；同名标识符和旧模块名用旧源码做对照。有歧义的程序通过显式语言版本选择启用新语义。协程帧不进入公开 C ABI，C 只能通过宿主适配层提交完成通知。当前 `bit` 的标准库、同步 I/O、线程和队列可继续独立使用。修改运行时后用本次编译器重生成运行时头；JIT 若遇到现有宿主线程能力限制，须单独记录平台和后端，不以原生通过替代 JIT 结果。[实现说明](../implementation.md) · [测试指南](../testing.md)

### C1 工作区原型与对照方法

当前原型支持用固定值驱动的手动协程。编译器为每个特化生成一个私有帧、一个冷构造函数和恢复函数。进入恢复函数时先标记“运行中”，取得完整的交付值后才发布新的暂停点或完成状态。调用者可借用原帧驱动它。泛型和数组也必须遵守帧的复制限制。源级签名、结果枚举和用户调用位置可通过真正的编译器及 LSP 检查。[降低到状态机的实现](../../src/coroutine.h) · [两个实例与双向发送](../../test/codegen/coroutine_resume.goose) · [循环、匹配及默认值](../../test/codegen/coroutine_control.goose) · [编辑器协议用例](../../test/lsp/coroutine.goose)

原型目前要求含暂停的复合表达式将 `yield` 写成单条语句或直接赋值。跨状态保存局部量的判定较保守，部分短命局部仍会占用帧槽。后续阶段的放行条件见上表。

冷构造现在先声明帧及其恢复签名，函数体的类型检查和局部槽生成可延至实际驱动或全局初始化结束。两个同类型全局帧可彼此嵌套驱动。计算交付值时经辅助函数再次驱动同一个运行中的帧，会在内层调用行终止。回调试图重新给运行中的帧赋值时，在赋值行终止。纯值帧处于冷态、暂停态或完成态时可以用新构造的帧替换。若全局初始化器真的恢复协程，依然要遵守全局赋值顺序。46 项定向检查涵盖了源码检查以及 TinyCC JIT、原生两个后端的 `-O0` 和 `-O2` 输出与诊断。[两个全局帧及嵌套驱动](../../test/codegen/coroutine_cold_global.goose) · [重入的调用行](../../test/runtime/coroutine_reentrant.goose) · [覆盖运行中帧的赋值行](../../test/runtime/coroutine_replace_running.goose) · [过早读取全局变量](../../test/errors_tc/coroutine_eager_global.goose)

C1 提交 `4faa5b3d` 的 macOS arm64 基线通过 6,102 项检查，Tree-sitter 遍历 3,156 份源码。基线运行器使用同次构建的兼容入口 `goose` 验证既有 CLI 名称、缓存与帮助页。上面的协程定向检查使用 `bit`。本机基线保留了测试运行器列出的平台与 JIT 跳过项。[测试配置](../testing.md)

下面的计数器对照在仓库根目录运行。`bit` 可换为本次构建的绝对路径。驱动程序交错测量同一输入，分别核对两边的校验和、帧大小和执行时间。生成程序声明的主线程数据栈区域数为零时，这个工作负载的数据栈高水位为零。C 的局部变量仍使用原生调用栈。恢复耗时包含驱动循环及分支，使用同一 C 编译器并关闭其函数内联，以保留恢复调用边界。

```sh
mkdir -p build/coroutine-counter
bit -O2 --standalone -o build/coroutine-counter/generated.c --header build/coroutine-counter/count.h bench/coroutine_counter/count.goose
clang -std=gnu11 -O2 -fno-inline -Ibuild/coroutine-counter bench/coroutine_counter/compare.c -o build/coroutine-counter/compare
build/coroutine-counter/compare 10000000
```

2026-12-02，macOS arm64、Clang 22.1.4。两边的帧均为 24 字节，校验和均为 50000005000000。Sunbit 主线程的数据栈区域为 0，手写 C 使用栈上的 `Counter`。每边交错跑八轮，丢弃首轮，剩余七轮按 CPU 时间取中位数。这次每次恢复连同调用方循环，Sunbit 为 5.081 ns，手写 C 为 2.623 ns。这个输入只有整数运算，测量范围限于单线程计数器。[Sunbit 计数器](../../bench/coroutine_counter/count.goose) · [同一进程内的手写 C 对照](../../bench/coroutine_counter/compare.c)


### C2 手动协程的资源清理

拥有文件的协程构造时就接收关闭义务。类型检查器在调用者的每条可达出口检查该义务是否已归还或移交。生成的 C 帧使用同一个状态字段驱动恢复和关闭。冷态按实参的逆序关闭，暂停态按该次 yield 所在路径的登记顺序倒序执行，完成态消费帧。用户先读到 Done 再消费帧也只关闭一次。仍有 Reader 的块须在 yield 前登记关闭，未匹配的打开结果须先消费。手动帧当前按值保存，禁止套入普通容器或通过普通引用保存别名。[降低到 C 状态机](../../src/coroutine.h) · [同步文件所有权](sunbit-linear-resources-and-coroutines.md#r1-同步文件原型) · [未登记关闭的暂停](../../test/errors_tc/coroutine_reader_unregistered.goose)

文件用例覆盖构造后直接放弃、连续三次暂停后分别提前退出、取得 Done 后消费帧、函数内部取得 Reader，以及两个输入参数的关闭次序。宿主插桩为每个成功打开的文件分配序号，按顺序记录真实打开和关闭。用额外的探测文件打开区分“暂停后仍持有”和“Done 返回前已关闭”。macOS arm64 的 Clang `-O0`、`-O2` 均得到 14 次成功打开、14 次关闭，完整事件序列一致。未启动的双 Reader 帧按参数逆序关闭，启动同一函数后按实际登记顺序逆序关闭。[程序及输入](../../test/codegen/coroutine_owned_reader.goose) · [宿主计数及顺序断言](../../test/runtime_io.py)

七个协程用例分别经过 `bit check --roundtrip`，并在 TinyCC JIT、原生 Clang 各执行 `-O0`、`-O2`。双向恢复用例还区分两个分支的登记、后续恢复新登记的清理，以及清理中读到的最终局部值。跨帧的非局部返回会在源位置报错。另一个用例让本地和形参中的静态字符串切片跨暂停，构造调用逐次核对来源，同一函数收到局部数组切片会在调用处报错。同步生成器的关闭不等待宿主 I/O 回调，后续异步阶段须由执行器承担这部分生命周期。[两个暂停点之间读取文件](../../test/codegen/coroutine_local_reader.goose) · [条件路径及双向发送](../../test/codegen/coroutine_suspended_cleanup.goose) · [间接非局部返回](../../test/errors_tc/coroutine_indirect_exit.goose) · [诊断协议](../../test/diagnostics_json.py)

C2 审计在 macOS arm64 完成。基线快照通过 6,069 项检查，包含原生、TinyCC JIT 和三阶段自举，平台及可选图形模块跳过项按测试运行器记录。随后补验非局部退出的消费者、循环的 continue 和 break，以及驱动调用的发送实参试图消费同一帧。地址及未定义行为消毒器下，两个插桩文件程序的计数与未插桩运行的输出均符合预期。用独立 C 测试把运行态传给生成的关闭入口，Clang 两种优化级别均在给定调用行退出，退出码为 1。当前可跨暂停持有的外部资源是标准库的文件 Reader。任务、异步流和宿主 I/O 请求按后续阶段各自验收。

### C3 已接通的异步调用链

顶层 `async fn` 与手动协程共用 C 状态机。每个异步调用产生一个必须消费的冷帧。源程序可以用 `task::run` 接管它，用 `await` 把它转给父任务，或用 `task::discard` 在进入函数体之前关闭。普通函数仍可使用 `async` 和 `await` 作为名字。LSP 和 Tree-sitter 保留源程序的异步签名。[根执行器](../../stdlib/task.goose) · [编辑器回归](../../test/lsp/async_task.goose)

顺序等待在父帧中为子帧分配一个固定位置。首次进入等待表达式时只求值一次实参；恢复父帧时，每次轮询子帧一次。子帧遇到 checkpoint，父帧保存等待位置并把同一个事件逐层交还根执行器。子帧正常返回后，父帧领取结果、消费子帧并继续。若父帧在等待处关闭，先关闭当前子帧，再按逆序执行父帧在该路径登记的清理。这段记录对应最初的内嵌实现。直接和相互递归现由[间接帧](../../src/runtime/runtime_task_calls.h)驱动。[等待降级](../../src/coroutine.h) · [嵌套等待及具名任务移动](../../test/codegen/async_await.goose)

`task::fail(code)` 是当前异步函数的终结操作。先求值错误码、执行本层清理，再将失败沿等待链传回。根执行器消费剩余各层帧后，调用方才收到 `Failed`。实测冷任务放弃、子任务失败和成功返回三条路径各转入两个 Reader；连同创建测试输入，宿主 CRT 记录七次打开与七次关闭，每对子句柄均先于父句柄关闭。两个原生线程还用消息队列互相等待，以保证两个 `task::run` 同时存活；同线程嵌套调用仍在源码调用行报错。[文件与失败用例](../../test/codegen/async_reader_failure.goose) · [跨线程执行器隔离](../../test/threads/async_thread_roots.goose)

此段对应提交 `dbd42f5e` 的单条等待链。下一段的任务组沿用“一次轮询交还一个事件”的契约，由 FIFO 就绪队列选择下一项。Trio 0.30.0 的重新调度入口与 Swift 已实施的 SE-0304 分别说明就绪任务回到队列及组退出前等待子任务的约束。[Trio 调度实现](https://github.com/python-trio/trio/blob/v0.30.0/src/trio/_core/_run.py) · [Swift 结构化并发提案](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0304-structured-concurrency.md)

本段审计在 macOS arm64 完成。完整基线通过 6,091 项，其中三阶段自举 21 项；另行验证 Tree-sitter 32 例、VS Code 43 例，以及 ASan 与 UBSan 下的文件句柄计数。原生双线程用例在两种优化级别各运行 50 次，均先输出 41 再输出 42。TinyCC JIT 验证单线程调用链；现有 JIT 无法运行声明宿主工作线程的程序。Linux、Windows 和发行归档按后续阶段分别验收。

### C3 任务组与取消

`async scope g` 创建词法作用域。`g.spawn(op)` 将冷帧移入组，返回一次性领取权。检查点让同级任务回到队尾。正常离开组时等所有子任务结束，提前返回则先关闭后代。已登记的父级清理在后代清理后执行。单任务取消保留领取权，等待已取消的子任务会让调用方收到取消。类型检查禁止伪造组、导出句柄和领取两次。[标准库](../../stdlib/task.goose) · [编译期拒绝用例](../../test/errors_tc/async_group_ownership.goose)

每个线程维护独立的任务槽表，票据同时记录槽号和代次。`task::run(op, max_children)` 的第二个参数是整棵树可保留的子任务槽数，根和组本身另计。领取成功值时立即归还该槽；未领取的值由组出口归还。容量为零仍可运行根任务和直接 await。超额提交会先消费冷帧，再沿任务失败路径报告 `task::CAPACITY`（−2）。组清理结束后的提交报告 `task::CLOSED`（−1）。[容量耗尽时的文件归还](../../test/codegen/async_group_reader.goose) · [清理阶段的提交](../../test/codegen/async_group_exits.goose)

C 后端为每个特化帧生成有类型的驱动入口，大帧和大结果使用现有数据栈。提前退出时，运行时迭代遍历仍存活的后代，先关闭最内层，再调用拥有该组的帧的清理代码。一次轮询可以嵌入一次关闭回调，编译器据此给两层调用各自保留数据栈。回归用例让子任务跨暂停保存 600 个 i64，分别验证完整返回、祖先提前退出，以及单个槽连续领取三次。[运行时](../../src/runtime/runtime_tasks.h) · [大帧与取消](../../test/codegen/async_group_storage.goose) · [三层任务与槽复用](../../test/codegen/async_group_tree.goose)

2026-12-03，macOS arm64 的完整基线通过 6,113 项，含三阶段自举 21 项。另用新构建的 `bit` 对 10 个用例执行语法往返检查，再分别经 TinyCC JIT 和原生 Clang 在 `-O0`、`-O2` 执行 40 次。任务组文件用例在 ASan 与 UBSan 下观测到 11 次成功打开、11 次关闭，每个子 Reader 均先于父 Reader 关闭。直接驱动 C 运行时验证了槽复用后的旧请求、跨根的代次和 192 层树的清理。原生双线程各自在等待队列中保留子任务，两种优化级别各运行 50 次。编辑器协议验证了任务组的定义跳转、悬停类型和重命名。[文件观测](../../test/runtime_io.py) · [票据和深层清理](../../test/runtime/runtime_task_slots.c) · [并行根](../../test/threads/async_thread_roots.goose) · [LSP](../../test/lsp/async_task.goose)

下面是任务组的首个端到端验收输入。它只依赖检查点，在文件和网络 I/O 接入前即可验证调度顺序。实测的五行输出依次为 `A1`、`B1`、`A2`、`B2`、`Completed { 42 }`。

```text
import task;

async fn piece(label: const u8[:], n: i64) -> i64 {
    print(label, "1");
    await task::checkpoint();
    print(label, "2");
    return n;
}

async fn total() -> i64 {
    async scope g {
        let a = g.spawn(piece("A", 20));
        let b = g.spawn(piece("B", 22));
        let x = await task::join(take a);
        let y = await task::join(take b);
        return x + y;
    }
}

fn main() { print(task::run(total())); }
```

任务组的两个隐式出口也要检查所有权。调用 spawn 时，新任务已接收的实参随冷帧清理，调用方仍持有的资源须有可执行的清理。编译器在 spawn 行报出遗漏并标注资源声明。break 或 continue 离开任务组时也可能因取消结束整个异步函数，留在组内的普通循环跳转则继续遵循原有规则。新增两条跳转路径后，任务组文件用例在宿主插桩下取得 15 次成功打开、15 次关闭。普通回调中发起的 spawn 目前需要移到所属异步函数，以便该函数处理准入失败。[拒绝用例](../../test/errors_tc/async_group_ownership.goose) · [文件归还顺序](../../test/codegen/async_group_reader.goose)

### C3 异步流的实现顺序

下例使用当前按需流接口。第一次 next 输出 `first` 并交付 20。消费者随即关闭流，生产者执行一次 `closed`，第二个 print 和第二个 yield 都应保持未执行。若继续消费，第二次 next 经过一个调度检查点交付 22，第三次 next 执行清理并交付 Done(42)。

```text
import task;
import stream;

async coro fn pieces() yields i64 -> i64 {
    defer print("closed");
    print("first");
    yield 20;
    await task::checkpoint();
    print("second");
    yield 22;
    return 42;
}

async fn first_only() -> i64 {
    async scope g {
        let s = g.stream(pieces());
        match await stream::next(s) {
            Yield item => { await stream::close(take s); return item.value; },
            Done end => { return end.value; },
        }
    }
}
```

1. 编译器解析 `async coro fn f(...) yields Y -> R`，分别检查 `yield Y`、`await operation` 和 `return R`。在私有驱动协议中区分等待、交付一项和完成。调用点只能把冷生产者移交给组或放弃它。消费者仍用现有的 Yield 和 Done 分支读取结果。
2. `let s = g.stream(f())` 在所属组登记一个尚未排队的生产者。`await stream::next(s)` 登记唯一消费者并将生产者入队。生产者可以多次等待，仅在交付一项或终态时唤醒消费者。跨 yield 保留的帧和待领取的项有各自的存储位置，领取一项后生产者继续等待下一次请求。一次交付只唤醒一次，票据沿用任务槽的代次。
3. `await stream::close(take s)` 消费句柄。正常组出口也要先关闭未消费完的流，避免等待一个没有下一次请求的生产者。请求关闭、业务失败和父组取消分别保存原因。任何退出都先清理已转入的 Reader 和嵌套任务，再公布终态。
4. 用同一组用例覆盖零次 next、只取第一项、逐项取完、连续请求终态、生产者等待中取消、消费者提前返回及槽复用。用宿主文件计数核对关闭一次和清理先后，然后接虚拟计时器、有界通道与 select。C4 将真实 I/O 通知接到相同的等待入口。

#### 消费者能观察到的退出结果

| 调用顺序 | 消费者及父任务的结果 |
| --- | --- |
| 创建流，直接关闭 | 冷生产者交还已接收的实参，函数体进入次数为零。关闭完成后父任务继续。 |
| `next` 领到 `Yield(20)`，随后关闭 | `pieces` 打印一次 `closed`。`first_only` 的根结果为 `Completed(20)`。提前结束消费只关闭该生产者，同组其他任务继续。 |
| 连续调用三次 `next` | 依次取得 `Yield(20)`、`Yield(22)`、`Done(42)`。消费者看到 `Done` 时，生产者的清理已经完成。此时 `close(take s)` 可正常归还句柄。 |
| 取得 `Done` 后用同一句柄再调 `next` | 在这次调用处报告任务级错误 `task::CLOSED`。终值只转移一次，即使结果是可复制的整数。显式 `close(take s)` 后再使用原绑定由所有权检查拒绝。 |
| 在等待中收到生产者失败或父组取消 | 已提交的生产者失败沿 `next` 或组出口传播。父组取消则按组的取消规则退出。两条路径都要等在途操作交还缓冲区，再运行已登记的清理。 |

`max_children` 的预算由子任务和已登记的流共用。消费 `Done` 后可以立即释放生产者帧及结果存储，消费句柄保留“已领取终值”的状态。显式关闭或组出口归还流所占的槽。以容量 1 验收时，程序关闭第一个流后应能立即创建第二个流，第一代票据的迟到通知不得唤醒第二代消费者。

futures-rs 0.3.31 在 `futures-core/src/stream.rs` 区分等待、交付和结束。Swift 6.0 已实施的 SE-0421 说明了迭代器驱动者的隔离要求。Python 3.6 的 PEP 525 规定生成器提前退出时的异步关闭。Sunbit 借用这三项约束，把生产者归到已有词法组，复用 C 驱动入口和任务槽，无需额外语言运行时。[futures-rs 的 Stream](https://github.com/rust-lang/futures-rs/blob/0.3.31/futures-core/src/stream.rs) · [Swift SE-0421](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0421-generalize-async-sequence.md) · [PEP 525 的关闭协议](https://peps.python.org/pep-0525/#finalization)


异步流实现沿用 task 的有类型帧驱动器。生成器把每次交付的 Y 写入独立于帧的存储，再交还一个执行器事件；同一流可复用这块存储。运行时区分等待消费者请求与等待另一个操作，只有下一次请求才能驱动已交付一项的生产者。完成后领取 R 会释放结果存储，关闭句柄或组出口归还槽。取消已生效的生产者进入清理，再通知等待者。同步清理覆盖当前文件 Reader，在途操作系统请求的回调仍由 C4 验证。[流接口](../../stdlib/stream.goose) · [任务执行器](../../src/runtime/runtime_tasks.h) · [C 后端降级](../../src/coroutine.h)

2026-12-03，异步流提交 `9fd0fb42` 在 macOS arm64 的完整基线通过 6,130 项检查。四个流用例在 JIT 与原生的 -O0、-O2 分别通过，原生产物另经 ASan 与 UBSan 运行。Reader 用例观测到 7 次成功打开与 7 次关闭。用一个子任务槽实测连续三次交付含 600 个 i64 的值；显式关闭一个流后，同组另一个流仍完成读取。

### 表达式中的 await · 2026-12-04

`await` 在异步函数中是前缀运算符。调用、取字段和下标先结合，再等待结果，二元运算随后执行。例如 `await left() + await right()` 先完成左侧等待，再创建右侧任务。对等待结果取字段可以写 `(await item()).value`。命名冷帧仍用 `await take op` 消费。手动生成器的 `yield` 沿用原来的优先级。

CPython 3.13 的语法将等待放在调用和算术之间。Rust 1.88 的 MIR 构造把子表达式分别降低为操作数和控制流，条件分支只执行选中的路径。Sunbit 复用现有类型检查和协程驱动，在暂停点前保存已经求值的值，用原来的状态机处理等待、取消与清理。普通函数中的同名标识符继续按原语法解析。[CPython 3.13 语法](https://github.com/python/cpython/blob/v3.13.0/Grammar/python.gram) · [PEP 492 的优先级示例](https://peps.python.org/pep-0492/#updated-operator-precedence-table) · [Rust 1.88 的表达式降低](https://github.com/rust-lang/rust/blob/1.88.0/compiler/rustc_mir_build/src/builder/expr/into.rs)

验收观察实参副作用、跨暂停的值、短路右侧、条件分支和取消时的 defer 顺序，并对照 JIT 和原生的两个优化级别。跨暂停仍适用帧存储和所有权约束。

按值传递的操作数在后续操作数暂停前求值。例如 `a + await change_pair()` 使用等待前的定长数组 `a` 做逐元素加法。向切片形参传入同一数组时，形参可以读到等待期间写入的新内容。固定数组上的位置保留已检查的下标，等待结束后仍指向原元素。编译器拒绝在帧中保存来自可增长数组的临时切片、尚待移交的所有者，以及必须在暂停前执行自定义格式化的早期实参。可把相关操作放在等待前的单独语句中。[按值运算、按视图传参与固定位置用例](../../test/codegen/async_expression_locations.goose)

macOS arm64 基线通过 6,318 项检查。三个表达式正例及一个越界退出用例均在 JIT 和原生的 `-O0`、`-O2` 核对。越界用例只打印下标求值标记，随后报告原始下标和数组长度。Tree-sitter 的 36 个语法用例通过，仓库内 3,250 个源文件通过解析。[越界用例](../../test/runtime/async_expression_bounds.goose) · [语法用例](../../tree-sitter/test/corpus/expressions.txt)

### 自定义格式化与后续实参中的等待 · 2026-12-08

沿用 §3.7 的顺序。`print`、`str` 和 `format` 从左到右求值并渲染每个实参，轮到某个值时调用其 `format` 重载。回调可以修改外部状态、输出另一行文本或读取接收缓冲区中已有的前缀。若较早的实参触发重载，后续实参又要暂停，本轮保留编译期诊断。把值保存到帧中并在恢复后才调用重载，会让子任务看到调用前的状态，也会在取消路径上漏掉副作用。自动提前渲染则需要保存长度由用户代码决定的文本，现有普通协程帧只能保存适合跨暂停的定长值。C# 10 的插值字符串规范也专门区分文本结果与需要跨越 `await` 的格式化处理器。[现行渲染顺序](../goose_spec.md#37-strings) · [C# 10 已采纳规范](https://learn.microsoft.com/en-us/dotnet/csharp/language-reference/proposals/csharp-10.0/improved-interpolated-strings)

对 `print(Label { value: 4 }, await child())`，示例中的 `Label` 恰好渲染一个十进制 `i64`，含负号最多 20 字节。可把渲染后的字节放入有静态容量的数组。

```goose
let prefix: u8[..20] = str(Label { value: 4 });
let n = await child();
print(prefix, n);
```

正常恢复时，重载在子任务启动前执行一次，外层 `print` 在所有实参就绪后才输出完整的一行。若等待期间取消，回调已经产生的输出保留，后续实参与外层整行输出都跳过。若渲染目标是调用者的 `out`，可在等待前执行 `out.format(label)`，成功恢复后再追加余下的实参，取消时已追加的前缀仍在。容量应按具体重载的输出上界选择。`print(await child(), label)` 已可直接使用，重载在成功恢复后才运行。同步对照与显式分步写法都先运行一次重载，再进入子函数，最后打印 `497`。虚拟时钟取消时，预先含有 `base:` 的缓冲区保留 `base:4`，外层 `print` 路径只留下回调与清理的输出。嵌套在数组里的格式化重载也有拒绝回归。[分步写法与取消](../../test/codegen/async_expression_format_order.goose) · [期望输出](../../test/expected/async_expression_format_order.out) · [直接实参诊断](../../test/errors_tc/async_expression_render.goose) · [嵌套实参诊断](../../test/errors_tc/async_expression_render_nested.goose)

复审还复现了调用者缓冲区的独立问题。在 `format(&buf, 4, await child())` 中，旧编译器直到恢复后才追加 `4`，子任务读到的 `buf` 缺少前缀。只要内置 `format` 在后续等待前还有文本要追加，公共实参降低步骤就会提示拆分调用，常量文本和两种调用写法也遵守这条规则。等价改写是先执行 `buf.format(4)`，再执行 `let n = await child();` 和 `buf.format(n)`。这让子任务能读取前缀，并让取消时的清理看到相同内容。[函数写法](../../test/errors_tc/async_format_buffer_prefix.goose) · [方法写法](../../test/errors_tc/async_format_member_prefix.goose)
