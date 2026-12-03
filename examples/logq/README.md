# logq

`logq` 读取 JSON Lines 日志。每一行必须是一个 UTF-8 JSON 对象。默认输出所有行，`--level VALUE` 按顶层字符串字段筛选，`--count` 只输出匹配条数。重复键取第一个值。匹配的行保留原始拼写，输出以 LF 换行。

把工具链目录加入 PATH，进入一个空目录。原生构建需要系统 C 编译器。工程清单和依赖锁随示例一起分发，可以直接离线构建。

```sh
bit build --locked --offline --project "/path/to/sunbit/examples/logq/bit.project" -o logq
printf '%s\n' '{"level":"info","msg":"ready"}' '{"level":"error","msg":"disk"}' | ./logq --level error
# {"level":"error","msg":"disk"}
./logq --level error --count app.jsonl
```

进入示例源码目录后，运行 `bit build --locked --offline -o logq` 会自动读取清单。文件模式也可使用 `bit build --offline main.goose -o logq`。

以下命令读到第二行时退出，退出码为 1。stderr 中的 `stdin:2:` 指出第一个无效记录的位置。计数模式只有成功读完才输出结果。用法错误返回 2，正常完成返回 0。

```sh
printf '%s\n' '{"level":"info"}' '{' | ./logq --count
```

Windows 生成的程序名为 `logq.exe`。分发原生可执行文件即可运行。源码版可通过 `bit run main.goose -- --count app.jsonl` 执行。文件读取使用 64 KiB 分块，处理期间输入文件应保持稳定。

读取 stdin 失败时，`logq` 返回 1，并在 stderr 报告输入错误。已输出的完整行仍有效，计数模式遇错时 stdout 为空。标准输出报告写入或刷新错误时也返回 1。在 POSIX 管道中，如果下游命令提前关闭读端，默认由 `SIGPIPE` 终止进程。父进程忽略该信号时，`logq` 按写入错误处理。
