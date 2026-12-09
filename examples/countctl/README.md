# countctl 文件字节计数客户端

`countctl PORT FILE` 把一个二进制文件发给本机 IPv4 回环地址上的 [countd](../countd/README.md)。服务端回复的字节数与文件一致、且回复恰好在四字节后结束时，客户端才打印十进制计数并以 0 退出。输入文件可以为空，最大为 65,536 字节。标准输出可直接用于脚本。

## 用两个终端试运行

在仓库根目录，用 [`snapshot-cad2e06` 的工具链](https://github.com/gfushilu07-arch/sunbit/actions/runs/48299809995) 或包含相同接口的源码工具链运行以下命令。`countctl` 源码在当前仓库；上述历史归档内只有服务端。把解包目录加入 PATH，并保留其中的标准库。

在第一个终端启动一次性服务。

```sh
bit run --project examples/countd/bit.project --locked --offline -- 1
```

在第二个终端创建三字节文件，将下例的 `12345` 换成服务端输出的 `READY` 端口。

```sh
printf abc > request.bin
bit run --project examples/countctl/bit.project --locked --offline -- 12345 request.bin
```

Windows PowerShell 可用 `[IO.File]::WriteAllBytes("$PWD/request.bin", [byte[]](97,98,99))` 创建相同文件，再执行同一条 `bit run` 命令。客户端应打印 `3`，服务端应打印 `STOP 1 0`。需要独立可执行文件时，运行 `bit build --project examples/countctl/bit.project --locked --offline -O2 -o countctl`，Windows 输出名用 `countctl.exe`。

## 输入、输出和错误

- 客户端在连接前读取并关闭输入文件，读到第 65,537 个字节即拒绝。读取失败或文件超限不会占用服务端的连接名额。
- 每次最多发送 4,096 字节，按实际写入量推进。发送结束后只关闭写端，继续读取四字节大端计数，允许回复分段到达。服务端返回拒绝标记、错误计数、多余字节或提前关闭时，命令向标准错误报告原因并以 1 退出。
- 整个网络操作共用五秒期限，包括连接和等待回复结束。超时或网络错误时退出 1，不自动重试。文件读取发生在计时之前。参数无效退出 2。`--help` 退出 0。

## 设计和复验

[SUNB-26](https://multica.ai/sunbit/issues/01a25aea-b8d1-77c1-9396-f52e1b53b5d5) 沿用 [OpenBSD 7.7 nc 的 `-N` 行为](https://man.openbsd.org/OpenBSD-7.7/nc.1)，让服务端从写半关闭识别请求边界。[Go 1.25 的 `io.ReadFull`](https://github.com/golang/go/blob/go1.25.0/src/io/io.go) 将定长数据收齐与传输分片分开。countd 协议还要求四字节后紧接 EOF，因此客户端会多读一次，并对整个交换设置期限。实现只依赖 Sunbit 的标准库。

在仓库根目录运行 `python3 test/countctl_cli.py --exe /path/to/bit`。测试从空缓存离线构建独立客户端和服务端，并用另一个可控制回复的 TCP 对端检查载荷字节、分段、截断、多余字节、拒绝标记和超时。
