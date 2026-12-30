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
- [ ] Merge locked commits
- [ ] Baseline checks/build/tests and report review
- [ ] Semantic rename and symbol cleanup
- [ ] Runtime wiring layers
- [ ] Desktop example + smoke/perf validation
- [ ] Final handoff record
