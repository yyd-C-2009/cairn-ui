# R4 接线清单（R3.1.1 整改后准备，尚未开始 R4 开发）

本清单只记录 R4 可接入接口、前置核对项和已知阻塞；R3.1.1 独立复核前不得进入 R4 实现、推送或合并。

## 1. 公共契约（父会话已冻结增补）

- `contracts/r3.mbt`
  - 字素：`r3_grapheme_boundaries`（单遍有限状态；区域指示符成对、CRLF、组合/变体/肤色/ZWJ）与既有 `r3_next/prev_grapheme_boundary`、`r3_round_utf16_boundary`。
  - 文本：`TextStore` 新增 `line_count / line_start / line_end / line_of_offset / read_range / read_line`，行内容不含 CR/LF/CRLF；范围读不导出全文。`MockTextStore` 与 `TextBuffer` 已实现。
  - 行测量/命中：`LineGeometry`、`r3_measure_line_geometry`、`r3_hit_line_geometry`（单调 lower_bound、同距较早；非单调不假设单调）；`LineHitTester` trait 供原生 DirectWrite hit test 接入。
- 契约测试位于 `mocks/r3_mocks_test.mbt`（6 项），`scripts/check-r3.ps1` 与 `docs/R3-contracts.md` 已同步。R4 不得改变既有字段/单位/半开区间语义；如需扩展先补消费者测试再修订契约。

## 2. 各模块可接入接口与接线顺序

1. **主题 C07（`modules/theme`）**：`Theme::resolve` 返回 `ResolvedStyle`；ID 索引 + 父链访问戳判环 + 父样式缓存按 `set_token/set_mode/add_node/set_parent` 失效。R4 将主题解析结果映射到控件 C01；`theme_diff` 分流重绘/重排；修改令牌/父链后缓存自动失效。
2. **容器 C02（`modules/containers`）**：`ContainerSpec::add_many / with_children / builder` 批量入口；Grid 顺序行优先 + 列占用区间线段树 + 行边界最长路；明确上限：列 1..65536、行/跨度 ≤1,000,000，超限/非法尺寸/溢出返回错误。R4 将 `@c.Measure` 结果转为 `ChildSpec`，连接 `modules/layout` 前先统一节点/约束映射。
3. **布局 `modules/layout`**：`LayoutEngine::set_children` 一次祖先集合 + 哈希去重，校验失败原树不变；访问计数白盒测试。R4 将容器/网格结果映射到树节点并保持失败回滚语义。
4. **虚拟列表 C03（`modules/virtual_list`）**：`append` 增量 Fenwick O(log n) 摊销；`set_count` 批量 O(n)；`reuse_plan` 键集合 O(visible+live) 输出顺序稳定；`prefix_query_count` 计数器可观测。R4 对接 `runtime/scene` 节点池与 `scroll_config`（48 默认/24 回退）。
5. **滚动 C04 + runtime**：R2.1 接线保持；虚拟列表/容器接口通过 R4 适配层接入，不在 R3 改 runtime。
6. **文本 C05 + 编辑器 C06 + IME D01**：
   - `TextBuffer` 实现 `TextStore` 行接口；`Editor::new` 兼容原调用，新增 `Editor::new_with_hit_tester(...)` 接入 DirectWrite 原生 `LineHitTester`（比例/连字/双向文本返回 UTF-16 偏移后按字素吸附）。
   - `Editor::set_layout_metrics(width,dpi)` 在宽度/DPI 变化时清行几何缓存；缓存按受影响行、修订号、字体、宽度、DPI 失效。R4 在 DPI/视口变化时调用并映射 `Ctrl+C/X/V/Z/Y`、方向/Home/End/Backspace/Delete、指针、IME 事件。
   - 光标几何 `cursor_rect()` 与行停靠点缓存用于 D01 候选框；D01 `ImeWindowHost` 保留创建线程诊断、默认 HIMC 借用/配对、独立私有上下文回退与 `CFS_POINT`/`CFS_CANDIDATEPOS` 客户区物理像素坐标。
   - D01 强制 TSF 在无真实文本存储/组合链路时返回不支持（E_NOTIMPL），自动模式只选可完成组合的 IMM32 路径；真实 TIP/ITfTextStoreACP 组合链路仍为 BLOCKED，需 R4/人工补全。
