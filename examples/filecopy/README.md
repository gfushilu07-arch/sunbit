# filecopy

将源文件的二进制内容复制到一个新文件。用支持 `io::create_new` 和 `io::write_at` 的 Sunbit 工具链，在本目录执行以下命令。

```sh
bit build --locked --offline -o filecopy
./filecopy input.bin new.bin
```

Windows 可执行文件名为 `filecopy.exe`。也可用 `bit run --locked --offline -- input.bin new.bin` 运行。源文件、目标文件均相对调用目录解析。

目标已存在时退出 1，保留原字节。同名、硬链接和指向已有文件的符号链接都受排他创建保护。空源文件会创建空目标。成功时退出 0，无输出。参数错误时退出 2。

工具每次最多读 4096 字节。一次写入只完成部分数据时，继续写该块剩余的字节。错误或取消后保留新文件，stderr 报告宿主已确认的连续字节数。如果本次写入的进度未知，还会报告未确认范围的长度。成功表示操作系统已确认写入，程序没有请求断电持久化。

从仓库根目录运行 `python3 test/filecopy_cli.py --exe /path/to/bit` 可以复验排他创建、逐字节复制、短写、取消和关闭次数。
