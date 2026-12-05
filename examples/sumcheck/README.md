# sumcheck

用 Sunbit 校验发行流程生成的 `SHA256SUMS`。把清单与要校验的下载文件放在同一目录。在本工程目录中用包含 `sha256` 标准库的工具链离线构建。

```sh
bit build --locked --offline -O2 -o sumcheck
./sumcheck "/path/to/release files/SHA256SUMS"
```

如果只下载了一个平台，用已有的 `sumcheck` 按清单中的完整文件名选择该归档。例如在下载目录中运行以下命令，成功时只输出该文件的 `: OK`。

```sh
sumcheck --only sunbit-snapshot-b1050d5-macos-arm64.tar.gz
```

也可使用 `sumcheck --only NAME /path/to/SHA256SUMS`。如果清单本身名为 `--only`，用 `./--only` 指定它。名称按原始字节精确匹配，区分大小写，带空格时用引号括起。工具先解析整份清单，再打开唯一匹配的文件。省略 `--only` 时逐项校验完整清单。旧工具若在 `--help` 中仅显示 `[MANIFEST]`，需要从本工程源码重建才能使用选择功能；验证首次下载的工具链也可以使用系统校验命令。

Windows 上使用 `bit.exe` 和 `sumcheck.exe`。可以把编译好的程序移到其他目录，或用 `bit run --locked --offline -- MANIFEST` 直接运行。省略参数时读取当前目录的 `SHA256SUMS`。显式给出清单路径时，其中的文件名一律相对**清单所在目录**解析。参数中的 `/` 和 `\` 都表示目录分隔符，有盘符时请用完整路径，如 `D:\downloads\SHA256SUMS`。

每行依次为 64 个十六进制字符、一个空格、一个模式字符和完整文件名。模式字符可以是空格或 `*`，两种模式都按原始字节读取归档。文件名须为同目录下的单个 UTF-8 名称，可包含起始和中间空格。名称最多 8126 字节，非法 UTF-8 会报告格式错误。为让同一清单在各平台指向同一文件，拒绝尾部空格或点、ASCII 控制字符、Windows 禁用字符及设备名（如 `NUL`、`COM1` 和 `LPT².zip`）。旧清单若使用这些名称，请先重命名文件再生成清单。支持 LF、CRLF 及末行省略换行；清单至少包含一条记录，每条最多 8192 字节（另计换行符）。空白行也会报告行号。这个格式对应发行任务在一个目录生成的未转义清单。[清单生成步骤](https://github.com/gfushilu07-arch/sunbit/blob/ea3d70419686a5196815f6f009327c108162391d/.github/workflows/release.yml)

| 退出码 | 含义 |
| --- | --- |
| 0 | 所选文件的 SHA-256 匹配。完整校验时每个文件都须匹配。 |
| 1 | 文件打不开、读取或关闭失败或摘要不匹配。对应文件输出 `文件名: FAILED`，I/O 错误还会写入 stderr。`--only` 指定的名称未列入清单时，在 stderr 报告缺少的名称。 |
| 2 | 参数、清单格式、清单 I/O 出错，或刷新标准输出时收到写入错误。格式错误在 stderr 给出清单路径和行号；所选名称在清单内重复也属于格式错误，即使两个摘要相同。 |

完整校验按清单顺序检查所有可解析的记录。单文件校验遇到格式错误时返回 2。每次最多读 64 KiB 归档数据，清单每次读 8 KiB，遇到超长行后会跳到下一行继续。可在仓库根目录运行 `python3 test/sumcheck_cli.py --exe /path/to/bit` 复验。对照系统工具时，先在清单目录执行 `shasum -a 256 -c SHA256SUMS`（macOS）或 `sha256sum -c SHA256SUMS`（Linux）。