7. **图表 C08 + 降采样 C09 + Canvas D04 + 公式 C10**：
   - C09 `DownsampleResult.segments` 按段绘制不跨缺测/裁剪边界；LTTB/MinMax 统一 `bucket_edge` 无 Int32 溢出；输出按源索引升序。
   - D04 `CanvasReadback::validate/pixel_offset_checked`、`canvas_gpu_validate_dimensions/readback`、`CANVAS_GPU_MAX_DIMENSION=16384` 先校验正数/设备上限/除法上界再宽乘；旧入口失败行为见 D04 REPORT。Canvas 缓存键 `(resource_generation,data_version)` 对齐 `texture_pool`。
   - D05 `compositor_sizes.mbt` checked 布局/字节/RowPitch/prev 长度与 `render_*_checked`；`gpu_render_full/incremental` 校验纹理尺寸/滚动差；旧入口失败为明确 abort 文本；R4 接入纹理池代际与损伤/重绘。
   - C10 `layout_math` 两阶段（度量→单数组发出），命令数=叶输出数，逻辑盒在父盒边界内；R4 替换真实 `@c.Measure` 并将 DrawOp 并入 display list。
8. **输入/reactive/空间索引/追踪/系统服务/无障碍**：
   - `modules/input` Dispatcher 使用 ID 索引、父子邻接表、显式栈子树删除与一次稳定过滤；删除语义/焦点/捕获/回调重入保持；R4 接入 Win32 输入路由并注意回调重入。
   - `modules/reactive` runtime 邻接数组 + 反向位置索引 + 显式栈通知/墓碑压缩；R4 按脏子图更新，测量回调/写入非承诺线性。
   - `modules/spatial_index` 新增 `damage_add_many`、`damage_rects_normalize_with_stats`、`DamageNormalizeStats`、`damage_full_redraw_rect_threshold()`/`damage_prefers_full_redraw()`；精确 API 不变，R4 在声明的 4096 矩形阈值处可退化全量重绘并记录候选/最坏退化。
   - D02/D03/D06 真实后端状态与 BLOCKED 见各自 REPORT；R4 仅做 UI 线程/生命周期接线，不伪造真实交互证据。
9. **runtime/graphics**：图像 ID 去重改 `Map[(slot,generation),Unit]` + 首次顺序数组，O(命令数)，同槽不同代不合并；R4 显示列表/纹理池可直接依赖。

## 3. R4 前置核对与验收门槛

- 等待 R3.1.1 独立复核通过，确认 349+ 回归/新增测试 Debug/Release 全绿；不得以 R4 开发绕过未关闭的 panic/几何/字素失败。
- 运行 R3.1.1 复验命令：`moon check/build/test`（native Debug+Release）、`scripts/check-r3.ps1 -Package ALL`、`scripts/smoke.ps1`、`examples/desktop -- --warp --smoke`、`scripts/perf.ps1`，逐条记录退出码。
- 仍需人工/环境验证项：D01 真实中文输入法连续两次同词（空格/回车）、候选框跟随/切窗/跨屏（当前会话仅 1 物理显示器且 D01 自动路径成功但真实 TIP 组合 BLOCKED）；D02 交互式对话框/Explorer HDROP 消息；D03 独立进程/Narrator；D04/D05 真实设备丢失；D06 管理员 ETW 会话消费者；R2.1 模态拖动重排另跟踪。
- 接线前确认共享 `runtime` 的构建锁与其他会话进程，禁止强杀桌面进程/强制重置显卡/覆盖剪贴板/改系统输入法。

## 4. 待独立复核确认项

- C09 `bucket_edge` 大值边界与归并比较次数；C02 Grid 行列上限/溢出拒绝与行高最长路；C10 两阶段命令计数与 Sup 边界钳制。
- 字素单遍 FSM 对 1–6 RI/长串/双向遍历/跨叶行为；C06 行缓存按受影响行/版本/字体/宽度/DPI 失效与 100k 行零全文导出。
- 各包 REPORT.md 中实测数字、未测项与 BLOCKED 标注；所有新增测试未删弱旧断言。
