# countd 本机 TCP 字节计数服务

`countd` 在 IPv4 回环地址上启动监听，用一个进程依次服务多个客户端。每个连接发送一段二进制数据，客户端关闭写端表示数据结束。服务端回复一个大端序的 32 位无符号整数并关闭连接。有效长度为 0 到 65,536 字节，超限回复 `0xffffffff`。服务端逐块读取，超过上限后继续丢弃输入直到 EOF。每个已接受的请求最多占用三秒，耗尽时间后关闭连接，不保证回复。

## 从源码运行

复制本目录，保留 `bit.project`、`bit.lock` 和 `main.goose`。在副本中用 Sunbit 0.1 源码构建的 `bit` 或已解包的 [snapshot-97d00b2 工具链](https://github.com/gfushilu07-arch/sunbit/actions/runs/48278359755) 运行以下命令。该快照早于本示例，需要另行复制示例源码。

```sh
bit check --locked --offline
bit build --locked --offline -O2 -o countd
./countd 1
```

Windows 使用 `-o countd.exe` 和 `.\countd.exe 1`。也可以用 `bit run --locked --offline -- 1`。服务就绪后打印 `READY` 和操作系统分配的端口。在另一终端运行以下客户端，将最后的端口换为实际值。

```sh
python3 -c "import socket,sys; s=socket.create_connection(('127.0.0.1',int(sys.argv[1]))); s.sendall(bytes((0,65,255))); s.shutdown(socket.SHUT_WR); f=s.makefile('rb'); print(int.from_bytes(f.read(4),'big')); f.close(); s.close()" 12345
```

客户端应打印 `3`。服务处理完一个请求后打印 `STOP 1 0` 并以 0 退出，两个数字分别是已接受和未成功的请求数。监听或执行器失败时进程以 1 退出，命令参数无效时以 2 退出。省略参数会持续服务。当前版本没有向服务传递操作系统停止通知的标准库接口，部署时不能假定发停止信号会完成在途请求。

## 自动复验

在仓库根目录运行 `python3 test/countd_service.py --exe /path/to/bit`。客户端与服务分属独立进程。测试在空缓存和临时目录里用项目原锁做检查和离线构建，再运行 JIT 与原生程序的 `-O0`、`-O2`。七个连续连接覆盖空流、分段二进制输入、大小边界、两种超限、超时以及错误后的恢复，最后应得到 `STOP 7 3`。加 `--observe-stop` 可在 POSIX 系统观察原生服务收到 SIGTERM 后的实际结果。

本例是串行处理的本机服务。三秒从接受连接后计算，不保证排队时间、并发吞吐或公网部署行为。[适用场景和后续任务](../../docs/design/sunbit-0.1-workloads.md)
