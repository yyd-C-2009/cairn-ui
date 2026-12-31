# Cairn UI 矢量图形契约与 Direct2D 渲染（R4.3）

本文档描述 `modules/vector_graphics`（引擎无关的矢量场景契约）、`modules/d2d_renderer` 的矢量渲染扩展（`vector_render.mbt` / `renderer_stub.cpp`），以及 `runtime/graphics.mbt` 的接入方式。SVG 导入/显示控件见 `modules/svg`（测试与限制见第 8 节）。

## 1. 模块与类型总览（`modules/vector_graphics`）

| 类型/函数 | 作用 |
| --- | --- |
| `VectorPoint {x, y}` | 标量点 |
| `VectorBounds {x, y, w, h}` | 轴对齐矩形；**空哨兵 = 负宽高**（`VectorBounds::empty()` 使用 `w = -1, h = -1`，`is_empty()` 为 `w < 0 || h < 0`）。`inflate`、`union`、`contains_point`、`from_rect` |
| `VectorTransform {a, b, c, d, e, f}` | 2D 仿射矩阵，`x' = a·x + c·y + e`，`y' = b·x + d·y + f`；`mul(outer, inner)` 先应用 `inner` 再应用 `outer`；提供 `identity/translate/scale/rotate_deg/skew_x_deg/skew_y_deg/determinant/is_finite/is_singular/invert/inverse_apply_point/transform_bounds`。行列式绝对值 `< 1e-12` 或非有限视为奇异 |
| `VectorFillRule {NonZero, EvenOdd}` | 填充规则 |
| `VectorCommand` | `MoveTo / LineTo / QuadraticBezierTo / CubicBezierTo / ArcTo(rx,ry,rotationDeg,largeArc,sweep,x,y) / ClosePath` |
| `VectorPath {commands}` | 路径构建器：`new/move_to/line_to/quad_to/cubic_to/arc_to/close`；`from_commands`；`is_empty`；`geometry_bounds`；`validate` |
| `VectorBrush` | `ExplicitColor(UInt32 ARGB)`、`CurrentColor`、`ThemeForeground`、`ThemeSecondary`、`Transparent`；`resolve(VectorThemeColors)` |
| `VectorThemeColors` | `foreground/secondary/background/current_color?`；`light()`、`dark()`、`with_current` |
| `VectorStyle` | `fill?`、`stroke?`、`stroke_style`、`opacity`（0..1）、`fill_rule`；`fill_only/stroke_only/default/validate/stroke_expansion` |
| `VectorStroke` | `width`、`cap`（Butt/Round/Square）、`join`（Miter/Round/Bevel）、`miter_limit`、`dash`、`dash_offset` |
| `VectorText` | `text/x/y/font_size/font_family/bold/italic/anchor(Start/Middle/End)/letter_spacing`；`y` 为**基线** |
| `VectorClip` | `path`、`fill_rule`、`transform` |
| `VectorItem` | `Shape(path, style, transform)`、`Group(items, transform, clip?)`、`Text(text, brush, transform)` |
| `VectorViewport {x,y,w,h}` | 文档 viewBox（场景局部坐标系） |
| `VectorScene {view_box, items, background?}` | 场景根；`add/add_shape/add_text`、`geometry_bounds`、`ink_bounds`、`logical_bounds`、`bounds`、`validate/validate_ok`、`hit_test`、`flatten(theme)`、`to_svg(options)` |
| `VectorFlatScene {geometries, ops}` | 扁平化产物，见第 4 节 |
| `VectorGeometry {key, path, fill_rule}` | 唯一几何（按内容哈希去重） |
| `VectorFlatOp` | `FlatShape(key, VectorResolvedStyle, worldTransform)`、`FlatText(VectorText, argb, worldTransform)`、`FlatPushClip(key, worldTransform)`、`FlatPopClip` |
| `VectorDrawRequest {scene, transform, clip_rect?}` | 渲染请求：扁平场景 + 场景→窗口（DIP）变换 + 可选 DIP 裁剪矩形 |

诊断：`VectorDiagnostic {code, message, severity}`，code 包括 `non_finite_command`、`empty_path`（Warning）、`non_finite_transform`、`singular_transform`（Warning）、`non_finite_viewbox`、`invalid_viewbox`、`empty_clip`（Warning）、`invalid_text` 等（`VectorPath::validate` / `VectorStyle::validate` / `VectorScene::validate`）。

