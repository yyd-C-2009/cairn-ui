# Cairn MathJax 4 runtime (tools/mathjax)

Pinned offline TeX -> SVG typesetting worker for Cairn UI R4.4.

## Pinned dependencies

- `mathjax@4.1.3` (Apache-2.0) — official MathJax 4 npm package.
- `@mathjax/mathjax-newcm-font@4.1.3` (Apache-2.0) — New Computer Modern
  vector metrics/outlines used by MathJax 4 SVG output.
- Node.js 20+ (verified locally with Node.js v24.24.0). Node.js is a
  development/runtime prerequisite and is not vendored in this repository.

`package-lock.json` pins exact versions and integrity hashes. Do not commit
`node_modules/` or npm caches.

## Install / verify

From the repository root (`cairn-ui`):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup-mathjax.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-mathjax.ps1
```

`setup-mathjax.ps1` runs `npm ci` in this directory using the lockfile; it
does not modify the system Node.js installation or install global packages.
`check-mathjax.ps1` is read-only and reports Node, MathJax, font resource and
minimal formula failures.

Environment overrides used by the native MoonBit host:

- `CAIRN_NODE` — explicit `node.exe` path.
- `CAIRN_MATHJAX_WORKER` — explicit `worker.mjs` path. Otherwise the host
  searches upward from the desktop executable directory and then the current
  directory for `tools/mathjax/worker.mjs`, so the Release EXE can start from
  any working directory.

## Worker protocol (version 1, UTF-8 JSON Lines)

- stdin: one JSON request per line, stdout: one protocol message per line.
  stdout never contains logs; diagnostics go to stderr.
- Request ids are echoed; requests are processed sequentially in arrival order.
- Ops: `ping`, `typeset`, `typeset_batch`, `shutdown`.
- Startup emits `{ "version": 1, "type": "ready", "ready": true, ... }` with
  protocol version, MathJax version, font name, ex/axis ratios, units/em,
  available extensions and initialization time.
- Errors use `{ "ok": false, "error": { "code": "...", "message": "..." } }`
  and never break subsequent requests. Codes include `TEX_PARSE_ERROR`,
  `INVALID_REQUEST`, `INVALID_JSON`, `UNSUPPORTED_OP`, `SOURCE_TOO_LONG`,
  `OUTPUT_TOO_LARGE`, `INTERNAL_ERROR`.
- Limits: source <= 20000 chars, SVG <= 2 MiB, batch <= 128 items.

Example `typeset` response metrics are derived from MathJax's actual SVG
`viewBox` and font parameters (`font.params.x_height` = 0.442 ex/em,
`font.params.axis_height` = 0.25 em; SVG viewBox units = 1000/em). No field
assumes `1ex = 0.5em`.

MathJax is initialized with `input/tex` (base + AMS + newcommand + configmacros
+ textmacros + require) and `output/svg`, `svg.fontCache = 'none'`. The
`noundefined` and `autoload` packages are disabled so unknown commands error
deterministically and formulas cannot trigger dynamic extension loading.
All resources come from the local installed package tree; there is no network,
shell, child-process or arbitrary file access from formulas.

## Smoke test and fixtures

`node smoke.mjs` spawns the worker, validates ping/typeset/errors/batch/
shutdown, and writes real MathJax SVG fixtures to `cairn-ui/fixtures/mathjax/`
(35 formulas + `manifest.json`). `node smoke.mjs --no-fixtures` only validates.

The MoonBit SVG adapter regression tests read those fixtures in
`modules/svg/mathjax_svg_test.mbt`.

## License notices

See `THIRD_PARTY_NOTICES.md` for Apache-2.0 attribution for MathJax and the
New Computer Modern font package. The repository does not redistribute
`node_modules`; production/packaging must include the license texts if the
dependencies are distributed.
