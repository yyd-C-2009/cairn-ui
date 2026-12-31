# B07 空间索引 报告

> 本文件分为两部分：文首的 **R3.1.1 整改**（对应 `docs/R3.1.1.md` 第 92 行，基线 `311dbbe`）
> 与下方的 B07 原始报告。下方原始报告继续有效，仅“脏区规范化复杂度/未做基准”一条由本节
> 取代；原始报告中的 `modules/b07` 路径为本包当时的旧目录名。
>
> 本次只改 `modules/spatial_index/` 下文件（`damage.mbt`、`spatial_index.mbt`、
> `pkg.generated.mbti`、新增测试文件、本报告），未改公共契约、其他模块或根配置，未执行
> `git add/commit`。

## R3.1.1 整改：damage 归一化改用动态矩形索引 + 批量入口

### 输入规模与硬上限

- `damage_rects_normalize` / `damage_normalize` / `damage_add` / `damage_merge` /
  `damage_add_many` 的输入规模 n = 本次归一化的脏矩形数（帧级，通常几十到几千）。
- 每次归一化新建一个临时 `SpatialIndex`，id 取输入槽位 `0..n-1`（`Int32`），因此硬上限
  n < 2^31；实际受内存限制，测试覆盖到 n = 20 000。
- 网格常量未变：单元格 64 DIP，单矩形覆盖 > 256 格进 `large` 溢出列表，单次查询覆盖
  > 4096 格退化为全表扫描（已计数）。
- 空矩形（`w <= 0` 或 `h <= 0`，含 NaN）不入索引、不参与合并；输入数组与 `DamageRegion`
  均不被修改。
- 已声明退化阈值：`damage_full_redraw_rect_threshold() = 4096`（见“R4 接入点”）。

### 调用频率、顺序与稳定性

- 归一化是每帧渲染一次（收集完本帧脏矩形后），不是每图元调用。
- `damage_add` 语义与行为完全不变（仍每次归一化整个区域），只是内部归一化变快；
  新增 `damage_add_many(region, rects)` 一次归一化批量加入，替代“循环调用 damage_add”。
- 输出顺序：仍按 `(x, y, w, h)` 升序；结果与输入顺序无关、跨运行一致（见“确定性”）。

### 算法与数据结构

1. 过滤空矩形得到槽位数组 `live[0..n)`，全部插入动态矩形索引（`SpatialIndex`：均匀空间
   哈希，键 `(Int32, Int32)` 单元格 → id 数组；超 256 格的矩形进 `large` 列表）。
2. 依次处理槽位 i（已并入别处的槽位跳过）：`cur = live[i]`；
   循环：`query_overlaps_or_touches(cur)` 取“相交或接触”的候选（**候选格向外扩张 1 圈**，
   使跨格边/角接触不会漏），逐个验证 `rect_overlaps_or_touches`，命中则 `cur = rect_union`
   并把被并条目从索引删除、把 i 的条目更新为 `cur`，然后**用扩张后的外包框重新查询**，
   直到某一轮不再增长（`合并外包框后重新查询直至稳定`）。
3. 因为索引始终持有全部存活矩形，最后一个被处理到的矩形能看到所有存活邻居，所以不需要
   第二轮全局扫描；结束时任意两个存活矩形都不相交也不接触。
4. 最后用原比较器 `(x, y, w, h)` 排序输出。
5. 新增 `SpatialIndex::query_overlaps_or_touches(query)`：与 `query_intersects` 同结构，
   但候选格多访问 1 圈相邻格，过滤条件换成闭区间 `rect_overlaps_or_touches`，返回升序去重 id。

### 复杂度（预期与最坏）

- 期望 / 稀疏：`O(n + C)`，C 为索引交给精确判断的候选 id 总数。稀疏矩形下每次查询只
  命中自身所在格与扩张圈，C = Θ(n)（实测 20 000 稀疏矩形 C = 20 000）。
- **最坏 Θ(n²) 候选，不承诺任意输入 O(n log n)**，三种来源：
  1. 同格密集：许多互不接触的小矩形落在同一 64 DIP 格，每次查询把整格 id 都交出来。
  2. 溢出列表：任一矩形超过 256 格就进 `large`，而每次查询都会遍历整个 `large`。
  3. 外包框查询超过 4096 格时整次查询退化为全表扫描（O(n) 候选），由 `full_scan_queries` 计数。
