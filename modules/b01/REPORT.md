# B01 响应式状态（Signal / Computed / Effect）报告

## 范围与文件

只修改/新增 `modules/b01` 下文件，未修改 `contracts`、`mocks`、其他 `modules/`、根目录配置或 `AGENTS.md`：

- 新增 `modules/b01/runtime.mbt`：节点图、版本/脏标记、批量调度、循环检测、释放、统计。
- 新增 `modules/b01/signal.mbt`：`Signal[A]`。
- 新增 `modules/b01/computed.mbt`：`Computed[A]`。
- 新增 `modules/b01/effect.mbt`：`Effect`。
- 新增 `modules/b01/reactive_test.mbt`：12 个可执行测试。
- 新增 `modules/b01/REPORT.md`。
- `modules/b01/pkg.generated.mbti` 由 `moon check/test` 自动更新（未手工修改）。
- `modules/b01/moon.pkg` 未改，不需要额外导入；仅使用 MoonBit 标准库/prelude，不依赖 `contracts`、`mocks` 或未完成模块。

## 公开接口

完整接口以 `modules/b01/pkg.generated.mbti` 为准：

```moonbit
pub suberror ReactiveError {
  Cycle(Int)
  Disposed(Int)
  EffectLoop(Int)
}

pub(all) struct ReactiveStats {
  nodes : Int
  live_nodes : Int
  subscriptions : Int
  pending_effects : Int
}

pub struct Runtime
pub fn Runtime::new() -> Runtime
pub fn Runtime::stats(Self) -> ReactiveStats
pub fn Runtime::last_error(Self) -> ReactiveError?
pub fn Runtime::take_error(Self) -> ReactiveError?
pub fn Runtime::clear_error(Self) -> Unit
pub fn Runtime::batch(Self, () -> Unit raise ReactiveError) -> Unit
pub fn Runtime::flush(Self) -> Unit
pub fn Runtime::dispose_all(Self) -> Unit
pub fn Runtime::signal[A](Self, A) -> Signal[A]
pub fn[A : Eq] Runtime::computed(Self, () -> A raise ReactiveError) -> Computed[A]
pub fn Runtime::effect(Self, () -> Unit raise ReactiveError) -> Effect

pub struct Signal[A]
pub fn[A] Signal::get(Self[A]) -> A
pub fn[A : Eq] Signal::set(Self[A], A) -> Unit
pub fn[A] Signal::dispose(Self[A]) -> Unit
pub fn[A] Signal::is_disposed(Self[A]) -> Bool

pub struct Computed[A]
pub fn[A] Computed::get(Self[A]) -> A raise ReactiveError
pub fn[A] Computed::dispose(Self[A]) -> Unit
pub fn[A] Computed::is_disposed(Self[A]) -> Bool

pub struct Effect
pub fn Effect::dispose(Self) -> Unit
pub fn Effect::is_disposed(Self) -> Bool
```

类型内部字段不对外暴露（`pub struct`，无 `pub(all)` 数据字段；`pkg.generated.mbti` 中字段仅为编译器布局信息）。构造入口为 `Runtime::signal / computed / effect`，批量入口为 `Runtime::batch`，释放入口为各节点 `dispose` 与 `Runtime::dispose_all`。

### 语义约定

- `Signal`：`get` 在 computed/effect 执行期间读取会被记录为依赖；`set` 通过 `Eq` 比较，值相等时不递增版本、不通知、不调度。`is_disposed` 后 `set` 忽略，`get` 返回最后值且不再建立订阅。
- `Computed`：惰性求值（首次 `get` 前不调用计算闭包），缓存结果；上游 signal/computed 变化只做脏标记，真正 `get` 时先刷新上游 computed，再比较记录的源版本号；只有源版本实际变化才重算。重算结果与旧值 `Eq` 相等时不递增版本、不通知下游。支持动态依赖清理（重算前解除旧依赖）。
- `Effect`：创建时立即执行一次并建立依赖；之后只在刷新时其当前依赖版本确有变化才重新执行；执行前解除旧依赖并重新追踪，支持分支切换清理。`Runtime::batch` 内多次写同一依赖只将 effect 排队一次；最外层 batch 退出统一 flush（显式 `Runtime::flush` 在 batch 内被推迟）。
- 批量/波次：flush 按波次处理待执行 effect；批内由 effect 写入引起的新变化在后续波次收敛。同一 effect 在待执行队列中只出现一次（`queued` 去重）；在普通“批内多次写多个依赖”场景下只运行一次。若 effect 运行后其依赖又被本次批内后续写入改变，则会在下一波次再运行以收敛（这是支持批内级联收敛的必要行为）；flush 最多 256 波，超出记录 `ReactiveError::EffectLoop(node)` 并清空剩余队列，不会无限递归。
- 循环检测（二选一中选择“明确错误”+“检测后不无限递归”）：
  - computed 重入：节点 `evaluating` 标志检测到自身/互相依赖循环时，记录 `ReactiveError::Cycle(node)` 到 `Runtime::last_error` 并抛出 `ReactiveError::Cycle(node)`；清理本次尝试建立的半成品依赖并置为 stale，不会无限递归。`Computed::get` 因此声明 `raise ReactiveError`；调用方需传播或 `try/catch`。Effect/batch 内部已捕获并记录到 `take_error()/last_error()`。
  - effect 自写循环：不当作立即错误，允许在波次内收敛；超过 256 波上限后记录 `EffectLoop(node)` 并停止，保证有限步结束。
