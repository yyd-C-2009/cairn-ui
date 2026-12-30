# Cairn UI R2 desktop integration log

## Inputs and worktree

- Main repository: `C:/workspace/Projects/cairn-ui` (clean `main` at `d77b877`)
- Integration branch/worktree: `integration/desktop` at `C:/workspace/Projects/cairn-ui-desktop`
- Base: `r0-base` = `27fb2de956103fc324a2572f29ad4dbb710750cd`
- Lock: `C:/workspace/Projects/cairn-ui/R2.lock` (14 entries)

## Source audit (locked commits vs task worktrees)

All task worktrees report HEAD equal to the locked SHA. Every task worktree also has
uncommitted deletions of most implementation files plus modified `moon.pkg` /
`pkg.generated.mbti`. Per guide: do not restore/reset/clean/stash or copy working
directories; integrate from the locked commits only and list the uncommitted
worktree changes separately.

| id | locked SHA | new package | worktree uncommitted state |
| --- | --- | --- | --- |
| a01 | 453556c8717b635aa796ce829e48bb0c992e4416 | win32_window | deleted reports/sources/FFI/example; modified moon.pkg + mbti |
| a02 | 76796093e09c26ee3ce5e0448b11168cd6f29af5 | dxgi_device | deleted reports/sources/FFI; modified moon.pkg + mbti |
| a03 | 21b780845e49d79ccb44b878e966311fbffde5c0 | d2d_renderer | deleted report/sources/FFI; modified moon.pkg + mbti |
| a04 | d457ac3ca59d362fa30ab823f31b6377c116c09d | directwrite | deleted report/sources/FFI; modified moon.pkg + mbti |
| a05 | 5de44c08db2305636e02797b3e73d3b703aee9ee | texture_pool | deleted reports/sources/FFI; modified moon.pkg + mbti |
| a06 | 9a062a0184004c7d7062b085d63274b62256c6b2 | task_queue | deleted report/source/FFI; modified moon.pkg + mbti |
| b01 | d2e6c53b051d14cfa105a9be22373247636032de | reactive | deleted report/sources; modified mbti |
| b02 | 9ecdb872e19642d9485819ff88b2030d484b7479 | layout | deleted report/sources; modified moon.pkg + mbti |
| b03 | a51c4d62aba7d8d395371ab68970a40542c96a4c | widget_tree | deleted report/sources; modified moon.pkg + mbti |
| b04 | 6d73a5ce0b6c8a230d3c71fa44dc9e0c3dfc65da | input | deleted report/sources; modified moon.pkg + mbti |
| b05 | a5733be993663acc08ae2d175ee5ed143a599b1a | display_list | deleted report/sources; modified moon.pkg + mbti |
| b06 | 4af7f5ac6046411bd4b5e4d1e8d662162b60947d | animation | deleted report/sources; modified mbti |
| b07 | 903bcf80e677e2c25c91bbfe24313a9a52f011c4 | spatial_index | deleted report/sources; modified moon.pkg + mbti |
| b08 | e0b2ff946df8b831c48fcc0225ea869fbfb3d0f5 | frame_stats | deleted report/sources; modified moon.pkg + mbti |

## Phases

- [x] Create integration worktree and audit sources
- [x] Merge locked commits
- [x] Baseline checks/build/tests and report review
- [x] Semantic rename and symbol cleanup
- [ ] Runtime wiring layers
- [ ] Desktop example + smoke/perf validation
- [ ] Final handoff record

## Baseline after merging locked commits

- `moon check --target native`: exit 0, 0 errors, 25 warnings (existing lint
  warnings in widget tree/input/layout public opaque structs).
- `moon build --target native`: exit 0 (a01 example artifact built).
- `moon test --target native`: exit 0, `Total tests: 228, passed: 228, failed: 0.`
- Per module original counts from reports: a01=11, a02=16, a03=15, a04=7,
  a05=16, a06=10, b01=12, b02=18, b03=13, b04=44, b05=8, b06=15, b07=17,
  b08=25.

## Phase 2: naming cleanup

Package directories renamed per R2.lock:

| old | new |
| --- | --- |
| modules/a01 | modules/win32_window |
| modules/a02 | modules/dxgi_device |
| modules/a03 | modules/d2d_renderer |
| modules/a04 | modules/directwrite |
| modules/a05 | modules/texture_pool |
| modules/a06 | modules/task_queue |
| modules/b01 | modules/reactive |
| modules/b02 | modules/layout |
| modules/b03 | modules/widget_tree |
| modules/b04 | modules/input |
| modules/b05 | modules/display_list |
| modules/b06 | modules/animation |
| modules/b07 | modules/spatial_index |
| modules/b08 | modules/frame_stats |

Additional renames: `a03_stub.cpp` -> `renderer_stub.cpp`;
`a04.mbt` -> `directwrite.mbt`; `a04_test.mbt` -> `directwrite_test.mbt`;
`b05_test.mbt` -> `display_list_test.mbt`. `moon info --target native`
regenerated all `pkg.generated.mbti` files (no hand edits).

FFI prefixes: `cairn_a01_*` -> `cairn_window_*`, `a02_*` -> `cairn_dxgi_*`,
`a03_*` -> `cairn_d2d_*`, `cairn_a04_*` -> `cairn_dwrite_*`,
`a05_d3d11_*`/`a05_*` -> `cairn_texture_*`, `a06_*` -> `cairn_task_*`.
C/C++ internal types/constants (`CairnA01*`, `A02*`, `A05*`, `a06_*`) renamed
to semantic names in the same group as their extern declarations.

Scan residual after cleanup:

- `git grep -niE '(a0[1-6]|b0[1-8]|r1)'` on the documented globs reports only
  8 lines in `modules/dxgi_device/d3d11_stub.cpp` containing the Windows SDK
  COM interface `IDXGIAdapter1` (external ABI name, preserved deliberately).
- `git ls-files modules` path scan reports no task-number paths.

Re-verification after rename: `moon check` exit 0 (0 errors, 25 existing
warnings), `moon build` exit 0, `moon test` exit 0 with 228/228 tests passed.

## Phase 3: module wiring extensions

- `d2d_renderer`: `Renderer` now supports `Text` (DirectWrite `Segoe UI` /
  `en-US`, same wrapping policy as `directwrite`), `Image` via bound texture
  handles, resizeable offscreen targets, borrowed swapchain attachment,
  GPU-to-GPU back-buffer copy (`blit_to_backbuffer`), single-pixel back-buffer
  readback for validation, and explicit errors for unbound image resources.
  Module tests updated to 15 (text/image/resize).
- `texture_pool`: `TextureDevice` gained `update_texture`; real D3D11 stub
  uploads CPU pixel bytes through `UpdateSubresource`; pool gains `upload`;
  mock device tracks uploads. Stale handles still rejected before backend.
- `win32_window`: added `is_minimized`, `minimize`, `restore` FFI/methods and
  error stages; existing 11 tests still pass.
- `dxgi_device`: added public test-only `Device::inject_loss_for_test` used by
  controlled runtime rebuild verification.
- Re-verification: `moon test --target native` exit 0, 228/228 passed.

## Phase 4: runtime composition and staged integration tests

Created `runtime/` composition package (no module imports another module;
runtime imports all 14 packages and `contracts`, implementation stays in
modules):

- `graphics.mbt`: `GraphicsStack` owns window-borrowed DXGI device/swapchain,
  Direct2D renderer (offscreen target + swapchain back-buffer copy), DirectWrite
  measure engine, D3D11 texture backend and `texture_pool` pool. Rendering pins
  each `Image` ResourceId, binds it to the renderer, renders, blits to the
  back buffer, unpins, then presents once. Resize recreates the offscreen
  target and swapchain; controlled loss closes the renderer, recovers the
  device/swapchain, resizes back to the current dimensions, creates a new
  renderer and rebinds the existing pool so slot generations advance and stale
  ResourceIds are rejected.
- `frame_codec.mbt`: deterministic binary encoding/decoding of `FrameSnapshot`
  (seq, scale, all 8 DrawOp variants, UTF-8 text, damage rects) with magic,
  version, truncation, trailing-byte and unknown-opcode errors.
