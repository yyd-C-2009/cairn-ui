#!/usr/bin/env node
// R5 E12 cross-frontend replay comparison.
// Runs the new desktop app headless replay and compares every kernel result /
// diagnostic (raw JSON) against the browser kernel bundle (kernel.js, built
// from the same cairn-measure source). Numeric comparison uses a stricter
// relative tolerance (1e-9) than the existing Web acceptance (1e-6); units,
// uncertainty, chart segments and diagnostics are compared as structured JSON.
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const cairnUiRoot = resolve(here, "..");
const measureRoot = process.env.CAIRN_MEASURE_REPO || resolve(cairnUiRoot, "..", "..", "cairn-measure");
const appExe = process.env.CAIRN_R5_EXE || join(
  cairnUiRoot, "apps", "cairn-measure", "_build", "native", "release", "build",
  "yyd-C-2009", "cairn-measure-app", "cairn-measure-app.exe",
);
const kernelPath = join(measureRoot, "src", "web", "js", "kernel.js");
if (!existsSync(appExe)) {
  console.error("missing R5 app exe:", appExe);
  process.exit(2);
}
if (!existsSync(kernelPath)) {
  console.error("missing browser kernel.js:", kernelPath);
  process.exit(2);
}
const require = createRequire(import.meta.url);
require(kernelPath);
const kernel = globalThis.CairnMeasure;
if (!kernel || typeof kernel.runCells !== "function") {
  console.error("kernel.js did not expose CairnMeasure.runCells");
  process.exit(2);
}

const docs = process.argv.slice(2);
if (!docs.length) {
  console.error("usage: node scripts/r5-replay-compare.mjs <doc.cmeasure>...");
  process.exit(2);
}

const tmp = mkdtempSync(join(tmpdir(), "cairn-r5-replay-"));
let failures = 0;
function fail(doc, msg) {
  failures++;
  console.error(`  FAIL ${doc}: ${msg}`);
}
function nearNum(a, b) {
  if (!Number.isFinite(a) || !Number.isFinite(b)) return Object.is(a, b);
  return Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b));
}
function compareJson(doc, path, appVal, kerVal) {
  if (typeof appVal === "number" && typeof kerVal === "number") {
    if (!nearNum(appVal, kerVal)) fail(doc, `${path}: number ${appVal} vs kernel ${kerVal}`);
    return;
  }
  if (appVal === null || kerVal === null || typeof appVal !== "object" || typeof kerVal !== "object") {
    if (appVal !== kerVal) fail(doc, `${path}: ${JSON.stringify(appVal)} vs kernel ${JSON.stringify(kerVal)}`);
    return;
  }
  if (Array.isArray(appVal) || Array.isArray(kerVal)) {
    if (!Array.isArray(appVal) || !Array.isArray(kerVal)) {
      fail(doc, `${path}: array/object mismatch`);
      return;
    }
    if (appVal.length !== kerVal.length) {
      fail(doc, `${path}: array len ${appVal.length} vs ${kerVal.length}`);
      return;
    }
    for (let i = 0; i < appVal.length; i++) compareJson(doc, `${path}[${i}]`, appVal[i], kerVal[i]);
    return;
  }
  const ak = Object.keys(appVal).sort();
  const bk = Object.keys(kerVal).sort();
  if (ak.join(",") !== bk.join(",")) {
    fail(doc, `${path}: keys ${ak.join(",")} vs ${bk.join(",")}`);
    return;
  }
  for (const k of ak) compareJson(doc, `${path}.${k}`, appVal[k], kerVal[k]);
}

for (const docPath of docs) {
  const base = docPath.split(/[\\/]/).pop();
  const outPath = join(tmp, base + ".replay.json");
  const r = spawnSync(appExe, ["--headless-replay", docPath, "--out", outPath], {
    encoding: "utf8", timeout: 120000, maxBuffer: 64 * 1024 * 1024,
  });
  if (r.status !== 0 || !existsSync(outPath)) {
    fail(base, `headless replay failed exit=${r.status} ${String(r.stdout || "").slice(0, 300)}`);
    continue;
  }
  let app;
  try {
    app = JSON.parse(readFileSync(outPath, "utf8"));
  } catch (e) {
    fail(base, `app replay JSON parse failed: ${e.message}`);
    continue;
  }
  if (app.roundtrip_ok !== true) fail(base, "document roundtrip_ok=false");
  if (!app.request) {
    fail(base, "app replay missing request payload");
    continue;
  }
  let resp;
  try {
    resp = JSON.parse(kernel.runCells(app.request));
  } catch (e) {
    fail(base, `browser kernel request failed: ${e.message}`);
    continue;
  }
  if (typeof resp !== "object" || resp === null) {
    fail(base, "browser kernel returned non-object response");
    continue;
  }
  const appCells = new Map((app.cells || []).map((c) => [c.id, c]));
  if (Boolean(app.ok) !== Boolean(resp.ok)) {
    fail(base, `ok mismatch app=${app.ok} kernel=${resp.ok}`);
  }
  const resById = new Map();
  for (const rr of (resp.results || [])) resById.set(String(rr.id), rr);
  // Every kernel result must appear as the app cell raw result.
  for (const [id, rr] of resById) {
    const cell = appCells.get(id);
    if (!cell) {
      fail(base, `kernel result ${id} missing in app cells`);
    } else if (cell.raw === undefined) {
      fail(base, `app cell ${id} missing raw result`);
    } else {
      compareJson(base, `result[${id}]`, cell.raw, rr);
    }
  }
  // Any app raw result must exist in kernel results too.
  for (const cell of (app.cells || [])) {
    if (cell.raw !== undefined && !resById.has(cell.id)) {
      fail(base, `app raw result ${cell.id} absent from kernel response`);
    }
  }
  // Cell diagnostics (code/message/line/col) must match the kernel response.
  const errByCell = new Map();
  for (const e of (resp.errors || [])) {
    const cid = String(e.cell ?? "");
    if (!cid) continue;
    if (!errByCell.has(cid)) errByCell.set(cid, []);
    errByCell.get(cid).push(e);
  }
  for (const cell of (app.cells || [])) {
    const appErrs = (cell.errors || []).map((e) => ({
      code: e.code, message: e.message, line: e.line, col_start: e.col_start, col_end: e.col_end,
    }));
    const kerErrs = (errByCell.get(cell.id) || []).map((e) => ({
      code: e.code ?? "", message: e.message ?? "", line: e.line ?? 1,
      col_start: e.col_start ?? 1, col_end: e.col_end ?? 1,
    }));
    compareJson(base, `errors[${cell.id}]`, appErrs, kerErrs);
  }
  console.log(`  PASS ${base} cells=${(app.cells || []).length} results=${resById.size} errors=${(resp.errors || []).length}`);
}
rmSync(tmp, { recursive: true, force: true });
if (failures > 0) {
  console.error(`R5_REPLAY_COMPARE_FAILED failures=${failures}`);
  process.exit(1);
}
console.log(`R5_REPLAY_COMPARE_OK docs=${docs.length}`);