## 2. 路径语义与边界

- **Arc 展开**：`vector_path_expand_arcs` 把 SVG 风格的椭圆弧转换为三次贝塞尔段；序列化路径时同样先展开弧。
- **几何边界（geometry bounds）**：`path_geometry_bounds` 计算精确包围盒——线段取端点，二次/三次贝塞尔求导求极值（不是控制点凸包），椭圆弧先展开为贝塞尔再取极值。
- **墨迹边界（ink bounds）**：`VectorScene::ink_bounds` 在几何边界上按 `VectorStyle::stroke_expansion()` 外扩（描边宽的一半 + 斜接/线帽余量），包含文本的估算墨迹盒。
- **逻辑边界（logical bounds）**：`VectorScene::logical_bounds` 在 `view_box` 有效（宽高为正）时返回 viewBox，否则退回 `ink_bounds()`；`VectorScene::bounds()` 等同 `ink_bounds()`。**三者语义分离**，便于数学公式的 ink/logical bounds 校验与裁剪。注意：文本边界使用近似度量（宽度 `≈ 字符数 × 字号 × 0.55 + 字距`，ascent 0.82em，descent 0.24em），**不是** DirectWrite 精确字形墨迹盒；用于布局/调试足够，不可当成像素级字形包围盒。
- **填充与命中测试**：`vector_path_contains(path, fill_rule, x, y)` 先将贝塞尔展平为折线，再按非零环绕或奇偶规则判断；`VectorScene::hit_test` 遍历形状（考虑世界变换的逆变换）。
- **空/退化处理**：`flatten` 会跳过空路径、奇异或非有限变换、以及完全透明的样式；`VectorTransform::transform_bounds` 对奇异/非有限输入返回空边界。
- **样式验证**：`VectorStyle::validate` 检查填充/描边颜色之外的数值有效性（描边宽度、透明度、dash 非负等）；`VectorScene::validate` 汇总子项诊断，`validate_ok()` 只在无 Error 时为真（Warning 例如空裁剪路径、奇异变换不影响通过）。

## 3. 坐标系与 DPI

1. **场景局部坐标**：`VectorPath`/`VectorText` 的坐标；`VectorScene::view_box` 描述场景可见区域（例如 SVG viewBox 或数学公式的包围盒）。
2. **窗口 DIP 坐标**：`VectorDrawRequest.transform` 将场景/局部坐标映射到窗口 DIP；`clip_rect` 也是 DIP。
3. **设备像素**：`Renderer::render_frame_with_vectors` 使用 `frame.scale`（来自 `FrameSnapshot.scale`，即 DPI 缩放系数，例如 200% 时为 2.0）作为 `frame_scale` 传入 FFI。Direct2D 侧在设置矩阵时把 `(a,b,c,d,e,f)` 统一乘以 `frame_scale`（且每个请求/绘制只乘一次），文本布局也按 `font_size * frame_scale` 创建。**DPI 只在渲染器应用一次**，调用方不要再预先乘 DPI。
4. `VectorView`（`modules/svg`）负责把 SVG 的 `viewBox` 通过 fit 模式（Contain / Cover / Stretch / OriginalSize）+ `zoom` + `pan` 映射到视口 DIP；`zoom_at(f, ax, ay)` 保持锚点下的场景点不动。

## 4. 扁平化与几何缓存

`VectorScene::flatten(theme : VectorThemeColors) -> VectorFlatScene`：

- 递归展开 `Group`，将每层的局部变换与父变换相乘（`parent.mul(local)`），奇异/非有限变换的项被跳过。
- 解析画刷：`ExplicitColor` 直接使用；`CurrentColor` 使用 `theme.current_color`（缺省回退到 foreground）；`ThemeForeground` / `ThemeSecondary` 取主题色；`Transparent` 解析为 `None`。`style.opacity` 作用于填充和描边颜色的 alpha（`vector_apply_opacity`）。
- 路径按 `vector_path_key(path, fill_rule)` 去重：**FNV-1a 64 位**哈希，输入为 `vector_path_serialize` 的序列化命令（每命令 7 个 double：操作码 + 6 参数；opcode `0 MoveTo, 1 LineTo, 2 Quad, 3 Cubic, 4 Close`；弧先展开）和填充规则。同内容的几何在一个 `VectorFlatScene.geometries` 中只出现一次，ops 引用其 key。
- 裁剪通过 `FlatPushClip(key, worldTransform)` / `FlatPopClip` 配对；嵌套裁剪在扁平化时按树遍历顺序展开（先 push 再递归子项，最后 pop）。裁剪路径同样注册为几何。