- 错误处理：`Effect` 回调抛 `ReactiveError` 时捕获并记录到 runtime，清理其依赖（不会崩溃）；`Runtime::batch` 回调抛 `ReactiveError` 时同样记录（仍执行 flush）。批内/effect 回调如需调用可能抛出其他错误（如测试断言）的函数，需要自行在回调内处理，因为回调签名声明的是 `raise ReactiveError`。

## 资源释放与生命周期

- `Effect::dispose`：幂等。从所有当前依赖的 `observers` 中移除自己、清空 `sources/source_versions`、清空回调引用、从待执行队列移除并标记 disposed。之后：源更新不再调度；已排队但未运行的 effect 被取消；`is_disposed() == true`；`stats().subscriptions` 减少对应边。
- `Computed::dispose`：幂等。解除与所有源的订阅（从源 `observers` 移除）、清空源与缓存计算闭包，并从自身 observers 的 `sources` 中移除自己。之后：不再随源更新重算；`get` 返回最后缓存值且不再建立订阅；若从未计算过则抛出 `ReactiveError::Disposed(node)`。
- `Signal::dispose`：幂等。清空 observers 并把自身从各 observer 的 sources 中移除；之后 `set` 为 no-op，`get` 返回最后值且不被追踪。
- `Runtime::dispose_all`：对所有节点执行释放、清空待执行队列并重置当前追踪状态。节点槽位保留在 `Runtime.nodes` 数组中（id 稳定，避免悬空下标），但订阅边、观察者、回调闭包均已清空；整个 UI scope 结束时丢弃 `Runtime` 即可回收槽位与值。释放后 `stats().live_nodes` 只统计未 disposed 节点、`subscriptions` 为 0（对应测试断言）。
- 无泄漏订阅：dispose 时双向移除 source↔observer 边；测试通过 `stats().subscriptions`、分支切换后旧依赖写入不触发、以及 dispose 后写入不触发验证。

## 命令与真实结果

在 `C:\workspace\Projects\cairnui\cairn-ui-tasks\B01`（分支 `task/b01`，基线 `27fb2de956103fc324a2572f29ad4dbb710750cd`）实际执行：

- `moon fmt`：exit 0，输出 `Finished. moon: ran 5 tasks, now up to date`。
- `moon check --target native`：exit 0，输出 `Finished. moon: ran 1 task, now up to date`（0 errors，0 warnings）。
- `moon test --target native modules/b01`：exit 0，真实结果：
  `Total tests: 12, passed: 12, failed: 0.`

（`moon check --target native modules/b01` 亦通过，0 errors 0 warnings；完整项目检查同样通过。）

## 已验证行为与测试覆盖（12 个测试全部通过）

`modules/b01/reactive_test.mbt`：