- 与原实现对比：旧 `damage_rects_normalize` 是“对每个矩形反复扫描已合并列表”，一次归一化
  Θ(n²) 次 `rect_overlaps_or_touches`；旧 `damage_add` 每次重新归一化整个区域，连续 n 次
  累计 Θ(n³)。新实现去掉了逐次重复归一化（`damage_add_many`），并把一次归一化降到候选数
  级别：稀疏 O(n)，最坏 Θ(n²)（与原实现同阶但常数/候选过滤方式不同，并可用计数器观测退化）。
- 候选数之外的固定成本：插入/更新/删除为 Map 操作，每矩形 O(覆盖格数) 个单元格条目；
  排序 O(m log m)，m 为输出矩形数。

### 候选数与最坏退化实测

以下为本 worktree 内 `moon test --target native` 实测（由临时探针读取
`damage_rects_normalize_with_stats` 打印后删除探针；数值为确定性结果，可复现）：

| 场景 | n | query_count | candidate_total | merge_count | full_scan_queries | 输出矩形 |
|---|---|---|---|---|---|---|
| 稀疏网格 120（128 DIP 步距，10×10） | 120 | 120 | 120 | 0 | 0 | 120 |
| 稀疏网格 20 000（200×100，128 DIP 步距） | 20 000 | 20 000 | 20 000 | 0 | 0 | 20 000 |
| 密集全重叠 400（100×100，4 DIP 步距） | 400 | 2 | 2 313 | 399 | 0 | 1 |
| **最坏：同格堆叠 400（1×1，互不接触，全在一格）** | 400 | 400 | **160 000 = n²** | 0 | 0 | 400 |
| **最坏：溢出大矩形 100（2000×2000，各 1024 格）** | 100 | 100 | **10 000 = n²** | 0 | 0 | 100 |
| **最坏：400 环接触链（2048×64，外包框逐次扩张）** | 400 | 400 | 65 847 | 399 | **358**（退化全表扫描） | 1 |
| 阈值以上精确性 4200（140×30 稀疏） | 4 200 | 4 200 | 4 200 | 0 | 0 | 4 200 |
| 对照：逐次 `damage_add` 折叠 n=100（每次整体归一化） | 100 | 5 050（1+2+…+100） | 5 050 | – | 0 | 100 |
| 批量 `damage_add_many` n=100 | 100 | 100 | 100 | 0 | 0 | 100 |

说明：`candidate_total` 计的是索引交给精确判断的原始 id 数（含多格重复与自身），
`merge_count` 是实际发生的包围盒合并次数。稀疏与密集合并两类场景候选数都是 O(n)；
两类最坏场景（同格堆叠、溢出列表）实测恰为 n²，长链还会触发全表扫描退化路径。

### 临时内存与资源释放

- 每次归一化的临时内存：`live`/`alive` 两个 O(n) 数组 + 一个临时 `SpatialIndex`
  （`entries` O(n)，`cells` 条目数 = 各矩形覆盖格数之和（稀疏时 O(n)），`large` ≤ n）。
- 全部为 MoonBit GC 托管对象，`damage_rects_normalize` 返回后索引不可达即回收，不持有
  FFI、原生句柄、非托管内存、全局缓存或跨帧状态，因此没有缓存失效/代际问题。
- 索引内部：`remove` 同步删单元格数组中的 id、清空单元格键并删 `large` 项；`update` 先
  按旧矩形摘除再按新矩形插入，避免残留旧格位；`clear` 清空三张 Map、计数与统计。
- 测试与探针文件：临时探针已删除，工作区仅剩 5 个改动/新增文件。

### 确定性

- 比较器不变；id 按输入槽位分配；`query_overlaps_or_touches` 结果先排序再去重；
  `large` 列表虽然走 Map 遍历，但候选最终都过排序 + 精确谓词，输出与遍历顺序无关。
