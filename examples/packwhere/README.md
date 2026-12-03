# packwhere

在多个 Git v2 包索引中查找一个完整对象名。按参数顺序输出每个命中的索引路径、制表符和对象在对应 pack 中的十进制偏移。可用于查找同一个对象在哪些 pack 中有副本。所有输入索引使用同一种对象格式，由 40 位或 64 位十六进制对象名决定。

从本工程目录构建，传入对象名和一个或多个索引。

```sh
bit build --locked --offline -o packwhere
./packwhere "$oid" /path/to/objects/pack/*.idx
```

退出码 0 表示有命中，1 表示没有命中，2 表示参数、索引或 I/O 错误。如果后面的索引损坏，前面已经输出的结果仍可读取。对象和索引校验和的完整性可用 `git verify-pack` 检查。[Git 索引格式](https://git-scm.com/docs/gitformat-pack) · [共享读取库](../packidx/packindex/packindex.goose)

本目录自带路径依赖的工程清单。要生成带有独立 Git 历史和缓存、按版本号依赖 `packindex 1.0.0` 的工程，可使用仓库的初始化脚本。[独立工程用法](../../docs/design/sunbit-project-packages.md#两个独立消费工程与共享版本)