1. `signal read write and equal no-op`：基础读写、effect 初始执行、写入触发、相同值写入不触发。
2. `computed lazy cache and unchanged suppression`：Computed 首次 get 前不计算（惰性）、第二次 get 命中缓存、源相同值写入不重算、源变化但 computed 结果相同不触发下游 effect（计数断言）、结果变化后下游执行一次。
3. `effect dynamic dependency cleanup on branch switch`：effect 条件分支读取 a/b；切换后旧依赖 a 更新不再触发，新依赖 b 更新触发；依赖边数量与 dispose 后清零。
4. `batch dedup nested and convergence`：批内对多信号多次写只运行一次 effect、一次 computed 重算；无变化 batch 不运行；嵌套 batch 扁平化；batch 内显式 `flush` 被推迟；自写 effect 在批内收敛到稳定值且有限次结束。
5. `diamond dependency is glitch free`：A→B,C→D→effect 菱形，更新后 B/C/D/effect 各只计算/执行一次，下游只观察一致值（13→16→19），无 glitch；diamond 订阅边计数正确，释放后清零。
6. `computed dynamic dependency cleanup on branch switch`：computed 分支切换后旧 signal 更新不再重算，新依赖更新重算并触发下游；释放后计数清零。
7. `computed cycle detection reports error without recursion`：自引用 computed 与互引用 computed 均抛出 `Cycle`、记录 `last_error`、清理依赖（subscriptions 0），可重复检测不无限递归；`take_error` 清空。
8. `effect loop is bounded and reported`：自增写自身依赖的 effect 运行有限次后停止，记录 `EffectLoop`，待执行队列清空，不无限递归。
9. `dispose effect cancels subscriptions and pending runs`：effect dispose 幂等、退订、后续更新不触发；batch 内 set 后 dispose 取消已排队运行，pending 0。
10. `dispose computed releases subscriptions and stays cached`：computed dispose 后源更新不重算、`get` 返回缓存值、订阅清零；依赖该 computed 的 effect 失去源不再触发；未初始化即 dispose 的 computed `get` 抛 `Disposed`。
11. `dispose signal and runtime dispose all`：signal dispose 后 set 忽略、返回最后值、不再触发 effect；`Runtime::dispose_all` 后 live_nodes/subscriptions/pending 均为 0 且节点标记 disposed。
12. `effect records cycle error from computed`：effect 读取循环 computed 时错误被捕获记录为 `Cycle`，effect 不崩溃且不留下订阅。

## 未测项

- 多线程/并发访问：按 `CONTRACTS.md` UI 树只在主线程修改，本模块为单线程图，不含锁；未做跨线程测试。
- 大规模图性能/复杂度：依赖与观察者列表使用线性扫描数组（适合单 scope 小图）；未做十万级节点压力与性能基准。
- 在 computed 求值过程中写 signal、在 effect 回调中 dispose 自身或其它节点等重入析构边界未单独测试（代码有 disposed/running 保护，但未作为验收项）。
- 非 `Eq` 值类型的 Signal/Computed：接口要求 `A : Eq` 以实现“无变化不重算”；未提供自定义比较器入口。
- 细粒度“批内 effect 严格最多一次”与“任意级联依赖顺序都一次收敛”不可同时无条件保证：当前策略是普通批量写去重为一次，批内级联在后续波次收敛（见上文批量/波次说明）。若后续需要严格的每批至多一次，需要在集成层按拓扑顺序调度或拆分批量事务，属于待接线决策。
- 真实 UI 集成后的重绘/布局触发效果未测试（本模块不接线）。

## 接线要求 / 待接线接口

- 本模块不依赖 `contracts`，无需在 `moon.pkg` 增加导入；后续集成模块（B02+）可按 `yyd-C-2009/cairn-ui/modules/b01` 引入，使用 `@b01.Runtime` 等公开接口。
- 建议每个 UI scope/组件树持有一个 `Runtime`（隔离图与批量调度）；所有 Signal/Computed/Effect 必须来自同一 `Runtime` 才会互相追踪。
- 状态变更入口：`rt.batch(() => { ... })` 包住同一事件的多次写入；非 batch 的 `Signal::set` 会在当前调用栈自动同步 flush effect（`Runtime::flush` 可在 batch 外手动触发）。
- 读取 computed 的代码需处理 `raise ReactiveError`（`Cycle`/`Disposed`），或在 effect/batch 回调内由 runtime 捕获并可通过 `take_error()/last_error()` 查询。接线层可据此记录诊断或重建失效组件。
- 生命周期：组件卸载时 dispose 自己创建的 Effect/Computed/Signal；整个 scope 结束时 `rt.dispose_all()` 并丢弃 `Runtime`。不要跨 `Runtime` 混用节点。
- 单线程使用：请在 UI 主线程创建/读取/修改/释放节点；不要把 MoonBit GC 指针跨线程传递（与 `CONTRACTS.md` 一致）。

## 契约阻塞

无。B01 未使用 `contracts/types.mbt` 中的类型或 trait，未修改公共契约；不存在契约阻塞项。