- 测试断言：同一输入连续两次结果逐项相同；正序 / 逆序 / 打乱输入结果相同。
- 唯一不动点论证（保证与旧语义完全一致）：接触关系对包围盒扩张是单调的——若 X 与 Z 接触
  且 X ⊆ X′，则 X′ 与 Z 接触。因此任何“已无不接触对”的终止划分必须把所有由合并链产生的
  矩形并入同一块（每一步合并都是强制的），最小不动点唯一；旧的两两算法与本节的索引算法都
  以该唯一不动点为结果。整数/二进小数坐标下 `rect_union` 的结合顺序不影响位值，测试全部
  使用这类坐标；非精确可表示坐标下不同合并顺序可能造成末位舍入差，属已知边界（未改契约）。

### 反例与边界（测试覆盖）

新增 14 条测试（`damage_index_test.mbt` 11 条、`spatial_index_touch_test.mbt` 3 条），
旧 17 条断言零删除、零弱化，总计 31 条：

- **稀疏**：120 网格与 20 000 网格；与旧实现（测试文件内保留的原 `O(n²)` 实现逐字副本）
  逐项一致；`merge_count = 0`、`full_scan_queries = 0`、候选 ≤ 4n。
- **角接触与格边界**：x = 64 精确格边界相切、跨格角接触 `(128,64)`、负侧 x = -64、
  1 DIP 间隙不得合并；结果与旧实现一致（该用例经旧实现校正：负侧两块也是通过角点 (0,0)
  与边 x = -64 并入同一包围盒）。
- **桥接反复扩张**：L 形角接触 7 项链、宽 256 格角桥 4 项链，每项都要在上一次外包框扩张
  后才可达；正序/逆序/打乱结果一致，且与旧实现一致；另加 400 环 2048×64 长链触发
  `full_scan_queries = 358 > 0` 的退化路径并仍得到精确单矩形包围盒。
- **密集重叠**：400 个 100×100 互相重叠 → 1 个矩形、399 次合并、候选 ≤ 8n；重复矩形去重。
- **固定种子随机差分**：种子 `0x5eed1234`，三组形状（密集整数 ±200、稀疏 ±2000、
  含空矩形与负坐标 ±600）各 260 矩形，与旧实现逐项一致，并检查输出不变量（非空、严格
  升序、两两不接触）。
- **最坏退化反例**：同格 400 非接触小矩形（候选 = n²）、100 个超 256 格矩形（候选 = n²）、
  长链全表扫描；三者都在测试中断言了下界，作为“不得声称任意输入 O(n log n)”的可执行证据。
- **批量入口**：`damage_add_many` 结果 == 一次整体归一化 == 逐次 `damage_add` 折叠；输入
  region 与数组不被修改；空矩形被丢弃；空批次等价一次归一化。
- **阈值**：`damage_full_redraw_rect_threshold() == 4096`，`damage_prefers_full_redraw`
  在 4095/4096/5000 的取值；并断言 4200 个矩形时精确 API 仍给出与旧实现一致的结果（阈值
  只是调用侧建议，精确 API 不变）。
- **索引新查询**：`query_overlaps_or_touches` 覆盖格边界相切、跨格角接触、负坐标、1 DIP
  间隙排除、重叠、空查询、溢出大矩形；固定种子 300 矩形 × 120 查询对暴力实现逐项一致；
  计数器（`query_count`/`candidate_total`/`full_scan_count`/`reset_stats`/`clear`）行为。
- **未测/已知边界**：NaN、Infinity、超大坐标（沿用原始报告边界，未改契约）；n ≥ 2^31；
  真实窗口/GPU 计时（本包为纯数据逻辑）；非精确可表示坐标下的末位舍入差（见“确定性”）。

### R4 接入点

- 渲染调用侧收集本帧脏矩形后一次调用 `damage_add_many(region, rects)`（或直接
  `damage_normalize` / `damage_rects_normalize`）再交给 `invalidate`；
  **不要**在循环里逐矩形调用 `damage_add`（累计 Θ(n²) 次查询，旧实现为 Θ(n³) 比较）。
- 退化全量重绘：`damage_prefers_full_redraw(rects.length())` 为真（≥
  `damage_full_redraw_rect_threshold()` = 4096）时直接整帧重绘；若需按实测代价自适应，
  可用 `damage_rects_normalize_with_stats` 读 `candidate_total` / `full_scan_queries`
  与本报告的实测上界比较。退化只发生在调用侧，精确 API 行为不变。
