# 仓库协作规则

- 代码中新增或修改的注释使用中文，包括文档注释。
- Git 提交信息遵循 [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/)。首行格式为 `type: 中文标题`，可选范围写成 `type(scope): 中文标题`。中文描述写在正文中，与首行之间空一行。
  - 按变更内容选择小写英文 `type`，例如新功能用 `feat`、缺陷修复用 `fix`、文档修改用 `docs`、重构用 `refactor`、测试用 `test`。
  - 无范围标题示例为 `docs: 更新开发说明`。
  - 带范围的完整示例

    ```text
    fix(player): 修复切歌卡顿

    避免切换曲目时重复加载音频。
    ```
- 首次向仓库提交 PR 时，先检查贡献者的 GitHub 用户名是否已在 `lib/features/account/about_panel.dart` 的 `_contributors` 列表中；若尚未加入，按 `README.md` 的「新贡献者留名」规则在同一个 PR 里将其（不带 `@`）追加到列表末尾，并保持原有条目顺序不变。
