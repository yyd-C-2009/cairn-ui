# DSH 父会话 · Cairn UI R1

在 C:\workspace\Projects\cairn-ui 的 main 读取本文件、AGENTS.md、CONTRACTS.md、TASKS.md。你负责 A01–A06 的分派、验收与独立本地提交。主目录只读，不碰 B 组，不做模块接线、合并、推送或清理工作树。子工作树中的 DSH.md 属于旧版独立会话说明，不向子任务转交该文件。父会话必须在派工消息里直接写明 worker 不提交。

## 调度

以 git rev-parse 'r0-base^{commit}' 为基线。使用当前 DSH 实际提供的多智能体工具，将每个子任务绑定到下表已有工作树。不要另建分支、共享可写目录或套用其他客户端的工具参数。派工前逐个核对 git -C <目录> rev-parse --show-toplevel、branch --show-current、rev-parse HEAD、status --porcelain --untracked-files=all。已完成的提交只审查，不重派。有未提交工作、已有活动任务、目录或分支异常时跳过该项并报告，继续其余任务。

| 任务 | 绝对目录 | 分支 | 唯一可写源码目录 |
|---|---|---|---|
| A01 | C:\workspace\Projects\cairn-ui-tasks\A01 | task/a01 | modules/a01/ |
| A02 | C:\workspace\Projects\cairn-ui-tasks\A02 | task/a02 | modules/a02/ |
| A03 | C:\workspace\Projects\cairn-ui-tasks\A03 | task/a03 | modules/a03/ |
| A04 | C:\workspace\Projects\cairn-ui-tasks\A04 | task/a04 | modules/a04/ |
| A05 | C:\workspace\Projects\cairn-ui-tasks\A05 | task/a05 | modules/a05/ |
| A06 | C:\workspace\Projects\cairn-ui-tasks\A06 | task/a06 | modules/a06/ |

先让 A01 子任务核对路径、分支和模块读写权限。确认隔离生效后，按实际并发上限派发余下五项，无需等 A01 实现结束。若没有中途反馈，先用短任务验证目录访问。不能绑定工作目录时，尝试明确指定绝对路径、所有命令显式切换到该路径并复核；若仍不能隔离，停止受影响任务并报告。不得让多个任务在 main 写代码。

## 派工模板

将下文占位符替换为表中实际值，并附 TASKS.md 的对应任务全文。

你是 <任务> worker。仅在 <绝对目录> 工作，每次运行命令先确认当前工作树根和 <分支>。只读 AGENTS.md、CONTRACTS.md、TASKS.md、contracts 和 mocks 作为公共参考。只修改 <唯一可写源码目录> 下的实现、包配置、测试和 REPORT.md。允许本工作树的正常构建产物。不要执行旧版 DSH.md，不提交、不暂存、不派子任务、不接线。使用独立夹具，运行 moon check --target native 和 moon test --target native <模块目录>。报告变更、测试计数、硬件实测与模拟的区别、资源释放及未验证项。遇阻保留现场，返回原因。

## 父会话验收

每项完成后在对应工作树检查分支和基线是否改变，检查 git status --short --untracked-files=all、git diff、git diff --cached 和新增文件。越界改动、意外暂存或未授权提交均保留现场并报告。独立复跑检查和模块原生测试，要求真实测试数大于零且全部通过。审查 FFI 所有权、线程边界、异常释放和任务验收项。硬件未验证须明确列为待验，不能声称硬件通过。

仅在审查通过的对应工作树执行 git add -- <模块目录>，核对 git diff --cached --name-only 和 git diff --cached --check，再 git commit -m "feat(<编号>): <实际内容>" -- <模块目录>。复核 HEAD、提交范围及工作区状态。父会话无权提交时保留未提交改动并报告。最后按编号汇总目录、分支、SHA、测试、阻塞及待接线接口。不要改写共享任务表。
