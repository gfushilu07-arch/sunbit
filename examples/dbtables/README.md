# dbtables 只读 SQLite 工具

`dbtables FILE` 打开已有的 SQLite 3 文件，输出主数据库中登记为表且名称不以 `sqlite_` 开头的条目数。视图和索引分别有自己的条目类型。使用虚拟表的库可能包含由扩展创建的影子表，这些表也按上述规则计数。

## 运行

从仓库根目录或解包后的工具链目录执行。[候选 `snapshot-10d9ee0`](https://github.com/gfushilu07-arch/sunbit/actions/runs/48509949267) 首次随包提供本工程。已有源码也可以用 `snapshot-cad2e06` 工具链和随附标准库构建。把路径换成已有的数据库文件。

```sh
bit run --project examples/dbtables/bit.project --locked --offline -- existing.sqlite
bit build --project examples/dbtables/bit.project --locked --offline -O2 -o dbtables
./dbtables --sqlite-version
./dbtables existing.sqlite
```

Windows 的构建输出名用 `dbtables.exe`，运行 `.\dbtables.exe existing.sqlite`。成功时只打印十进制表数并退出 0。文件不存在、SQLite 报错或标准输出写入失败时，诊断写入标准错误并退出 1。若另一个连接持有排他锁，工具报告 SQLite 错误码 5。释放锁后可直接重试。参数个数有误或路径为空时退出 2。`--sqlite-version` 打印实际载入库的版本整数，例如 `3053003` 表示 3.53.3。

## 主机依赖与 ABI

工程通过 `main.build` 把 `extern "sqlite3"` 映射到主机已有的动态库。Linux 需要 `libsqlite3.so.0`，macOS 使用 `/usr/lib/libsqlite3.dylib`，Windows 使用 `winsqlite3.dll`。程序与动态库须使用相同架构。Sunbit 的锁固定本工程的源码依赖，SQLite 的实际版本由主机提供。发行时可以把 `main.build` 中的映射改成随程序部署的相对路径，重新构建一次，后续在该路径更换兼容库。

程序用 `SQLITE_OPEN_READONLY` 打开文件，执行固定的计数查询。读取 WAL 模式的库时，遵循 SQLite 对共享内存与 WAL 文件的要求。原生连接和语句句柄按 Sunbit 的 64 位外部调用约定传递。查询成功与失败都会释放已取得的语句，再关闭连接。打开失败仍可能交付待关闭的连接。SQLite 提供的错误消息在清理前复制到 Sunbit 存储。[SQLite 打开规则](https://www.sqlite.org/c3ref/open.html) · [预编译语句](https://www.sqlite.org/c3ref/prepare.html) · [只读 WAL](https://www.sqlite.org/wal.html#read_only_databases) · [Sunbit 动态调用 ABI](../../docs/design/dynamic_externs.md)

选型时对照了 CPython 3.13.5 的语句生命周期和 rusqlite 0.32.1 的连接模式。这个工程只需一个固定查询，直接绑定所需的 SQLite C 函数即可。[CPython statement.c](https://github.com/python/cpython/blob/v3.13.5/Modules/_sqlite/statement.c) · [rusqlite 连接实现](https://github.com/rusqlite/rusqlite/blob/v0.32.1/src/lib.rs)

## 验收与换版

从仓库根目录运行以下命令。第二条使用两份真实的同架构 SQLite 库，按旧版、新版、旧版依次替换隔离目录中的库文件。两个原生可执行文件只构建一次，每次换版后都另起进程运行。

```sh
python3 test/dbtables_cli.py --exe /path/to/bit
python3 test/dbtables_cli.py --exe /path/to/bit --sqlite-libraries /path/to/older/libsqlite3.dylib /path/to/newer/libsqlite3.dylib
```

2026-12-10 使用 `snapshot-cad2e06` 分别通过 JIT 与原生的 `-O0`、`-O2`。Windows x64 实机的系统 SQLite 为 3.53.4，Ubuntu 22.04 / WSL2 为 3.37.2，macOS arm64 和 Rosetta x64 均为 3.54.0。在 macOS arm64 上另用 3.51.2 → 3.53.3 → 3.51.2 验证了升级、回退和移除动态库后的装载诊断。各阶段空文件返回 0，含两张业务表以及视图、索引、内部序列表的数据库返回 2，缺失文件和损坏文件返回错误。数据库、工程锁的字节均已核对。[SUNB-28](https://multica.ai/sunbit/issues/01a25e2d-1562-7095-b561-db7b6a1ec6df)
