# B01 响应式状态（Signal / Computed / Effect）R3.1.1 整改报告

## 范围、输入规模与约束

本次 R3.1.1 只修改 `modules/reactive/`：

- 修改 `modules/reactive/runtime.mbt`：邻接数组 + 反向位置索引、墓碑与批量压缩、版本戳读去重、显式栈通知与上游刷新、pending 墓碑化。
- 修改 `modules/reactive/reactive_test.mbt`：原 12 条断言原样保留，追加 10 条黑盒测试（长链、通知顺序、星形、换边、墓碑保序、嵌套读去重、反馈环、dispose、批内移除队列）。
- 新增 `modules/reactive/runtime_wbtest.mbt`：4 条白盒访问/比较计数规模测试。
- 未修改 `modules/reactive/pkg.generated.mbti`（公共接口与布局无差异）、`moon.pkg` 或其他目录；未修改公共契约。

规模与调用约定：

- 输入规模：`V` 个节点（Signal / Computed / Effect），`E` 条有向依赖边（observer -> source）。节点 id 为稠密 `Int32`，边数组为 `Int32`；本模块不另设硬上限，受 `Int32` 下标和可用内存限制。UI scope 为单线程图。
- 调用频率：`track_read` 在 computed/effect 求值期间每次读源调用；`notify_observers` 在有效 `Signal::set` 或 computed 版本变化时调用；批处理内 flush 推迟到最外层 batch 结束，最多 256 波（原语义保留）。`probe` 计数器仅供白盒规模测试，默认单线程维护，不改变公共行为。
- 顺序与稳定性：源按首次读取顺序保存，观察者按订阅建立顺序保存；墓碑删除与批量压缩保持所有存活项的插入顺序；通知使用显式 DFS 栈精确复刻原递归先序；pending 效果数组按通知入队顺序执行，批内 dispose 以墓碑跳过而不打乱其余顺序。
- 算法适用范围：本包是动态依赖图，适用“脏子图传播 + 邻接数组 + 反向位置索引 + 墓碑/批量压缩 + 版本戳去重”。不涉及字符串匹配、文本差分或流式算法（不适用 KMP/AC/后缀自动机）；不做每次全图拓扑排序，也不为单次边更新引入平衡树或哈希容器。

## 算法与数据结构

1. **节点邻接数组 + 反向位置索引**
   - 每个节点保存出边 `sources`（并行 `source_versions`）和入边 `observers`，两者都保留插入顺序。
   - 每条边在两端的并行位置数组互相记录反向位置：`observer.source_observer_pos[i]` 是其在 `source.observers` 中的下标；`source.observer_source_pos[j]` 是其在 `observer.sources` 中的下标。
   - 删除边时用反向位置直接定位并置墓碑，不再线性 `search/remove`；`detach_sources`、源节点 dispose、观察者 dispose 均为按度数线性、逐边 O(1)。
2. **墓碑与批量压缩（保序）**
   - 删除边将两端槽位置为 `TOMBSTONE = -1` 并递增 `source_dead` / `observer_dead`；不交换数组元素，因此存活边插入顺序不变。
   - 仅当 `dead > live`（即 `2*dead > length`）时原地单遍压缩：保持存活项相对顺序，截断尾部，并同步修正对端反向位置。因此任意时刻槽位数不超过 `2*live`（空列表压缩为 0），每次删除摊销 O(1)，单次遍历仍 O(live)。
   - `stats().subscriptions` 只统计存活 `sources` 项，不把墓碑算作订阅。
3. **版本戳读去重**
   - 每个节点有 `eval_serial`（每次开始求值递增），每个源节点有 `seen_by` / `seen_serial` / `seen_pos` 记录最近一次追踪它的求值帧及边下标。
   - `track_read` 先比较 `(current, observer.eval_serial)` 与源的版本戳：命中且下标仍指向该边时 O(1) 更新 `source_versions[idx]`；否则追加边并保存源的旧版本戳。
   - 每次求值结束/出错/自释放时通过 `source_prev_by/serial/pos` 恢复被嵌套求值覆盖的源版本戳，保证嵌套 computed 读取后外层重复读仍能 O(1) 去重，且不产生重复依赖边。
4. **显式栈通知（精确原顺序）**
   - `notify_observers` 用 `(node_id, next_observer_index)` 双栈模拟原递归：遇到未 stale 的 computed 观察者，先标记 stale，压入该节点并立即下降；返回后从父节点保存的下一位置继续。Effect 在扫描到它的位置按原序调用 `schedule_effect`。
   - 不使用“先标记全部子节点再逆序压栈”的近似写法；后者会在多路径 DAG（如根同时观察 C1/C2 且 C1 观察 C2）改变 effect 入队顺序。
