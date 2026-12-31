# R5 人工验收清单（用户桌面签字）

以下项目在隔离自动化环境中**不代表真实桌面结论**，必须由用户在自己的 Windows 桌面
复验并签字。自动化已覆盖的项目（隔离 provider、隐藏窗口 smoke、回放对照）见
`docs/R5/README.md` 与 `docs/R5/PERFORMANCE.md`。

## A. 第一阶段验收（R5A）

已发出 `READY_FOR_R5A_MANUAL_TEST`：

- Release exe：`C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe`
- 人工副本：`C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\manual\pendulum-r5a.cmeasure`
- Win+R 命令：

```text
"C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe" "C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\manual\pendulum-r5a.cmeasure"
```

最短步骤：把 `t1a = 25.30 ± 0.10 s` 改为 `24.30` → 等待右侧灰色提示更新为
`(24.30 ± 0.10) s`、状态栏“计算完成：43 项成功” → Ctrl+Shift+S 另存副本 → 关闭重开副本
内容一致。

| 项 | 结果（通过/失败/备注） |
| --- | --- |
| 打开真实 `pendulum-r5a.cmeasure` 显示 45 块 | |
| 修改 `t1a` 后共享内核重算，右侧灰色提示更新 | |
| 另存副本、关闭重开一致 | |

## B. 输入与系统剪贴板（真实桌面）

| # | 操作 | 预期 | 结果 |
| --- | --- | --- | --- |
| B1 | 在代码块编辑器用微软拼音输入中文注释 | 组合过程正常，提交后进入源码一次撤销可回退 | |
| B2 | 选中代码片段 Ctrl+C，在另一程序 Ctrl+V | 粘贴得到选中片段（不包含右侧灰色提示） | |
| B3 | 另一程序复制文本，回应用 Ctrl+V | 按焦点粘贴到当前编辑器光标处 | |
| B4 | 选中片段 Ctrl+X，再 Ctrl+V | 剪切后可在原位置粘回，撤销栈正确 | |
| B5 | Win+V 打开系统剪贴板历史 | 能看到并粘贴刚才复制/剪切的文本 | |
| B6 | 无选区按 Ctrl+C | 剪贴板内容不被清空，状态栏提示“没有选区，剪贴板保持不变” | |
| B7 | 在文本块/公式块中确认普通字符、空格不触发应用快捷键 | 仅编辑文本 | |

## C. 文件对话框与文档保护

| # | 操作 | 预期 | 结果 |
| --- | --- | --- | --- |
| C1 | Ctrl+O 打开 `.cmeasure` | 原生打开对话框，取消不改变当前文档 | |
| C2 | Ctrl+S 保存现有文件，Ctrl+Shift+S 另存为 | 临时文件原子替换；保存后标题/状态去掉未保存标记；失败保留原件与 dirty | |
| C3 | 修改后不保存直接关闭 | 出现关闭保护确认，取消保持打开 | |
| C4 | 从资源管理器拖入 `.cmeasure` 到窗口 | 打开文档；有未保存修改时先保护 | |
| C5 | 导入 CSV 后按 Esc 取消 | 不写入数据集、不改文档 | |
| C6 | 导入非法单元格数据 | 显示“第 行 第 列数据非法”并阻止应用 | |
| C7 | 导出图表 SVG/TikZ/LaTeX 报告 | 原生保存对话框写出文件，可被外部程序重读 | |

## D. 窗口、多屏、DPI 与布局

| # | 操作 | 预期 | 结果 |
| --- | --- | --- | --- |
| D1 | 调整窗口大小到窄窗（约 460×360） | 工具栏折两行、侧栏折叠、正文/图表不被遮挡，可滚动 | |
| D2 | 最大化、最小化后恢复、拖动到副屏 | 正文布局与鼠标命中一致，重绘正常，不忙等 | |
| D3 | 在 100%/150%/200% DPI 屏幕间移动窗口 | 文字与命中、提示对齐，不模糊不错位 | |
| D4 | 重启应用 | 恢复上次窗口位置/尺寸/最大化状态与主题/字号/滚动设置 | |
| D5 | 手动破坏 `%LOCALAPPDATA%\CairnMeasureR5\settings.json` 后启动 | 回落默认设置，应用可正常打开 | |

## E. 工作表、公式与补全（视觉/交互）

| # | 操作 | 预期 | 结果 |
| --- | --- | --- | --- |
| E1 | 公式块输入 `$a^2+b^2=c^2$` 与 `y=\frac{x^2}{a_n}` | 行内/独立公式由 MathJax 渲染，主题切换不变形且不重复请求 worker | |
| E2 | 公式块输入坏 TeX `\frac{1}{` | 保留旧预览或显示错误徽标；不崩溃；状态显示 stale | |
| E3 | 临时设置 `CAIRN_NODE` 为不存在路径启动 | 明确显示原生公式降级提示，状态不报告 MathJax 通过 | |
| E4 | 在代码块输入 `cov(`/`corr(`/`unc(` 与 `fitnl[` 内参数 | 补全/参数候选来自外部 catalog；Esc 关闭、上下选择、确认插入可单次撤销 | |
| E5 | 菜单/工具栏中不可用命令（如无选区复制） | 置灰且点击无效果 | |
| E6 | 点击错误提示区 | 光标跳到诊断行列；Ctrl+D 展开/收起当前块详情 | |

## F. 图表与拟合（真实鼠标）

| # | 操作 | 预期 | 结果 |
| --- | --- | --- | --- |
| F1 | 打开 `poles.cmeasure` 图表，滚轮 | 普通滚轮翻页，不误缩放 | |
| F2 | Ctrl+滚轮围绕指针缩放、拖动平移、双击复位 | 坐标域/曲线/误差棒/断段同步更新 | |
| F3 | 图表控件点击系列●/○、散点、残差、复位 | 隐藏/显示系列同步影响导出与残差显示 | |
| F4 | 打开 `fitnl.cmeasure`、`nist-misra1a.cmeasure`、`r33-spectra.cmeasure` | 参数、初值来源、边界、权重、残差、叠加曲线正确显示 | |
| F5 | 单峰 `peaks=1` 与 `max_iter=1` 失败 | 单峰显示 3 条曲线；失败保留原始诊断且不显示伪造曲线 | |

## G. 签字

| 角色 | 姓名 | 日期 | 结论（可交付试用 / 功能达标 / 可替换旧前端） |
| --- | --- | --- | --- |
| 用户 | | | |
| 复核 | | | |

说明：功能可试用、性能达标、可替换旧前端分别判定；本 R5 停在 R6 前，不删除或替换现有
Web/旧前端。
