# 用候选工具链构建 bytecount

`bytecount FILE` 启动一个工作线程读取文件，把字节数发给主线程。它每次处理一个文件。样本 `fixtures/sample.txt` 含两个 LF 换行符，共 11 字节。清单将 `counter` 列为应用依赖，将测试的参考结果放在仅测试可见的 `oracle` 包里。

## 自动复验

在 Sunbit 仓库根目录，把下面的路径换成已解包的候选 `bit`。Windows 使用 `python` 和 `bit.exe`。需要 Python 和本机原生 C 工具链。

```sh
python3 test/candidate_bytecount.py --exe /path/to/bit --expect-version snapshot-9e1eecd
```

脚本在独立临时目录中运行 `bit init`，写入本例的源码和清单，用空缓存离线生成锁，并与随例保存的 [bit.lock](bit.lock) 逐字节比较。然后执行 JIT 和原生测试，离线构建独立程序，并在工程外用二进制输入检验计数。两次故意写错的源码只存在于临时目录中。脚本分别检查诊断、退出码以及锁文件，恢复源码后再做一次检查。

## 写这个工程时遇到的问题

第一次把读取循环拆到普通函数时，写了 `fn scan(reader: const file::Reader&)`。候选在这个形参处报错，说明宿主资源不能这样借用。应用可以把 Reader 传给标准库的 `file::read_into` 做短借用。要让自己的辅助函数负责整个读取过程，可像 [finish](counter/counter.goose) 一样声明 `reader: linear file::Reader`，由调用者写 `finish(take reader)`，接收方在结束时关闭一次。

自动测试会在调用 `finish(take reader)` 之后增加一行 `file::close(take reader);`。编译器指出第二次使用的位置，并报告前次移动和最初获得 Reader 的位置。去掉多余的关闭即可。另一次测试让生产入口导入 `oracle`，编译器会指出哪个测试专用包被误用了。

## 2026-12-09 实测

使用[同一批候选下载件](https://github.com/gfushilu07-arch/sunbit/actions/runs/48226504386)，提交为 `9e1eecdd638ba20594fd3359f04bc5918fa5b716`。归档摘要见[候选记录](../../design/sunbit-project-packages.md#snapshot-9e1eecd-四平台候选验收)。首次开发在 macOS arm64 的仓库外目录完成，再以同一份工程自动复验。

| 实际运行环境 | JIT 工程测试 | 原生工程测试 | 离线成品读取样本 | 重复移动及生产导入测试包 |
| --- | --- | --- | --- | --- |
| macOS arm64 | 1 通过 | 1 通过 | 11 字节 | 均退出 1 |
| macOS x64（Rosetta） | 1 通过 | 1 通过 | 11 字节 | 均退出 1 |
| Ubuntu 22.04 x64（WSL） | 1 通过 | 1 通过 | 11 字节 | 均退出 1 |
| Windows x64（MSVC） | 1 通过 | 1 通过 | 11 字节 | 均退出 1 |

四个目标均正确处理了长度为 0、1、4096、4097、8195 的二进制文件，以及中文和空格文件名。缺少文件退出 1，缺少参数退出 2。全部运行保留了同一份锁，SHA-256 为 `a49d1f301ef553299f49249001b426463edeee39c8e1820526e3543606343dac`。这是 [SUNB-7](https://multica.ai/sunbit/issues/01a25588-c334-7ea7-b356-88eb6380a810) 的自动试验记录。M1 的签收记录保持独立。