Direct2D 渲染器（`modules/d2d_renderer`）：

- `Renderer::render_frame_with_vectors(frame, requests)`：
  1. 校验每个请求：`transform` 必须有限且可逆（`is_singular()` 为假），`clip_rect` 各分量必须有限；否则返回错误（`RendererError` 中记录阶段）。
  2. `ensure_vector_geometries`：对扁平场景中尚未注册的 key，调用 `cairn_d2d_renderer_register_geometry` 构建 `ID2D1PathGeometry`（用 `ID2D1GeometrySink` 按 opcode 写入线/二次/三次贝塞尔与 figure 起止；`EvenOdd → D2D1_FILL_MODE_ALTERNATE`，`NonZero → D2D1_FILL_MODE_WINDING`）。**同一个 key 的几何在多帧之间复用**；`Renderer` 侧用 `vector_keys : Map[Int64, Unit]` 跟踪已注册的 key，C++ 侧 `geometries` map 保存 `ID2D1PathGeometry*`。
  3. 在同一个 Direct2D 帧内先绘制 FrameSnapshot 的 DrawOps，再按顺序绘制矢量请求。
  4. 每个请求：若有 `clip_rect`，以 `frame_scale` 缩放的矩形推入裁剪层；随后遍历 `FlatShape`（填充 `FillGeometry` / 描边 `DrawGeometry`，描边样式按宽度、cap、join、miter、dash、dash_offset 哈希缓存为 `ID2D1StrokeStyle`）、`FlatText`（`cairn_d2d_renderer_draw_text_styled`：按 family/bold/italic 创建 DirectWrite 文本格式，使用 `GetMetrics` + 行度量 ascent，使 `y` 对齐**基线**，支持 Start/Middle/End 锚点、变换矩阵与 `frame_scale`）、`FlatPushClip`（`ID2D1DeviceContext::CreateLayer` + `PushLayer`，以几何为遮罩并带变换）/`FlatPopClip`（`PopLayer`）。退出时自动补齐未闭合的裁剪（`open_clips` 计数），保证不发生层泄漏。
- 缓存统计：`Renderer::vector_cache_stats() -> VectorCacheStats {uploaded_geometries, cache_hits, geometries, stroke_styles, draws, open_layers}`。C++ 侧在 `release_renderer_state` 释放所有几何/描边样式并弹出未关闭的层。
- 显式清缓存：`Renderer::clear_vector_cache()` 调用 C FFI 释放几何与描边样式缓存并重置计数，同时清除 MoonBit 侧的 `vector_keys`；**必须在一帧之外调用**（存在未关闭裁剪层时 C 侧返回错误，MoonBit 侧忽略返回值但不会破坏状态）；下一帧引用到相同几何时会重新上传。缓存不感知 DPI/主题变化：几何与 DPI 无关，主题色只在每次绘制时传颜色参数，因此不需要因主题/DPI 失效（见第 7 节测试）。
- 无效输入防护：非有限/奇异的请求变换、NaN 裁剪矩形直接拒绝；单条形状的奇异世界变换在扁平化阶段已跳过。

新增错误阶段（`RendererError.phase`，`renderer.mbt::phase_name`）：30 `vector_geometry_create`、31 `vector_geometry_decode`、32 `vector_stroke_style`、33 `vector_layer_push`、34 `vector_missing`。

## 5. 渲染接入（`runtime/graphics.mbt`）

- `GraphicsStack::render_to_backbuffer_with_vectors_detailed(frame, vectors : Array[@vg.VectorDrawRequest], layout_us)`：调用 `Renderer::render_frame_with_vectors_typed`；既有 `render_to_backbuffer_detailed` 委托给它并传 `[]`，保持旧调用路径不变。
- `R4Worksheet` 在 `build_snapshot` 中把公式块的新数学排版结果扁平化并加入 `vector_requests`（见 MATH-TYPESETTING.md）；`R4WorksheetRuntime::render_frame` 用 `render_to_backbuffer_with_vectors_detailed` 提交；公式块仍保留旧 `R4MathBlock` 的 DrawOp 回退路径（数学排版失败时）。
- `R4ShowcaseRuntime`（`runtime/r4_showcase.mbt`）同样通过该入口渲染数学、矢量、图表三种页面。

