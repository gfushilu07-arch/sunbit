# packidx

`packidx INDEX OBJECT_ID [OBJECT_ID ...]` 在一个 Git v2 单包索引（`.idx`）中查找对象，按参数顺序输出对象在对应 `.pack` 文件中的十进制字节偏移。适用于完整的 SHA-1 或 SHA-256 对象名，同次查询的对象名须等长，十六进制大小写均可。

下例在解包后的工具链根目录使用 POSIX shell，`repo` 指向一个已有 pack 的 Git 仓库。在 Sunbit 源码树的根目录复验时，将 `./bit` 换成本次构建的 `build/bit`。Windows 原生程序的文件名为 `packidx.exe`。

```sh
./bit build --locked --offline -O2 --project examples/packidx/bit.project -o rebuilt-packidx
repo=/path/to/packed/repository
set -- "$(git -C "$repo" rev-parse --path-format=absolute --git-path objects/pack)"/pack-*.idx
idx="$1"
read -r expected oid <<EOF
$(git -C "$repo" show-index < "$idx" | awk 'NR == 1 { print $1, $2 }')
EOF
./rebuilt-packidx "$idx" "$oid"
printf 'Git: %s\n' "$expected"
```

示例自带的 `bit.lock` 记录了路径包 `packindex`。把工具链目录加入 PATH，在示例目录中运行 `bit build --locked --offline -O2 -o rebuilt-packidx` 会读取同一份锁。文件模式可使用 `bit build --offline -O2 main.goose -o rebuilt-packidx`。

批量输入使用 `packidx INDEX --stdin sha1` 或 `packidx INDEX --stdin sha256`。每行一个完整对象名。程序验证一次索引，每读完一行就输出并刷新该行结果，管道保持打开时也能读到回复。LF、CRLF 和没有终止换行的末行均可使用。空输入会校验索引并返回 0。空行、长度错误或非十六进制字符会报告行号并返回 2，已写出的结果保留。未命中的行输出 `-` 并继续，正常读完后返回 1。

```sh
format=$(git -C "$repo" rev-parse --show-object-format)
git -C "$repo" show-index < "$idx" | awk '{print $2}' | ./rebuilt-packidx "$idx" --stdin "$format"
```

全部命中返回 0。某个对象未命中时，该行输出 `-`，其余对象照常查询，最终返回 1。参数、索引或 I/O 错误返回 2，原因写入 stderr。程序把索引读入内存，先检查文件头、表长、对象名顺序、分桶计数和 64 位偏移表引用，再对每个对象做二分查找。它读取索引记录的偏移。需要核验索引尾部摘要和对应包内容时可运行 `git verify-pack`。[Git 索引格式](https://git-scm.com/docs/gitformat-pack) · [Git 完整性校验](https://git-scm.com/docs/git-verify-pack)

命令行入口在 `main.goose`。源码包 `packindex/packindex.goose` 的 `open` 验证结构并返回借用原始字节的视图，`find_offset` 接受已验证的视图和二进制对象名。仓库内的路径依赖随 Sunbit 提交一起固定。包单独存入 Git 时，可将入口中的 `"./packindex"` 替换为带完整提交号的 Git URL，先执行 `bit fetch main.goose`，之后可用 `bit build --offline main.goose` 重建。[源码包约定](../../docs/packages.md)

运行 `python3 test/packidx_cli.py --exe build/bit` 可以复验两个哈希格式、普通及 64 位偏移、错误输入和依赖升级。测试只在临时目录建立 Git 来源，移走来源后分别复验新旧提交，并离线构建 `packidx` 与 `logq`。若传递依赖要求另一提交，编译器按现有包规则报告两个版本，使用入口指定的版本。[集成测试](../../test/packidx_cli.py)