- `scene.mbt`: reactive scene using `reactive` Runtime/Signal/Computed/Effects,
  keyed `widget_tree` ComponentTree, incremental `layout` LayoutEngine,
  `input` Dispatcher with capture/target/bubble listeners and focus, `display_list`
  builder/publish snapshots, `animation` Timeline sampled by monotonic time,
  `spatial_index` visibility queries + damage normalization, and DirectWrite
  measure via `@c.Measure`.
- `metrics.mbt`: wraps `frame_stats` RenderStatsAggregator/FrameTimeSeries and
  records input/scene-build/submit phase timings + queue counters. JSON has no
  FPS/frame-rate fields; stage timings are explicitly renderer-reported.
- `app.mbt`: `DesktopRuntime` coordinates window events, resize, minimize
  pause/restore rebuild, animation scheduling, frame encoding through
  `TaskQueue::submit_latest_frame`, completion checksum/decode verification,
  render/present, controlled device rebuild, metrics reporting, and ordered
  shutdown (stop production -> queue shutdown/release -> scene dispose ->
  GPU release -> destroy window).

Runtime tests (14, all passing):
- graphics layer 1-3: real hidden Win32 window + hardware/WARP device clear,
  resize, present; asymmetric color blocks with clip/offset verified by
  back-buffer pixel reads; text (English/Chinese/emoji) and premultiplied
  semi-transparent image upload/draw verified; stale ResourceId rejected.
- scene layer 4: click toggles reactive color/label/focus, layout reuse on
  unchanged frames and wheel scroll (recomputed=0/reused=total), clip/offset
  snapshot validity, spatial row culling, focus + keyboard activation, keyed
  node removal blurring focus, animation monotonic sampling and idle
  `request_frame=false`, DPI scale/image snapshot.
- scheduling layer 5: codec roundtrip/truncation/malformed errors; TaskQueue
  owned-byte roundtrip with checksum, latest-frame sequence enforcement, pending
  cancel, idempotent shutdown/release; controlled device rebuild rejects stale
  ResourceId and renders/presents again.
- stats layer 6: RenderStats aggregation + frame series metrics JSON without
  derived FPS; end-to-end hidden runtime render/click/scroll/rebuild/resize/
  close flow; explicit WARP runtime path.

Module status: all 14 renamed module test suites still pass; total native tests
now 242, passed 242, failed 0 (`moon test --target native`).

## Phase 5: desktop example, smoke, release and performance handoff

Entry point: `examples/desktop/` (`desktop` executable). Default mode is an
interactive visible window with no exit timer; `--warp` forces WARP, `--smoke`
runs the timed scripted validation, and `--perf` runs a 10-second scripted
scroll performance experiment followed by a 2-second idle measurement. Reusable
timed wrappers: `scripts/smoke.ps1` and `scripts/perf.ps1`.

Build/test results:
- `moon check --target native`: exit 0, 0 errors, 35 warnings (25 existing
  module lint warnings + 10 runtime unused-field/error-annotation warnings).
- `moon build --target native`: exit 0.
- `moon build --target native --release`: exit 0 (desktop.exe built).
- `moon test --target native`: exit 0, 242/242 passed (re-verified twice
  after final cleanup, plus 10 repeated task_queue package runs).
- `moon test --target native --release`: exit 0, 242/242 passed.
- Interactive release launch check: process stayed alive after 4 seconds with
  no auto-exit timer, then was terminated externally.

Release smoke (`scripts/smoke.ps1`, three consecutive launches with per-run
60s timeout): all three rounds exited 0 and printed the expected image checks.
Each round recorded: hardware `Intel(R) Arc(TM) B390 GPU` LUID
`(high=0,low=76904)`, feature level `11_1`, `FLIP_DISCARD`,
`B8G8R8A8_UNORM`, borrowed HWND (`owns_window=false`); initial button pixel
`0xff3366cc`; scroll `scroll_y=96`, layout `reused=32 total=32`; clicked
button pixel `0xffcc6633`; resize width 1440 px; minimize paused (`render=false`);
restore pixel `0xffcc6633`; controlled rebuild recovery=1 with pixel
`0xffcc6633`; 8 frames, 8 queue submissions/completions, exit 0.

Release performance (`scripts/perf.ps1`, three 10s scroll runs, same 900x680
window/DPI/data/power mode, uniform 16667us budget):

