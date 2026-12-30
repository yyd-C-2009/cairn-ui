# Cairn UI

Windows / MoonBit native。当前为 R0 开发骨架，没有 GUI 可执行程序。运行 moon check --target native、moon build --target native、moon test --target native 验证公共包。

MoonBit365 打开主目录，交给父会话执行 MOON365.md。DSH 也打开主目录，由一个父会话执行 DSH.md，调度六个独立工作树。任务清单见 TASKS.md。所有任务以 r0-base 为共同基线。只有通过独立验收的模块才进入 integration/r1，集中接线时再验证实际设备、绘制、事件与帧时序。
