---
name: sunbit-language-change
description: 在 Sunbit 仓库设计、实现或评审语言语义、编译器、运行时和标准库契约变更时，定位负责的编译阶段，选择规范用例并核对 JIT 与原生行为。
---

# Sunbit 语言变更

从仓库根目录工作。先按 `AGENTS.md` 做同类实现调研。读 `docs/goose_spec.md` 的对应条款、`docs/implementation.md` 对应阶段和相邻测试。写出用户可观察的变化，如源码能否通过检查、输出字节、诊断位置或 C 接口布局。若规范与实现不同，标明现行行为和拟采纳的行为。

| 变化 | 从哪里跟踪 | 在哪里验证 |
| --- | --- | --- |
| 语法或名称解析 | `src/parser.h`、`src/resolve.h`；有新语法时查看 formatter 和编辑器语法 | `test/syntax/`、`test/errors/`；变动影响的格式化、Tree-sitter 或 LSP 用例 |
| 类型、引用根、收缩规则 | `src/typecheck*.h`，先定位相邻规则与诊断 | `test/typing/`、`test/lifetimes/`、`test/errors_tc/`；为应当通过和应当拒绝的边界各选一个例子 |
| 代码生成、优化、布局 | 从 `src/main.cpp` 的 pass 顺序追到 `src/optimize*.h`、`src/bce.h` 或 `src/codegen*.h` | `test/codegen/`、`test/optimizer/`、`test/storage/`；比较 -O0 和 -O2 的实际结果 |
| OS 或标准库契约 | `stdlib/` 的公开接口，必要时跟到 `src/runtime/` | `test/stdlib/` 或对应平台测试；修改运行时后从仓库根目录执行 `<本次构建的编译器> --gen-runtime-header` |

使用正在验证的编译器执行 `check`、`run` 和 `build` 中适用的命令。可运行的回归比较 stdout、stderr、退出码；应被拒绝的程序核对报错阶段与预期诊断。语义修复只调整对应的已知失败标记。按 `docs/testing.md` 和 `.github/workflows/ci.yml` 选择后续验证，报告实际执行的平台和后端。
