# A01 Win32 Window Report

Task: implement `@c.Window`, HWND lifecycle, DPI and event queue under
`modules/a01/` only. No shared contracts, mocks, other modules, or wiring were
modified. All changes are left uncommitted.

## Public interfaces

Package: `yyd-C-2009/cairn-ui/modules/a01` (import as `@a01`; native target only).

Window/FFI facade:
- `create_hidden_window(title : String, width_dip : Double, height_dip : Double) -> Result[Win32Window, WindowError]`
  creates a Win32 window without `ShowWindow`. Tests and normal setup use this.
- `create_visible_window(title, width_dip, height_dip) -> Result[Win32Window, WindowError]`
  creates and shows a window. Only the manual example calls it.
- `init_dpi_awareness() -> Result[Unit, WindowError]` enables per-monitor-v2
  DPI awareness (fallback `SetProcessDPIAware`; already-set process is success).
- `Win32Window` implements `@c.Window` (`poll` and `invalidate`).
- `Win32Window::hwnd(self) -> UInt64` returns a borrowed HWND; valid only while
  the wrapper is open and not destroyed. Ownership remains with `Win32Window`.
- `Win32Window::close`, `is_open`, `dpi`, `scale`, `width_px`, `height_px`,
  `width_dip`, `height_dip`, `size_px`, `size_dip`.
- `Win32Window::pump() -> Int32`, `poll_event() -> @c.InputEvent?`,
  `wait_for_message()`, `request_close()` (posts `WM_CLOSE`), `resize(width_dip,
  height_dip) -> Result[Unit, WindowError]`.
- `Win32Window::invalidate_region(damage)`, `take_damage()`,
  `pending_damage_count()`, `should_close()`, `dropped_events()`, `queue_len()`,
  `queue_is_empty()`.
- `WindowError { stage : ErrorStage; code : Int32 }`, `WindowError::new`,
  `WindowError::message`; `ErrorStage::from_code`, `ErrorStage::to_code`.
  Stages preserve the native `GetLastError()` code and failing step.

Pure deterministic core (also used by `Win32Window`):
- `WindowState` (`new`, `dpi`, `scale`, `width_px`, `height_px`, `width_dip`,
  `height_dip`, `set_dpi`, `apply_resize`, `apply_dpi_change`, `request_close`,
  `mark_destroyed`, `should_close`, `is_destroyed`).
- `WindowModel` (`new`, `new_with_capacity`, state forwarding methods,
  `enqueue_raw`, `enqueue`, `pop_event`, `queue_len`, `queue_is_empty`,
  `dropped_events`, `clear_queue`, `invalidate_region`,
  `pending_damage_count`, `take_damage`, `clear_damage`). It also implements
  `@c.Window`.
- `RawEventKind` (`Move`, `Down`, `Up`, `Wheel`, `KeyDown`, `KeyUp`, `Focus`,
  `Blur`) plus `to_code`/`from_code`; `RawEvent`;
  `event_kind_of_raw`, `input_event_from_raw`.
- `EventQueue` (`new`, `capacity`, `len`, `is_empty`, `dropped`, `push`, `pop`,
  `clear`). Fixed logical capacity; when full the newest event is dropped and
  counted.
- DPI helpers: `DEFAULT_DPI` (96), `normalize_dpi`, `scale_for_dpi`,
  `px_to_dip`, `dip_to_px`; `WHEEL_UNITS_PER_NOTCH` (120),
  `wheel_delta_notches`; `ERROR_NOT_IMPLEMENTED`.
- C FFI stub in `modules/a01/win32_stub.c`, declared with `options("native-stub":
  [ "win32_stub.c" ])`.

## Commands and real results

Run from the worktree root `C:/workspace/Projects/cairnui/cairn-ui-tasks/A01`:

1. `moon check --target native` — exit 0, no diagnostics
   (`Finished. moon: ...`).
2. `moon test --target native modules/a01` — exit 0,
   `Total tests: 11, passed: 11, failed: 0.`
   C stub compiled with MSVC with no warnings after fixing the `IDC_ARROW` cast.
3. `moon build --target native modules/a01/example` — exit 0, produced
   `_build/native/debug/build/modules/a01/example/example.exe`.
4. `moon run --target native modules/a01/example -- --hidden-selftest` — exit 0,
   real hidden HWND lifecycle on this machine:
   `hwnd=29624682`, `dpi=192`, `scale=2`, `client_px=640x400`,
   `after_resize_px=800x600`, `hidden-selftest PASS`.
   This creates a hidden window only (never `ShowWindow`), verifies real
   create/resize/WM_CLOSE/destroy/close state. It is a manual smoke check, not an
   automated test dependency.