5. **显式栈上游刷新**
   - `ensure_computed` 保持惰性、版本比较、动态清理和错误/环检测语义；上游 computed 拉取改用 `EnsureFrame` 栈按源插入顺序深度优先处理，避免已初始化长链失效刷新时的递归爆栈。
6. **批处理与 pending**
   - 保持原 batch/flush 波次与 256 波 `EffectLoop` 语义；pending 条目记录节点 `pending_pos`，dispose 时置墓碑而非线性 `search/remove`，flush 取波时跳过墓碑并在每波结束清空，保持其余排队顺序。

## 预期与最坏复杂度

| 操作 | 预期/摊销复杂度 | 最坏或说明 |
|---|---|---|
| 单次 `track_read`（新边） | 摊销 O(1)（数组追加 + 版本戳 O(1)） | 数组扩容单次 O(旧容量)，总 append 摊销 O(1)；重复读 O(1) |
| 高扇入建边（E 条边） | 期望/摊销 O(E) | 无线性查重；空间 O(V+E) |
| 单次失效传播 `notify_observers` | O(受影响 V + E_affected) | 每节点至多看一次观察者槽；墓碑受 `dead <= live` 约束，故仍 O(live)；显式栈 O(深度) 辅助内存 |
| affected computed 刷新（不含用户回调） | O(受影响 V + E_affected) | 每个受影响 computed 拉取/比较一次源列表并重连边；用户回调成本另计 |
| 动态换依赖（detach + 重读 D 个源） | O(旧度数 + 新度数) 摊销 | 逐边反向位置删除 O(1)，压缩摊销 O(1)；用户读取回调另计 |
| dispose 单节点 | O(入度 + 出度) + O(1) pending 墓碑 | 反向位置删边；`dispose_all` 总共 O(V+E) 量级边清理 |
| batch 内重复写/用户回调 | 不承诺线性 | 每次有效写仍立即做失效传播；用户回调次数、回调内写循环、effect 自写波次（至多 256 波）不在此线性界内 |

旧实现反例：`track_read` 用 `find_index(observer.sources, source)` 线性查重，高扇入单 computed 读 N 个源为 O(N²)；`detach_sources`/`remove_source` 每边 `search/remove` O(度数)；`notify_observers` 递归且复制 observers，长链深度受限；pending dispose 线性查找。规模测试 `audit scale fan-in build and refresh stay linear`、`audit scale duplicate reads are constant time via version stamps`、`audit scale long chain invalidation is linear`、`audit scale dynamic edge churn has amortized compaction` 用访问/比较计数验证：建边 `reads == edge_adds == n`，刷新/换边 `reverse_removals == edge_removals`，长链 `ensure_frames == n` 且通知槽访问 O(n)，压缩总槽数受 `4*removed + 常数` 约束。

## 内存

- 每个存活依赖边：观察者侧 `sources / source_versions / source_observer_pos / source_prev_by / source_prev_serial / source_prev_pos` 共 6×4 = 24 字节；源侧 `observers / observer_source_pos` 共 2×4 = 8 字节；合计约 32 字节/边（`Int32` 与 `Int64` 计数器单独存放于私有 `probe`）。
- 墓碑上限 `dead <= live`，数组槽位容量上界约为 2×存活边（另加数组扩容余量）；空邻接数组压缩为空。
- 每节点额外固定字段：`eval_serial`、`seen_by/seen_serial/seen_pos`、`pending_pos`、`source_dead/observer_dead` 等约 8 个 `Int32` 与 8 个邻接数组对象；无全局边表或哈希表。
- 临时内存：通知显式栈最多 2×受影响的依赖深度 `Int32`；`ensure_computed` 的帧栈保存上游源快照，活跃路径上总量不超过相关源度数；`effect_should_run` 复制本节点存活源列表；压缩原地进行，不分配第二份整数组；pending 在 flush 波开始时清空，批内已 dispose 的墓碑在波结束时释放。

## 边界、反例与错误语义