## 6. SVG 导出

`VectorScene::to_svg(options : VectorSvgOptions {include_background, theme, precision, title}) -> String`：

- 输出真正的 `<svg viewBox>`、`<path d="...">`（M/L/Q/C/Z 数值按 `precision` 格式化）、`<text x y font-family font-size font-weight font-style text-anchor fill>`、`<g transform="matrix(...)">`、`<clipPath>`（放入 `<defs>` 并在组上引用）。
- **不输出** `<image>`、base64 位图或外部引用；主题色按 `theme` 解析；`include_background` 时输出背景矩形；`title` 输出 `<title>`。
- 数学公式经 `MathLayout::to_svg` 导出，SVG 视图经 `VectorView::to_svg` 导出（场景内容，不受当前缩放/平移影响）。

## 7. 测试证据

- `modules/vector_graphics/vector_graphics_test.mbt`（5 个测试）：变换与奇异逆、二次/三次贝塞尔与弧的精确边界、空/自交/带洞路径命中测试、嵌套 clip/组/透明度/主题重着色/描边边界、极端坐标与 NaN 拒绝及 SVG 导出（校验无 `<image>`/base64）。
- `modules/d2d_renderer/vector_render_wbtest.mbt`（3 个 WARP 像素测试）：
  1. 填充 + 矩形裁剪 + 几何缓存复用（第二次绘制命中缓存）+ 深色主题重着色：读取像素断言精确 ARGB（浅色 `0xFF1F2937`、深色 `0xFFE6EDF3`）。
  2. DPI scale 2.0 只映射一次（像素位置/尺寸符合预期）+ 嵌套裁剪路径 + 虚线描边 + 样式文本墨迹。
  3. 拒绝奇异变换与 NaN 裁剪矩形。
- 全量测试（debug 与 release 各 504 项）通过，详见 `docs/R4.3.md`。

## 8. SVG 导入与显示控件（`modules/svg`）

**安全限制（`SvgLimits::default()`）**：`max_bytes = 2 MiB`、`max_nodes = 20000`、`max_path_commands = 200000`、`max_depth = 64`、`max_use_depth = 16`。

- 解析器为严格 XML 读取器：拒绝 `DOCTYPE`/外部实体（`unsupported_doctype`）、处理 `<?xml` 声明、注释与 CDATA；深度/节点数超限报错；`<` 未闭合/标签不匹配报 `invalid_xml`。
- 允许的元素：`svg`、`g`、`defs`、`use`、`path`、`rect`、`circle`、`ellipse`、`line`、`polyline`、`polygon`、`text`、`tspan`、`clipPath`、`title`、`desc`、`metadata`。显式拒绝：`script`、`foreignObject`、`image`、`style`、`animate`、`animateMotion`、`animateTransform`、`set`、`iframe`、`object`、`embed`、`filter`、`mask`、`pattern`、`marker`、`symbol` 及任何未列出元素 → `unsupported_element`。
- 拒绝 `on*` 事件属性（`event_handler`）；拒绝非 `#` 的 `href`/`xlink:href` 与外部 `url()`（`external_reference`）；`<use>` 仅解析文档内已有 id，带循环检测（`use_cycle`）、深度限制（`use_depth_limit`）与总实例化数限制（4096）。
- 路径数据支持 `M/m L/l H/h V/v Q/q T/t C/c S/s A/a Z/z`（绝对转换、隐式重复、`path_command_limit`、`invalid_path_data`）；变换支持 `matrix/translate/scale/rotate`（1 或 3 参数）/`skewX/skewY`。
- 样式属性（表现属性与内联 `style="..."`）：`fill`、`stroke`、`stroke-width`、`fill-rule`、`stroke-linecap`、`stroke-linejoin`、`stroke-miterlimit`、`stroke-dasharray`、`stroke-dashoffset`、`opacity`、`fill-opacity`、`stroke-opacity`、`color`、`font-family`、`font-size`、`font-style`、`font-weight`、`text-anchor`。颜色支持命名色、`#rgb`/`#rrggbb`/`#rrggbbaa`、`rgb(...)`；`currentColor` 通过 `color`/主题解析；`url(#id)` 仅支持作为 `clip-path` 引用本地 `clipPath`。
- 文本支持基础 `<text>`/`<tspan>` 节点与内容拼接；不进行复杂文本排版（无自动换行、无 `textLength`、无 `tspan` 基线偏移）。
- `VectorView`：`from_svg/from_file/from_document/from_scene`、`set_viewport`、`set_fit_mode`、`set_zoom`、`pan`、`reset_view`、`zoom_at`、`transform`、`hit_test`、`view_to_scene`、`scene_to_view`、`draw_request(theme)`、`to_svg`；`from_file` 由 `svg_file_stub.c` 限长读取文件（超过 `max_bytes` 报 `size_limit`，读失败报 `file_read`）。
- `modules/svg/svg_test.mbt`（7 个测试）覆盖：基本形状与三次路径、嵌套变换与 clipPath、evenodd 环洞、`defs/use` 与 `currentColor` 主题切换、安全拒绝矩阵（脚本/事件/外链/DOCTYPE/use 环/断链/`<style>`/`<image>`/错误 clip-path）、尺寸/路径命令/深度限制与畸形 XML、`VectorView` 四种 fit 模式精确值、锚点缩放不变性、平移/重置/命中测试/裁剪绘制请求、`from_file` 缺失文件诊断。