5. `moon fmt` — exit 0. `git status --short --untracked-files=all` showed only
   `modules/a01/` paths (including generated `modules/a01/pkg.generated.mbti` and
   `modules/a01/example/pkg.generated.mbti`).

Automated headless tests in `modules/a01/window_wbtest.mbt` cover:
- empty queue / empty model poll returns `None`;
- FIFO queue order, overflow drop counter, clear and capacity reuse;
- resize updates pixel size, DIP size (`scale = dpi / 96`), and clamps negatives;
- close-window request (`request_close` -> `should_close`), destroyed state;
- wheel sign (`+120 -> +1.0`, `-120 -> -1.0`, `+240 -> +2.0`) and non-wheel
  delta 0, plus physical-to-DIP coordinates and event metadata;
- DPI scale conversion, invalid DPI fallback, DIP/pixel rounding;
- `WM_DPICHANGED`-style state update and event DPI capture/fallback;
- invalidation accumulation, skipping non-positive rectangles, `take_damage`
  clearing;
- raw event kind code round trip and error stage/message mapping;
- `WindowModel` through the `@c.Window` trait (`poll`, `invalidate`).

## Untested / limits

- The visible manual example (`moon run --target native modules/a01/example`
  without `--hidden-selftest`) was not run, by instruction; it is compiled only.
  It creates the only visible window path.
- Real interactive mouse/keyboard/focus input and real mouse-wheel hardware were
  not exercised. Wheel sign/normalization is verified deterministically on raw
  `WM_MOUSEWHEEL` sign convention (`+120` = wheel up positive).
- `WM_DPICHANGED` was not triggered by physically moving a window between
  monitors; DPI state transitions are tested on the pure model and hidden
  selftest observed system DPI 192 initial scaling.
- Non-Windows fallback stubs compile in principle but were not built/tested here.
- No `Drop`/GC finalizer: explicit `close()` is required. Automated tests do not
  create OS windows; the hidden selftest is a separate manual command.
- No contract blockers found. No shared files needed changes.

## Resource release and lifetime

- C context (`CairnA01Window`) is allocated with `HeapAlloc` in
  `cairn_a01_create_window`; the UTF-8 title is borrowed only for the call and
  converted to a temporary UTF-16 buffer that is freed before return.
- `Win32Window::close` sets the MoonBit handle to 0 first, calls
  `cairn_a01_destroy`, which destroys the `HWND` via `DestroyWindow` (if still
  alive, `WM_DESTROY` clears the context's hwnd), clears the magic, and
  `HeapFree`s the context. It then marks the model destroyed and clears queued
  events and pending damage. Repeated `close` on the same wrapper is a no-op.
- `WM_CLOSE` only sets the close request (`should_close()` becomes true); the
  owner must call `close()` to destroy the window. `request_close()` posts
  `WM_CLOSE`, so callers must `pump()`/`poll()` before observing it.
- The borrowed HWND from `hwnd()` must not be destroyed externally; it is valid
  only until `close()`/`WM_DESTROY`. No MoonBit GC pointer crosses into C; C
  receives fixed-width handles/integers and a borrowed UTF-8 `Bytes` during
  creation. Event storage is C-side fixed ring + MoonBit value queue.
- Events are dropped newest-first only when the queue capacity is exceeded;
  both C and MoonBit drop counts are exposed through `dropped_events()`.

## Wiring requirements for later integration

- Import `yyd-C-2009/cairn-ui/modules/a01` as `@a01`; package is
  `supported_targets = "native"` and requires the Windows C compiler/linker.
  `win32_stub.c` links `user32.lib` and `gdi32.lib` via MSVC `#pragma comment`;
  no third-party libraries.
- Create on the UI main thread only. Call `init_dpi_awareness()` before window
  creation if strict DPI initialization is desired (create also attempts it
  best-effort). Call `pump()` (or `poll()`/`poll_event()`, which pump) in the
  frame/event loop, and call `close()` on shutdown.
- Use `create_hidden_window` for non-visible/test flows; reserve
  `create_visible_window` for the actual app/manual example.
- Contract events have `target = NodeId { value: 0 }` (hit testing belongs to
  B04); coordinates are DIP, wheel delta is in notches with wheel-up positive,
  and `time_us` is monotonic microseconds from `QueryPerformanceCounter`.
- `invalidate` records damage rectangles in DIPs (ignores non-positive w/h) and
  calls `InvalidateRect`; call `take_damage()` to drain the accumulated region.
- The exposed HWND is borrowed: A02/A03/A05 must not destroy it; if they retain
  it beyond a call they must respect the wrapper lifetime. Rendering thread
  resources and cross-thread rules remain with later modules.