- 其他模块若需“相交或接触”的脏区/邻接查询，可直接用
  `SpatialIndex::query_overlaps_or_touches`，不必再自己写相切判断。
- 观测：`SpatialIndex::query_count()` / `candidate_total()` / `full_scan_count()` /
  `reset_stats()` 供 R4 监控候选数，不影响查询结果。

### 接口差异（`pkg.generated.mbti`，全部为新增，无签名改动）

新增：`damage_add_many`、`damage_full_redraw_rect_threshold`、`damage_prefers_full_redraw`、
`damage_rects_normalize_with_stats`、`struct DamageNormalizeStats`（7 个只读字段）、
`SpatialIndex::query_overlaps_or_touches`、`SpatialIndex::query_count`、
`SpatialIndex::candidate_total`、`SpatialIndex::full_scan_count`、
`SpatialIndex::reset_stats`。`SpatialIndex` 新增 3 个 `priv` 计数字段（生成物中仅显示
`// private fields`）。既有公开函数签名与语义均未改变。

### 验证命令与结果（本 worktree 实测）

| 命令 | 退出码 | 输出 |
|---|---|---|
| `moon check --target native` | 0 | `Finished. moon: ran 39 tasks, now up to date (456 warnings, 0 errors)`；本包 0 error |
| `moon test --target native modules/spatial_index` | 0 | `Total tests: 31, passed: 31, failed: 0.` |
| `moon test --target native --release modules/spatial_index` | 0 | `Total tests: 31, passed: 31, failed: 0.` |
| `moon fmt` | 0 | `Finished. moon: ran 164 tasks, now up to date`；其后 `git restore` 回退了 68 个越界且与本包无关的既有格式漂移文件，工作区仅剩本包 5 个路径 |

（456 条 warning 为本仓库其他包的既有告警，本包新增代码无告警。）

# B07 空间索引 原始报告（`modules/b07`，R3 之前）

工作目录：`modules/b07/`（分支 `task/b07`，基线 `27fb2de956103fc324a2572f29ad4dbb710750cd`）。
仅修改/新增 `modules/b07/` 下文件，未修改公共契约、mocks、其他模块或根目录配置；未提交。

## 公开接口

包路径：`yyd-C-2009/cairn-ui/modules/b07`，仅依赖共享契约包
`yyd-C-2009/cairn-ui/contracts`（`@c`），不依赖其他未完成模块。

### 矩形（`rect.mbt`）

矩形语义遵循 `CONTRACTS.md`：左上原点、x 向右 y 向下、左闭右开/上闭下开
（`[x, x+w) x [y, y+h)`）、宽高非负；`w <= 0 || h <= 0`（含 NaN）视为空矩形，
空矩形不命中任何矩形/点，也不与任何矩形相交。

- `rect_is_empty(Rect) -> Bool`
- `rect_intersects(Rect, Rect) -> Bool`：仅正面积重叠；相切边/角不相交。
- `rect_overlaps_or_touches(Rect, Rect) -> Bool`：闭区间膨胀判断，重叠或边/角相切，
  用于脏区合并；空矩形恒为 `false`。
- `rect_intersection(Rect, Rect) -> Rect?`：空或仅相切返回 `None`。
- `rect_union(Rect, Rect) -> Rect`：包围盒并集/膨胀合并；任一为空返回另一个。
- `rect_contains_rect(outer, inner) -> Bool`：两者均非空且完全包含。
- `rect_contains_point(Rect, Double, Double) -> Bool`：半开边界点命中。
- `rect_inflate(Rect, Double, Double) -> Rect`：四边按 `dx/dy` 膨胀/收缩；收缩到非正尺寸
  返回空矩形。

### 脏区（`damage.mbt`）

- `damage_rects_normalize(Array[Rect]) -> Array[Rect]`：过滤空矩形、去重、消除包含矩形，
  对重叠或相切（边/角）的矩形反复做包围盒合并直到稳定，输出按 `x, y, w, h` 排序，
  输入顺序不影响确定性结果。
- `damage_normalize(DamageRegion) -> DamageRegion`
- `damage_add(DamageRegion, Rect) -> DamageRegion`
- `damage_merge(DamageRegion, DamageRegion) -> DamageRegion`
- `damage_is_empty(DamageRegion) -> Bool`：无任何非空矩形时为 `true`。

