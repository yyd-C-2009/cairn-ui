# B07 空间索引 报告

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
- 脏区规范化在极端大量矩形下的最坏情况复杂度未做性能基准。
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
