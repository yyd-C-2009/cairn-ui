// Minimal offline validation for the Cairn MathJax 4 worker.
// Spawns worker.mjs, verifies ready/ping/typeset/batch/error/shutdown over
// JSONL, and writes real SVG fixtures + manifest for the MoonBit SVG adapter
// tests. Usage: node smoke.mjs [--out <fixtures-dir>] [--no-fixtures]

import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';
import { mkdirSync, writeFileSync } from 'node:fs';
import process from 'node:process';

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, '..', '..');

const args = process.argv.slice(2);
let outDir = join(repoRoot, 'fixtures', 'mathjax');
let writeFixtures = true;
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--out' && i + 1 < args.length) outDir = resolve(args[++i]);
  if (args[i] === '--no-fixtures') writeFixtures = false;
}

const REQUIRED = [
  'y=\\frac{x^2}{a_n}',
  '\\sqrt{x^2+y^2}',
  '\\int_0^{\\infty}e^{-x^2}\\,dx',
  '\\sum_{i=1}^{n}i^2',
  '\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}',
];

const ACCEPTANCE = [
  'y=\\frac{x^2}{a_n}',
  'x_i^2+y_i^2=z^2',
  '\\frac{1}{1+\\frac{1}{x}}',
  '\\sqrt{x^2+y^2}',
  '\\sqrt[n]{x}',
  '\\sum_{i=1}^{n}i^2',
  '\\prod_{k=1}^{n}k',
  '\\int_0^\\infty e^{-x^2}\\,dx',
  '\\lim_{x\\to0}\\frac{\\sin x}{x}',
  '\\left(\\frac{x+1}{x-1}\\right)^2',
  '\\alpha+\\beta=\\gamma',
  '\\mathbf{A}\\mathbf{x}=\\mathbf{b}',
  '\\mathbb{R}^{n\\times n}',
  '\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}',
  '\\begin{cases}x^2 & x\\geq0\\\\-x & x<0\\end{cases}',
  '\\begin{aligned}a&=b+c\\\\d&=e+f\\end{aligned}',
  '\\bar{x}=\\frac{1}{n}\\sum_{i=1}^{n}x_i',
  'u_A=\\sqrt{\\frac{\\sum_{i=1}^{n}(x_i-\\bar{x})^2}{n(n-1)}}',
  'u_c^2=\\sum_{i,j}\\frac{\\partial f}{\\partial x_i}\\frac{\\partial f}{\\partial x_j}\\operatorname{cov}(x_i,x_j)',
  'y=(1.234\\pm0.005)\\,\\mathrm{m}',
];

const EXTRA = [
  '\\frac{a+b}{c-d}',
  'x^{y^z}',
  'a_{i,j}',
  '\\oint_C \\vec{F}\\cdot d\\vec{r}',
  '\\sqrt[3]{\\frac{1}{x}}',
  '\\begin{bmatrix}1&0\\\\0&1\\end{bmatrix}',
  '\\mathbf{A}^{-1}',
  '\\hat{x}+\\tilde{y}',
  '\\overline{AB}',
  '\\underline{xy}',
  '\\lim_{n\\to\\infty}\\left(1+\\frac{1}{n}\\right)^n',
  '\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}',
  '\\prod_{p\\ \\text{prime}} \\frac{1}{1-p^{-s}}',
  '\\left[\\sqrt{x}+\\sqrt{y}\\right]',
  '\\begin{aligned}\\sin^2 x+\\cos^2 x&=1\\\\\\tan x&=\\frac{\\sin x}{\\cos x}\\end{aligned}',
];

function assert(cond, msg) {
  if (!cond) throw new Error('SMOKE FAIL: ' + msg);
}