### 确定性 PRNG（`prng.mbt`）

不依赖系统随机，使用 31 位状态 LCG（无 64 位溢出）：

- `Prng::new(Int64) -> Prng`（seed 0 重映射为 1）
- `Prng::next_double(Self) -> Double`：`[0, 1)`
- `Prng::next_double_range(Self, Double, Double) -> Double`：`[lo, hi)`
- `Prng::next_int_range(Self, Int, Int) -> Int`：`[lo, hi)`

### 动态空间索引（`spatial_index.mbt`）

实现为固定单元格大小（64 DIP）的空间哈希网格 + 大矩形溢出列表：负坐标按 floor
分格；单个矩形覆盖超过 256 格时放入 `large` 溢出列表；查询覆盖超过 4096 格时
退化为全表扫描；普通查询只访问查询覆盖的单元格和 `large` 列表。空矩形不入索引。
所有查询返回按 id 升序排序的结果（稳定、无重复）。

- `SpatialIndex::new() -> SpatialIndex`
- `SpatialIndex::len(Self) -> Int`
- `SpatialIndex::is_empty(Self) -> Bool`
- `SpatialIndex::clear(Self) -> Unit`
- `SpatialIndex::insert(Self, Int, Rect) -> Bool`：空矩形返回 `false` 不插入；id 已存在则更新；
  插入成功返回 `true`。
- `SpatialIndex::remove(Self, Int) -> Bool`：存在则删除返回 `true`，不存在返回 `false`。
- `SpatialIndex::update(Self, Int, Rect) -> Bool`：id 不存在返回 `false`；更新为空矩形等价删除
  并返回 `true`。
- `SpatialIndex::query_intersects(Self, Rect) -> Array[Int]`：与查询矩形正面积相交的 id。
- `SpatialIndex::query_contained(Self, Rect) -> Array[Int]`：被查询矩形完全包含的已存矩形 id
  （`query` 包含 stored）。
- `SpatialIndex::query_containing(Self, Rect) -> Array[Int]`：完全包含查询矩形的已存矩形 id
  （stored 包含 `query`）。
- `SpatialIndex::query_point(Self, Double, Double) -> Array[Int]`：半开边界点命中的所有 id。
- `SpatialIndex::hit_test(Self, Double, Double) -> Int?`：点命中返回最小 id，否则 `None`。

`pkg.generated.mbti` 由 `moon check` 自动生成，未手工修改。

## 命令与真实结果