## 9. 已知限制（如实记录）

- 无渐变/图案/文本路径/滤镜/遮罩/标记；SVG 中遇到这些元素按拒绝或忽略处理（`url()` 除本地 clip-path 外拒绝）。
- 文本边界为估算值；渲染时的字体度量由 DirectWrite 实际决定。
- 不支持外部 SVG 引用（`<use>` 只能引用同一文档内 id）；不解析 CSS 样式表/类选择器（仅内联 `style` 与表现属性）。
- 几何缓存键是 64 位 FNV-1a 哈希，理论上存在碰撞风险；碰撞时后续几何会被当作已存在而不再上传（未实现碰撞二次校验）。
- 缓存按 `Renderer` 生命周期存活，不跨渲染器/进程持久化；没有按缓存大小/字节数的淘汰策略（只有显式 `clear_vector_cache` 与 `close` 释放）。
- SVG 导入不导出字体轮廓；SVG 导出中的 `<text>` 仍是文本元素，不转路径。
- 全量 SVG 单元测试为逻辑/场景断言；真实像素验证只针对 Direct2D 矢量渲染（WARP 测试）与数学/矢量/图表 showcase 冒烟（见 R4.3.md）。

## R4.4 更新：真实 MathJax 4 SVG 兼容性

`modules/svg` 已用 35 个真实 MathJax 4.1.3 SVG 夹具（`fixtures/mathjax/formula_*.svg`，由 `tools/mathjax/smoke.mjs` 生成）回归验证（`modules/svg/mathjax_svg_test.mbt`），无需放宽任何安全检查：

- 支持负 y 起点 `viewBox="0 -ascent width height"`（MathJax 坐标单位为 1000/em）；`ex` 单位 `width/height` 仅作元数据，`style="vertical-align:..."`、`data-*`、`aria-*`、`role`、`focusable` 等无绘制属性被忽略。
- 支持 MathJax 顶层 `transform="scale(1,-1)"` 与嵌套 `translate(...) scale(...)`：变换按 SVG 矩阵积分顺序 `parent.mul(local)` 组合，Y 翻转仅应用一次（夹具测试断言所有形状世界变换行列式为负），字形不镜像、分式上下顺序与上下标位置正确。
- 支持 `<path>`、`<rect>` 规则线、`<g>` 图元、`fill="currentColor"`/`stroke="currentColor"`（保留 `CurrentColor` 画刷，主题切换仅重解析颜色，不重排版）；`stroke-width="0"` 视为无描边。
- 保持拒绝 `<script>`、事件属性、外部 `href`/`url(...)`、`DOCTYPE`、非法路径、循环 `use`、超限输入等安全限制；未支持 `<text>` 的 MathJax 错误输出（worker 端已把 MathJax 错误识别为 `TEX_PARSE_ERROR`，不返回含 `<text>` 的 SVG）。
- worker 端规范化为仅提取真实 `<svg>` 元素与必要布局信息，不输出 `<mjx-container>` 外层 HTML；默认 `fontCache:'none'` 使所有字形展开为独立路径，SVG 导出不出现 `<image>`/base64。
- 渲染链路与 R4.3 一致：`VectorScene` -> `VectorFlatScene` -> Direct2D `ID2D1PathGeometry` 缓存；DPI 仍只在渲染器应用一次。