class WorkerClient {
  constructor() {
    this.child = spawn(process.execPath, [join(here, 'worker.mjs')], {
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });
    this.buf = '';
    this.nextId = 1;
    this.pending = new Map();
    this.readyPromise = new Promise((resolveReady, rejectReady) => {
      this.resolveReady = resolveReady;
      this.rejectReady = rejectReady;
    });
    this.stderr = '';
    this.child.stdout.setEncoding('utf8');
    this.child.stderr.setEncoding('utf8');
    this.child.stderr.on('data', (d) => {
      this.stderr += d;
    });
    this.child.stdout.on('data', (chunk) => {
      this.buf += chunk;
      let nl;
      while ((nl = this.buf.indexOf('\n')) >= 0) {
        const line = this.buf.slice(0, nl).trim();
        this.buf = this.buf.slice(nl + 1);
        if (!line) continue;
        let msg;
        try {
          msg = JSON.parse(line);
        } catch (e) {
          this.rejectReady(new Error('non-JSON stdout line: ' + line));
          continue;
        }
        if (msg.type === 'ready') {
          this.readyMessage = msg;
          this.resolveReady(msg);
        } else if (msg.id !== undefined && this.pending.has(msg.id)) {
          const p = this.pending.get(msg.id);
          this.pending.delete(msg.id);
          p.resolve(msg);
        }
      }
    });
    this.child.on('exit', (code) => {
      this.exitCode = code;
      for (const p of this.pending.values()) {
        p.reject(new Error('worker exited before response'));
      }
      this.pending.clear();
      if (!this.readyMessage) {
        this.rejectReady(new Error('worker exited before ready; stderr=' + this.stderr));
      }
    });
  }
  request(req) {
    const id = req.id ?? this.nextId++;
    const payload = { version: 1, id, ...req };
    return new Promise((resolveReq, rejectReq) => {
      this.pending.set(id, { resolve: resolveReq, reject: rejectReq });
      this.child.stdin.write(JSON.stringify(payload) + '\n');
    });
  }
  async close() {
    if (this.exitCode !== undefined) return this.exitCode;
    await this.request({ op: 'shutdown' });
    return await new Promise((resolveExit) => {
      const timer = setTimeout(() => {
        this.child.kill();
        resolveExit(-1);
      }, 3000);
      this.child.once('exit', (code) => {
        clearTimeout(timer);
        resolveExit(code);
      });
    });
  }
}

