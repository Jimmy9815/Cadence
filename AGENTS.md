# Cadence 开发偏好

- 功能或体验优化完成后，默认运行测试、重新打包、更新 `/Applications/Cadence.app` 并重启，确认新版已运行。重启前保护未保存内容。
- 回复简短直接，只保留必要结论和关键时间。

## 构建与测试

- 后端与前端测试（默认在仓库根目录执行）：
  ```bash
  (cd mygo && go test -race -count=1 ./... && bun run typecheck && bun test)
  ```
- 重新打包并安装到 `/Applications/Cadence.app`：
  ```bash
  bash scripts/build_app.sh --install
  ```

## Git 提交

- 开始前查看 `git status --short`，保留已有改动。只暂存本次任务相关的文件或代码块。
- 每个独立功能或修复验证通过后默认单独本地提交。提交前检查 `git diff --cached` 和 `git diff --cached --check`。
- 提交标题用类型和中文摘要，例如 `fix: 修复拖动订单后阶段未刷新`。常用类型为 feat、fix、refactor、test、docs、chore。
- 每次开发完成后，运行上述测试并通过后自动按规则提交，并用 `git push -u origin HEAD` 推送当前分支到 GitHub。
- 推送后核对远程分支与本地提交是否一致，简报短哈希、测试和同步结果。推送失败时保留本地提交并说明原因，不强制推送。
