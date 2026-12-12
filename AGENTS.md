# OrderBoard 开发偏好

- 功能或体验优化完成后，默认运行测试、重新打包、更新 /Applications/OrderBoard.app 并重启，确认新版已运行。重启前保护未保存内容。
- 回复简短直接，只保留必要结论和关键时间。

## Git 提交

- 开始前查看 `git status --short`，保留已有改动。只暂存本次任务相关的文件或代码块。
- 每个独立功能或修复验证通过后默认单独本地提交。提交前检查 `git diff --cached` 和 `git diff --cached --check`。
- 提交标题用类型和中文摘要，例如 `fix: 修复拖动订单后阶段未刷新`。常用类型为 feat、fix、refactor、test、docs、chore。
- 完成后简报提交短哈希和验证结果。未经明确要求不推送远程。