在任务目录 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B07` 中实际运行：

1. `moon check --target native`
   - 退出码 0
   - 输出：`Finished. moon: ran 3 tasks, now up to date`
   - 0 errors，0 warnings（格式化后复跑同样为 0 errors / 0 warnings）

2. `moon test --target native modules/b07`
   - 退出码 0
   - 输出：`Total tests: 17, passed: 17, failed: 0.`

3. `moon fmt`
   - 退出码 0，`Finished. moon: ran 30 tasks, now up to date`
   - 之后 `git status --short --untracked-files=all` 仅显示 `modules/b07/` 内变更与新增文件。

## 已验证行为与测试覆盖

共 17 个测试，全部通过：

- `rect_test.mbt`（5 个）：
  - 半开端点：左边/上边命中，右边/下边不命中；边相切、角相切不相交且交集为 `None`；
    相切包围盒并集正确；负坐标相交/并集/点命中正确。
  - 空矩形（w=0、h=0、负宽、负高）不交、不命中、不包含、并集返回另一矩形。
  - 包含关系（含负坐标、半开右边界越界）与 `rect_inflate` 膨胀/收缩成空。
- `damage_test.mbt`（4 个）：
  - 过滤空矩形、去重；重叠、边相切、角相切合并；不相交保持分离并确定性排序。
  - 包含矩形消除、连锁合并（包围盒扩大后继续吞并）、输入顺序无关。
  - `damage_merge`、`damage_add`、`damage_is_empty`（空区域和仅含空矩形区域）。
- `spatial_index_test.mbt`（5 个）：
  - 插入/查询边界、负坐标、相切、空矩形拒绝、空查询不命中、contained/containing、
    点命中半开边界、`hit_test`。
  - 重叠 id 结果升序稳定、`hit_test` 取最小 id。
  - 更新、删除、重复删除、`insert` 已存在 id 更新不重复计数、更新为空删除、clear 后复用。
  - 64 项按步长乱序全部删除后索引为空、查询无残留。
  - 单元格边界（-64 精确边界）、负坐标单元格、超大矩形溢出列表路径、超大查询全表扫描
    回退路径、大矩形更新与删除。
- `prng_test.mbt`（1 个）：相同种子序列一致、不同种子有差异、`next_double`/
  `next_int_range`/`next_double_range` 范围、退化范围返回低界、seed 0 仍确定有效。
- `random_bruteforce_test.mbt`（1 个）：固定种子 `0x5eed1234L` 生成 240 个随机矩形
  （含负坐标、空矩形），在插入后、随机删除后、随机更新后均用 80 轮随机查询逐一对照暴力结果
  （intersects/contained/containing/point/hit_test），并检查由存储矩形派生的精确命中、
  边相切、贴近边界查询与角点查询，重复删除、更新缺失 id、insert 已存在 id 更新、
  最后全部删除。
- `performance_test.mbt`（1 个）：索引 `100,000` 个随机矩形并执行 `100,000` 次随机相交查询；
  校验结果严格升序无重复，抽取 40 次查询对全部 100k 矩形做暴力对照一致；另做 20 次点查询
  （其中 1 次对 100k 暴力对照）。实测规模未缩减，测试在 `moon test --target native` 中正常完成。

## 未测项与说明

- 未单独记录毫秒级耗时/内存占用；性能测试以完整 100k 插入 + 100k 查询规模实际运行通过，
  未使用编造的耗时数字。
- 未测试 NaN/Infinity 坐标的特殊行为（宽高 NaN 会被判为空；非有限 x/y/超大 Double 不在契约
  正常 DIP 输入范围内）；未测试超出 Int32 单元格索引范围的极端坐标。
- 超大查询（>4096 格）退化全表扫描路径有正确性测试，但未单独做 100k 项超大查询性能基准；
  超大矩形（超 256 格）溢出路径已测正确性，未做大规模混合基准。
- 脏区规范化在极端大量矩形下的最坏情况复杂度未做性能基准。（R3.1.1 已补测并记录候选数与
  最坏退化：见文首 R3.1.1 章节“候选数与最坏退化实测”。）
- 未做跨线程/FFI/真实窗口接线测试（本模块为纯数据逻辑，无原生资源）。
- 未接入 B04 命中测试、B05 绘制或窗口 `invalidate`，按任务要求不接线。

## 资源释放说明

全部实现为 MoonBit GC 管理的纯数据结构，不含 FFI、原生句柄、非托管内存或外部资源：
- `SpatialIndex::remove` 会同时从 `entries`、对应单元格数组（空单元格键会被移除）或
  `large` 列表删除条目；`clear` 清空三张 Map 与计数，可安全复用。
- `Prng` 仅含一个整数状态，无资源。
- 矩形/脏区函数只返回新值或新数组，不持有外部资源。
- 诊断用临时探针文件已删除，无残留。

## 接线要求与待接线接口

- 消费方式：其他模块/后续接线以
  `import { "yyd-C-2009/cairn-ui/modules/b07" @b07 }` 使用公开函数与方法；本模块只导入
  `yyd-C-2009/cairn-ui/contracts`，不反向依赖其他模块。
- 待接线点：
  - B04 事件命中测试可用 `SpatialIndex::query_point` / `hit_test` 或矩形 `rect_contains_point`。
  - B05/B03 绘制或脏标记可用 `SpatialIndex::query_intersects` 做可见区域裁剪。
  - 窗口失效可先用 `damage_add` / `damage_merge` / `damage_normalize` 生成归一化
    `@c.DamageRegion`，再传给 `@c.Window::invalidate`。
- 本任务不修改公共契约，不进行接线。

## 契约阻塞

无。`contracts/types.mbt` 的 `Rect` 与 `DamageRegion` 足以实现本任务全部要求，未修改任何
公共契约或共享文件。相切边界按 `CONTRACTS.md` 半开语义不相交；脏区合并额外使用闭区间
`rect_overlaps_or_touches` 以合并边/角相邻脏区，已作为独立公开函数并写入本报告。
