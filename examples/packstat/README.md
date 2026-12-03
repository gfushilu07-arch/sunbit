# packstat

用 Sunbit 检查单个 Git v2 包索引的结构，列出对象数、64 位偏移表的条目数和索引字节数。可用它确认一次 repack 后生成的索引规模。对象格式随 Git 仓库，可用 `git rev-parse --show-object-format` 查询。

在本工程目录运行以下命令。工具链为 `snapshot-ea3d704` 或后续兼容版本。

```sh
bit build --locked --offline -o packstat
./packstat sha1 /path/to/pack.idx
```

正常退出码为 0，用法、输入或输出错误为 2。`wide_offsets` 统计索引选择用 64 位表示的偏移，Git 也可以把较小的偏移放入这张表。对象数据与尾部校验和可另用 `git verify-pack` 核验。[共享读取库](../packidx/packindex/packindex.goose) · [Git 索引格式](https://git-scm.com/docs/gitformat-pack)

本目录自带路径依赖的工程清单。要生成带有独立 Git 历史和缓存、按版本号依赖 `packindex 1.0.0` 的工程，可使用仓库的初始化脚本。[独立工程用法](../../docs/design/sunbit-project-packages.md#两个独立消费工程与共享版本)
