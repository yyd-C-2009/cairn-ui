# Cairn UI

Windows / MoonBit native desktop UI stack. The `integration/desktop` branch
wires all 14 module packages into the `runtime` composition package and an
interactive `examples/desktop` program. See `docs/integration.md` for source
lock audit, rename log, staged tests, hardware evidence and unresolved items.
`TASKS.md`, `DSH.md`, `MOON365.md` and module `REPORT.md` files remain as
historical R0/R1 records; `R2.lock` records the locked module commits.

## Module packages

Semantic packages under `modules/`: `win32_window`, `dxgi_device`,
`d2d_renderer`, `directwrite`, `texture_pool`, `task_queue`, `reactive`,
`layout`, `widget_tree`, `input`, `display_list`, `animation`, `spatial_index`,
`frame_stats`. Shared contracts live in `contracts/`, local mocks in `mocks/`,
composition in `runtime/`, and the desktop entry point in `examples/desktop/`.

## Build and test

```powershell
moon check --target native
moon build --target native
moon build --target native --release
moon test --target native
moon test --target native --release
```

## Run the desktop demo

```powershell
# Interactive window (no exit timer; close the window to exit)
moon run --target native --release examples/desktop

# Explicit WARP instead of hardware adapter selection
moon run --target native --release examples/desktop -- --warp

# Scripted smoke mode (startup, scroll, resize, minimize/restore, rebuild, close)
moon run --target native --release examples/desktop -- --smoke

# 10-second scroll performance run + 2-second idle measurement
moon run --target native --release examples/desktop -- --perf

# Reusable timed scripts (run after release build)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/perf.ps1
```