async function main() {
  const client = new WorkerClient();
  const ready = await client.readyPromise;
  console.log(
    `READY mathjax=${ready.mathjaxVersion} font=${ready.font} initMs=${ready.initMs} exEm=${ready.exEm} axisEm=${ready.axisEm}`,
  );
  assert(ready.protocolVersion === 1, 'protocol version');
  assert(ready.mathjaxVersion.startsWith('4.'), 'MathJax 4 expected, got ' + ready.mathjaxVersion);
  assert(ready.font === 'mathjax-newcm', 'expected New Computer Modern font, got ' + ready.font);
  assert(typeof ready.exEm === 'number' && ready.exEm > 0 && ready.exEm !== 0.5, 'real ex ratio expected, got ' + ready.exEm);
  assert(ready.extensions.includes('ams'), 'AMS extension available');

  const pong = await client.request({ op: 'ping' });
  assert(pong.ok && pong.pong, 'ping failed');

  // Minimal required samples.
  for (const source of REQUIRED) {
    const res = await client.request({ op: 'typeset', source, display: true });
    assert(res.ok, 'typeset failed for ' + source + ': ' + JSON.stringify(res.error));
    assert(typeof res.svg === 'string' && res.svg.startsWith('<svg'), 'svg element expected');
    assert(res.svg.includes('<path'), 'real vector path expected');
    assert(!res.svg.includes('<image') && !res.svg.includes('base64'), 'no raster output');
    assert(res.metrics && res.metrics.widthEm > 0 && res.metrics.heightEm > 0, 'metrics positive');
    assert(res.metrics.depthEm >= 0, 'depth non-negative');
    assert(res.metrics.axisEm === 0.25, 'math axis from font params');
  }
  console.log(`MINIMAL_SAMPLES ok=${REQUIRED.length}`);

  // Error request must not break subsequent requests.
  const bad = await client.request({ op: 'typeset', source: '\\frac{1}{', display: true });
  assert(bad.ok === false && bad.error.code === 'TEX_PARSE_ERROR', 'parse error expected');
  const unknown = await client.request({ op: 'typeset', source: '\\zzz', display: true });
  assert(unknown.ok === false && unknown.error.code === 'TEX_PARSE_ERROR', 'unknown command error expected');
  const empty = await client.request({ op: 'typeset', source: '', display: true });
  assert(empty.ok === false && empty.error.code === 'TEX_PARSE_ERROR', 'empty source error expected');
  const badOp = await client.request({ op: 'nope' });
  assert(badOp.ok === false && badOp.error.code === 'UNSUPPORTED_OP', 'unsupported op expected');
  const afterBad = await client.request({ op: 'typeset', source: 'x^2', display: false });
  assert(afterBad.ok, 'request after error failed');
  console.log('ERROR_RECOVERY ok');

  // Inline vs display metrics and batch.
  const batchSources = [...ACCEPTANCE, ...EXTRA];
  const seen = new Set();
  const uniqueSources = batchSources.filter((s) => {
    if (seen.has(s)) return false;
    seen.add(s);
    return true;
  });
  const batch = await client.request({
    op: 'typeset_batch',
    items: uniqueSources.map((source, i) => ({
      id: `f${String(i).padStart(2, '0')}`,
      source,
      display: true,
      fontSizeDip: 20,
      documentVersion: 42,
    })),
  });
  assert(batch.ok && batch.results.length === uniqueSources.length, 'batch result count');
  let okCount = 0;
  if (writeFixtures) {
    mkdirSync(outDir, { recursive: true });
  }
  const manifest = {
    generatedBy: 'tools/mathjax/smoke.mjs',
    protocolVersion: ready.protocolVersion,
    mathjaxVersion: ready.mathjaxVersion,
    font: ready.font,
    fontFamily: ready.fontFamily,
    exEm: ready.exEm,
    axisEm: ready.axisEm,
    unitsPerEm: ready.unitsPerEm,
    samples: [],
  };
  for (let i = 0; i < batch.results.length; i++) {
    const res = batch.results[i];
    const source = uniqueSources[i];
    assert(res.ok, 'batch item failed for ' + source + ': ' + JSON.stringify(res.error));
    assert(res.documentVersion === 42, 'documentVersion echo');
    assert(res.svg.includes('<path'), 'batch path');
    assert(res.metrics.widthEm > 0 && Number.isFinite(res.metrics.heightEm), 'batch metrics');
    okCount++;
    const file = `formula_${String(i).padStart(2, '0')}.svg`;
    if (writeFixtures) {
      writeFileSync(join(outDir, file), res.svg, 'utf8');
    }
    manifest.samples.push({
      index: i,
      file,
      source,
      display: true,
      metrics: res.metrics,
      svgBytes: res.svg.length,
    });
  }
  if (writeFixtures) {
    writeFileSync(join(outDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n', 'utf8');
  }
  console.log(`FIXTURES count=${okCount} dir=${writeFixtures ? outDir : '(not written)'}`);
  assert(okCount >= 30, 'at least 30 real MathJax fixtures required, got ' + okCount);

  const exitCode = await client.close();
  assert(exitCode === 0, 'worker shutdown exit code ' + exitCode);
  // Verify no remaining child process is left behind.
  assert(client.child.exitCode === 0 || client.child.exitCode === null, 'worker exit code');
  console.log('SHUTDOWN ok exit=0');
  console.log(
    `SUMMARY mathjax=${ready.mathjaxVersion} font=${ready.font} fixtures=${okCount} errors=recovered childExited=${client.child.exitCode === 0}`,
  );
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : err);
  process.exit(1);
});
