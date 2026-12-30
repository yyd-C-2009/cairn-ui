# Cairn UI R1

先读 CONTRACTS.md 和 TASKS.md 对应编号。每个实现者只写自己 modules/ 下的一个小写任务目录，包含 moon.pkg、源码、独立测试、REPORT.md。禁止改公共契约、依赖其他任务、接线、改 Cairn-Measure、推送或合并。worker 不提交。只有父会话或 DSH 独立会话可在审查后对当前工作区的指定目录本地提交。禁止 git add . 。

使用 MoonBit native，Windows API 可用 C/C++ FFI。不得假设安装额外第三方库。测试使用本地模拟对象或 contracts、mocks，不依赖未完成模块。每个包必须有实际可执行测试。运行 moon check --target native 和 moon test --target native modules/b01（换为自己编号）。报告列出公开接口、命令与真实结果、未测项、资源释放、接线要求。不能执行命令时交父会话复验，不编造成功。契约阻塞写进本模块 REPORT.md，停止受阻部分。
