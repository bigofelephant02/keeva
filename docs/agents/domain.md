# 领域文档

本文件规定各工程 skill 在探查代码时如何使用本仓库的领域文档。

## 探查前先读

- 根目录的 **`GLOSSARY.md`**。
- **`docs/adr/`**：读与本次工作区域相关的 ADR。

这些文件不存在时，**直接继续**。不提示缺失，不建议预先创建。`/domain-modeling` skill（经 `/grill-with-docs` 和 `/improve-codebase-architecture` 调用）在术语或决策确定时按需创建它们。

## 文件结构

本仓库是单上下文：

```
/
├── GLOSSARY.md
├── docs/adr/
│   ├── 0001-<decision>.md
│   └── 0002-<decision>.md
├── crates/
├── apps/desktop/
└── legacy/        # 旧实现，只读
```

## 使用术语表的用词

输出中出现领域概念时（issue 标题、重构方案、假设、测试名），使用 `GLOSSARY.md` 定义的术语。不使用术语表明确排除的同义词。

需要的概念不在术语表中时，说明两种情况之一：你在造项目不用的词（重新考虑），或术语表确有缺口（记下来交给 `/domain-modeling`）。

## 写明 ADR 冲突

输出与已有 ADR 冲突时，明确写出冲突，不静默覆盖：

> _与 ADR-0007（<决策名>）冲突，但值得重新讨论，因为……_
