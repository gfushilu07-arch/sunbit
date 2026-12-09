# countd 本机 TCP 字节计数服务

`countd` 在 IPv4 回环地址上启动监听，用一个进程最多同时处理四个已接受的连接。每个连接发送一段二进制数据，客户端关闭写端表示数据结束。服务端回复一个大端序的 32 位无符号整数并关闭连接。有效长度为 0 到 65,536 字节，超限回复 `0xffffffff`。服务端逐块读取，超过上限后继续丢弃输入直到 EOF。每个已接受的请求最多占用三秒，耗尽时间后关闭连接，不保证回复。

## 用候选工具链运行

从 [`snapshot-cad2e06` 的 Artifacts](https://github.com/gfushilu07-arch/sunbit/actions/runs/48299809995) 下载并校验对应平台的工具链。将解包目录加入 PATH，在包内 `examples/countd` 目录执行下列命令。复制工程到其他目录时，请一起保留 `bit.project`、`bit.lock` 和 `main.goose`。

这是首次在四个平台验收 `g.launch`、`g.below` 和停止通知的候选。使用[上一版 `snapshot-97d00b2`](https://github.com/gfushilu07-arch/sunbit/actions/runs/48278359755) 时，请同时恢复[原来的有限请求示例](https://github.com/gfushilu07-arch/sunbit/tree/8bf32123043402adbf19bc42dc657ce60c1d0a7e/examples/countd)。旧编译器检查本版示例时会在 `clients.below` 处报错。[升级和回退实测](../../docs/design/sunbit-v1-review.md#snapshot-cad2e06-四平台验收)

```sh
bit check --locked --offline
bit build --locked --offline -O2 -o countd
./countd 1
```

Windows 使用 `-o countd.exe` 和 `.\countd.exe 1`。也可以用 `bit run --locked --offline -- 1`。服务就绪后打印 `READY` 和操作系统分配的端口。在另一终端可用 Sunbit 客户端 [countctl](../countctl/README.md) 发送文件。也可用以下 Python 命令发送三个字节，将最后的端口换为实际值。

```sh
python3 -c "import socket,sys; s=socket.create_connection(('127.0.0.1',int(sys.argv[1]))); s.sendall(bytes((0,65,255))); s.shutdown(socket.SHUT_WR); f=s.makefile('rb'); print(int.from_bytes(f.read(4),'big')); f.close(); s.close()" 12345
```

客户端应打印 `3`。服务处理完一个请求后打印 `STOP 1 0` 并以 0 退出，两个数字分别是已接受和未成功的请求数。监听或执行器失败时进程以 1 退出，命令参数无效时以 2 退出。省略参数会持续服务，先订阅停止通知，再打印就绪端口。在终端按 Ctrl+C，或者在 POSIX 上向该进程发送 SIGTERM 即可正常停止。Windows 也支持控制台 Ctrl+Break。服务取消在途请求、关闭句柄并输出实际计数，未完成的请求计入失败。加 `--log-accept` 可在标准错误看到每次接受连接的编号。没有可用通知来源时，持续模式会在就绪前报告错误并退出 1。有限请求模式不需要控制台。

## 自动复验

在仓库根目录运行 `python3 test/countd_service.py --exe /path/to/bit`。客户端与服务分属独立进程。测试在空缓存和临时目录里用项目原锁做检查和离线构建，再运行 JIT 与原生程序的 `-O0`、`-O2`。七个连续连接覆盖空流、分段二进制输入、大小边界、两种超限、超时以及错误后的恢复，最后应得到 `STOP 7 3`。加 `--check-stop` 可验证空闲和在途时的 JIT 与原生停机，并检查通知的注册与释放。[操作系统契约](../../docs/design/sunbit-stop-notifications.md)。

加 `--check-concurrency` 可验证慢连接不阻塞仍有名额的客户端、满四个后等待、任一名额释放后补位，以及满载停机时的连接清理。有限模式等已接受的请求完成后才退出。三秒从接受连接后计算，等待名额的连接可以留在操作系统的监听队列中，不保证排队时间、并发吞吐或公网部署行为。[适用场景和后续任务](../../docs/design/sunbit-0.1-workloads.md)

[串行版本的资源测量与复验命令](../../bench/countd/README.md)覆盖正常请求、超限回复和超时取消，附三种系统的逐批样本。
