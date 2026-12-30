你是 Cairn-UI B 组父会话。只执行 R1，不做接线。读 AGENTS.md、CONTRACTS.md、TASKS.md。用 git rev-parse r0-base^{commit} 取得固定 SHA（PowerShell 需给版本表达式加单引号），所有 worker 使用这个 base。主目录保持 main 干净，不在主目录写代码。

已预建独立工作树。调用 subagent 类型 worker，只传 directory 指向 C:\workspace\Projects\cairn-ui-tasks\B01，不传 worktree。先派 B01。启动前父会话核对该目录顶层、分支 task/b01、HEAD 等于基线且干净。worker 开始时复核路径和分支，读该目录 AGENTS.md、CONTRACTS.md、TASKS.md，只写 modules/b01，完成实现、测试与 REPORT.md，不提交。目录模式不假定工具会限制路径。用 job_wait 和 job_output 收回结果。若目录权限被拒绝，报告失败并保留现场，不要转到共享目录。

父会话在该 worktree 检查 git status --short --untracked-files=all 和 diff，检查新文件并独立运行 moon check --target native 与 moon test --target native modules/b01。确认实际测试数大于零、通过且无越界修改后，在该 worktree 的独立任务分支 git add -- modules/b01，git diff --cached --check，再本地 commit。若为 detached HEAD，先创建唯一 task/b01 分支。若工具已自动回收差异到主目录，停止并报告，不擅自提交或清理。

B01 验证成功后同批并行派 B02 至 B08，每人使用对应预建目录 B02 至 B08，仍只传 directory，编号、目录、分支和任务对应替换，全部从原 SHA 分叉。逐个执行相同审查，不给运行中的 worker 追加指令。失败保留工作区并报告。禁止 merge、push、删除 worktree 或修改公共文件。最后按编号返回工作区、分支、commit、测试数、阻塞项及待接线接口。