| run | frames | layout p50/p95/p99 us | paint p50/p95/p99 us | present p50/p95/p99 us | work p50/p95/p99 us | work over budget | idle 2s frames / cpu |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 603 | 11 / 21 / 28 | 970 / 1378 / 1730 | 15515 / 16142 / 16378 | 16478 / 16876 / 17074 | 19.24% | 0 / 0 ms |
| 2 | 600 | 12 / 27 / 39 | 925 / 1388 / 1666 | 15543 / 16048 / 16259 | 16477 / 16779 / 17030 | 14.17% | 0 / 0 ms |
| 3 | 592 | 13 / 27 / 42 | 912 / 1373 / 1691 | 15488 / 16058 / 16629 | 16469 / 16793 / 17234 | 12.33% | 0 / 31 ms |

Additional observed phases (run 1 p50/p95/p99 us): input 14/22/24; scene build
57/98/117; submit 62/129/170. Frame series producer timestamp intervals:
p50 ≈ 16666us, p95 ≈ 16942-17027us, p99 ≈ 17234-22101us (run 3 had one
166ms outlier); no derived FPS is reported because the b08 schema explicitly
forbids conflating submit/present timing with display frame rate. Queue
counters showed zero checksum mismatches across all runs (603/603, 600/600,
592/591 completions). `present_us` includes the blocking Present call and is
reported as a stage timing only.

14-package integration table:

| locked id | semantic package | wired role | tests |
| --- | --- | --- | --- |
| a01 | win32_window | window/HWND/DPI/events/minimize/restore | 11 |
| a02 | dxgi_device | adapter/device/swapchain/present/recover | 16 |
| a03 | d2d_renderer | Direct2D fill/line/text/image/clip/offset/blit | 15 |
| a04 | directwrite | DirectWrite measure for scene text layout | 7 |
| a05 | texture_pool | device-bound texture create/upload/pin/generation | 16 |
| a06 | task_queue | owned-byte frame payload queue/checksum/latest | 10 |
| b01 | reactive | signals/computed/effects for UI state | 12 |
| b02 | layout | incremental flex layout/reuse | 18 |
| b03 | widget_tree | keyed tree, dirty markers, subtree removal | 13 |
| b04 | input | capture/target/bubble dispatch, focus, capture | 44 |
| b05 | display_list | display list build/validate/publish snapshot | 8 |
| b06 | animation | timeline/easing/pause/cancel/idle scheduling | 15 |
| b07 | spatial_index | rect/damage normalization, row visibility query | 17 |
| b08 | frame_stats | RenderStats aggregation, frame series, JSON | 25 |

Final naming scan: after removing the last residual local names (`r1`/`r2` in
`runtime/scheduling_wbtest.mbt`) and one comment reference, the documented
content scan reports only the 8 Windows SDK `IDXGIAdapter1` COM interface lines
in `modules/dxgi_device/d3d11_stub.cpp` (external ABI name, retained
deliberately); all modules/runtime/examples/scripts paths are free of task-number
names. The `task_queue` latest-frame test was also de-raced: the worker may
legitimately pick up frame 2 as running between the frame-2 and frame-3
submissions, so the test now accepts frame 2 either having been replaced while
pending or cancelled after becoming running, while still requiring frame 1 to be
cancelled, frame 2 to never succeed, frame 3 to succeed and no stray completions.
Stress-checked with 8 debug + 8 release package runs and full debug/release
suites (242/242 each).
Known limits / unresolved items:
- Real OS/driver-driven device loss was not forced; controlled rebuild uses the
  injected-loss hook on real D3D11 objects and verifies swapchain resize
  restoration, renderer/pool recreation, generation bump and stale ResourceId
  rejection.
- Physical mouse-wheel hardware and physically moving the window between
  DPI monitors were not automated; wheel input is exercised through the same
  contract event/input pipeline, and DPI scale is exercised on this machine's
  actual 192-DPI output (plus scaled snapshot tests).
- `TaskQueue` is a generic owned-byte queue, not a persistent render thread.
  GPU resources are centralized on the single UI/main owner thread; queue
  workers only perform owned-byte checksum tasks and no MoonBit GC pointers
  cross threads. A separate off-main persistent render thread remains a scope
  decision rather than a verified feature.
