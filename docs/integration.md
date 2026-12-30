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