- 哨兵：`TOMBSTONE = -1` 仅用于邻接/pending 槽位（合法 id >= 0）；`NO_PREV_STAMP = -2` 仅用于 `source_prev_by`（合法 `seen_by` 为 -1 或 >= 0）。
- `eval_serial` 为 `Int32`，理论上单节点求值超过 2^31 次会回绕；实际 UI scope 不可达，报告为边界。节点 id 数量受 `Int32`/内存限制，未引入新的分配上限检查（沿用原运行时约束）。
- 惰性：未 `get` 的 computed 不求值；刷新只在 stale 且源版本变化时重算；动态依赖切换重算前 detach，旧依赖不泄漏、不触发。
- 错误语义保持：computed 重入记录并抛出 `Cycle(node)`、清理半成品依赖；`Effect` 回调抛 `ReactiveError` 记录并清理依赖；`EffectLoop` 仍按 256 波上限记录并清空剩余队列；`Disposed` 读取语义不变。
- 反例覆盖：
  - **通知顺序**：`audit notification DFS order matches recursive semantics` 构造 S->C1、S->C2、C1->C2，以及 E1(C1)、E2(C2)、E3(S)，原递归先序入队为 `[E2, E1, E3]`；朴素“全部预标记 + 逆序压栈”会得到 `[E1, E2, E3]`，当前断言为 `["E2","E1","E3"]`。
  - **墓碑保序**：`audit observer order survives tombstones and compaction` 删除中间 E2 后追加 E4，期望执行 `["E1","E3","E4"]`。
  - **嵌套版本戳恢复**：`audit nested reads restore version-stamp dedup` 外层 effect 读 s -> 内层 computed 读 s -> 外层再读 s，订阅边仍为 3 而非 4。
  - **反馈环**：原自写 effect 测试继续验证有限波次并报 `EffectLoop`；新增 `audit computed effect feedback loop converges without error` 验证 computed/effect 反馈在 4 次执行后收敛到 raw=7、doubled=14，无错误且 pending=0；原 computed 自引用/互引用 `Cycle` 测试保留通过。
  - **长链**：8000 节点链及 1200 节点 `dispose_all` 测试通过，验证通知/刷新迭代栈与释放。
  - **未测/边界**：首次从未初始化的长链叶子直接 `get` 时，求值仍沿用户回调（`prev.get()`）递归，调用栈深度由用户闭包调用决定；本次显式栈解决的是初始化后失效通知与上游刷新，以及长链传播不因内部递归爆栈。用户回调内部任意耗时/递归、反复写入次数不承诺线性。多线程/并发访问不在本模块范围（UI 单线程图，无锁）。

## 命令与实测结果

在 worktree `C:\workspace\Projects\cairnui\.r311-workers\reactive` 实际执行：

- `moon test --target native modules/reactive`：exit 0，`Total tests: 26, passed: 26, failed: 0.`
- `moon test --target native --release modules/reactive`：exit 0，`Total tests: 26, passed: 26, failed: 0.`
- `moon check --target native modules/reactive`：exit 0，无本包 error/warning（输出 `Finished. moon: no work to do` 或 clean）。
- 旧 12 条测试的名称与断言未删除、未弱化；新增 10 条黑盒测试 + 4 条白盒规模测试，共 26 条。

白盒计数规模测试（`runtime_wbtest.mbt`）使用私有 `probe` 计数：

- fan-in 建边/刷新：n=256/512/1024；首次读 `reads == edge_adds == n` 且 `duplicate_reads == 0`，刷新 `edge_removals == reverse_removals == n`，压缩槽数 ≤ `4n+8`。
- 重复读：n=512/1024/2048，重复读 `reads=n`、`duplicate_reads=n-1`、`edge_adds=1`。
- 长链失效：n=256/512/1024，`ensure_frames=n`，通知节点/槽位、上游槽与版本比较均 ≤ 常数×n，压缩槽 ≤ `4n+16`。
- 换边 churn：n=64/128/256，32 次切换；`edge_adds == edge_removals == reverse_removals == 32*(n+1)`，压缩调用/槽位均摊销线性。

## R4 接入点

- 公共接口与 `pkg.generated.mbti` 未变：`Runtime`、`Signal[A]`、`Computed[A]`、`Effect`、`ReactiveStats`、`ReactiveError` 及所有公开方法签名保持原样，R4 场景层可按既有方式接入。
- 建议每个 UI scope/组件树持有一个 `Runtime`；同一事件内多次写入用 `Runtime::batch`，退出时统一 flush；节点释放用 `Effect/Computed/Signal::dispose` 或 `Runtime::dispose_all`。
- 错误诊断继续通过 `last_error()/take_error()` 读取 `Cycle / Disposed / EffectLoop`；私有 `probe` 不对外暴露，可在后续性能脚本中继续作为计数器基础。
- 若 R4 引入跨模块响应式适配，只需依赖现有 `Runtime::signal/computed/effect/batch/flush`；本模块不依赖 `contracts`、`mocks` 或其他模块，也不改变图形/字符串/流算法的适用边界。
