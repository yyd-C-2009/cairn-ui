// Cairn UI persistent MathJax 4 TeX -> SVG typesetting worker.
// Protocol: UTF-8 JSON Lines over stdin/stdout. stdout carries protocol
// messages only; diagnostics go to stderr.
//
// Security notes:
//  - No shell, child process, network or arbitrary file access from formulas.
//  - MathJax is initialized from the pinned local node_modules tree only.
//  - `autoload` and `noundefined` are disabled so formulas cannot trigger
//    dynamic extension loading or silently render unknown commands.
//  - Inputs and outputs are bounded.

import { pathToFileURL } from 'node:url';
import { createInterface } from 'node:readline';
import process from 'node:process';

const PROTOCOL_VERSION = 1;
const MAX_SOURCE_CHARS = 20000;
const MAX_SVG_CHARS = 2 * 1024 * 1024;
const MAX_BATCH_ITEMS = 128;
const UNITS_PER_EM = 1000;

const stderrLog = (...args) => {
  try {
    process.stderr.write('[cairn-mathjax] ' + args.map(String).join(' ') + '\n');
  } catch {
    // stderr closed; nothing else to do
  }
};

let stdoutClosed = false;
function send(message) {
  if (stdoutClosed) return;
  try {
    process.stdout.write(JSON.stringify(message) + '\n');
  } catch (err) {
    stdoutClosed = true;
    stderrLog('stdout write failed', err && err.message);
  }
}

function errorResponse(id, code, message, documentVersion = null) {
  return {
    version: PROTOCOL_VERSION,
    id: id ?? null,
    ok: false,
    documentVersion,
    error: { code, message: String(message ?? 'unknown error') },
  };
}

async function loadMathJax() {
  const started = performance.now();
  const mod = await import('mathjax');
  const MathJax = mod.default ?? mod;
  // MathJax 4.1.3 node-main resolves component paths with Node's ESM loader.
  // On Windows the default helper hands `C:/...` to import(), which requires a
  // file:// URL. Wrap the loader hook so every local path is converted.
  if (MathJax.config && MathJax.config.loader) {
    const rawRequire = MathJax.config.loader.require;
    MathJax.config.loader.require = (file) => {
      if (/^[A-Za-z]:[\\/]/.test(file)) {
        return import(pathToFileURL(file).href);
      }
      return typeof rawRequire === 'function' ? rawRequire(file) : import(file);
    };
  }
  await MathJax.init({
    loader: { load: ['input/tex', 'output/svg'] },
    tex: {
      // AMS + newcommand/configmacros are preloaded offline. Disable
      // noundefined (unknown commands must error) and autoload (no dynamic
      // module loading driven by formula content).
      packages: { '[-]': ['noundefined', 'autoload'] },
      formatError: (jax, err) => {
        throw err;
      },
    },
    svg: {
      // Expand glyphs to independent path data so SVGs need no defs/use
      // wiring. `local` remains a future option gated on adapter tests.
      fontCache: 'none',
    },
  });
  const initMs = +(performance.now() - started).toFixed(3);
  const font = MathJax.startup.output.font;
  const params = font?.params ?? {};
  const exEm = typeof params.x_height === 'number' ? params.x_height : null;
  const axisEm = typeof params.axis_height === 'number' ? params.axis_height : null;
  return {
    MathJax,
    adaptor: MathJax.startup.adaptor,
    version: MathJax.version ?? 'unknown',
    initMs,
    fontName: MathJax.config?.output?.font ?? 'mathjax-newcm',
    fontFamily: 'NewComputerModern',
    exEm,
    axisEm,
    extensions: Array.isArray(MathJax.config?.tex?.packages)
      ? [...MathJax.config.tex.packages]
      : [],
  };
}

let mj = null;

function parseViewBox(value) {
  if (typeof value !== 'string') return null;
  const parts = value.trim().split(/[\s,]+/).map(Number);
  if (parts.length !== 4 || parts.some((n) => !Number.isFinite(n))) return null;
  if (parts[2] <= 0 || parts[3] <= 0) return null;
  return parts;
}

function finiteOrNull(v) {
  return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

async function renderOne(source, display) {
  if (typeof source !== 'string') {
    return { ok: false, error: { code: 'INVALID_REQUEST', message: 'source must be a string' } };
  }
  if (source.length > MAX_SOURCE_CHARS) {
    return {
      ok: false,
      error: {
        code: 'SOURCE_TOO_LONG',
        message: `source length ${source.length} exceeds limit ${MAX_SOURCE_CHARS}`,
      },
    };
  }
  if (source.trim().length === 0) {
    return { ok: false, error: { code: 'TEX_PARSE_ERROR', message: 'empty TeX source' } };
  }
  let node;
  try {
    node = await mj.MathJax.tex2svgPromise(source, { display: !!display });
  } catch (err) {
    const message = String((err && err.message) || err || 'TeX parse error');
    return { ok: false, error: { code: 'TEX_PARSE_ERROR', message } };
  }
  const svgNode = mj.adaptor.tags(node, 'svg')[0];
  if (!svgNode) {
    return {
      ok: false,
      error: { code: 'INTERNAL_ERROR', message: 'MathJax did not produce an <svg> element' },
    };
  }
  const svg = mj.adaptor.serializeXML(svgNode);
  if (svg.length > MAX_SVG_CHARS) {
    return {
      ok: false,
      error: {
        code: 'OUTPUT_TOO_LARGE',
        message: `SVG output length ${svg.length} exceeds limit ${MAX_SVG_CHARS}`,
      },
    };
  }
  // Guard against error/fallback output that MathJax did not reject.
  if (svg.includes('data-mjx-error') || svg.includes('data-mml-node="merror"')) {
    const m = svg.match(/data-mjx-error="([^"]*)"/);
    return {
      ok: false,
      error: {
        code: 'TEX_PARSE_ERROR',
        message: m ? m[1] : 'MathJax produced an error node',
      },
    };
  }
  if (svg.includes('<text')) {
    return {
      ok: false,
      error: {
        code: 'TEX_PARSE_ERROR',
        message: 'formula contains unrenderable text/error output',
      },
    };
  }
  if (!svg.includes('<path')) {
    return {
      ok: false,
      error: { code: 'INTERNAL_ERROR', message: 'MathJax SVG contains no vector paths' },
    };
  }
  const viewBox = parseViewBox(mj.adaptor.getAttribute(svgNode, 'viewBox'));
  if (!viewBox) {
    return {
      ok: false,
      error: { code: 'INTERNAL_ERROR', message: 'MathJax SVG has no valid viewBox' },
    };
  }
  // MathJax SVG viewBox: x, -ascent, width, ascent+depth (units = 1000/em).
  const widthEm = viewBox[2] / UNITS_PER_EM;
  const heightEm = viewBox[3] / UNITS_PER_EM;
  const ascentEm = -viewBox[1] / UNITS_PER_EM;
  const depthEm = heightEm - ascentEm;
  const metrics = {
    widthEm,
    heightEm,
    depthEm,
    ascentEm,
    axisEm: finiteOrNull(mj.axisEm),
    exEm: finiteOrNull(mj.exEm),
    unitsPerEm: UNITS_PER_EM,
  };
  const diagnostics = [];
  if (metrics.axisEm === null) {
    diagnostics.push({ code: 'METRIC_UNAVAILABLE', message: 'MathJax axis_height unavailable' });
  }
  if (metrics.exEm === null) {
    diagnostics.push({ code: 'METRIC_UNAVAILABLE', message: 'MathJax x_height unavailable' });
  }
  return { ok: true, svg, metrics, diagnostics };
}

function echoDocumentVersion(req) {
  if (req && Object.prototype.hasOwnProperty.call(req, 'documentVersion')) {
    return req.documentVersion;
  }
  return null;
}

async function handleRequest(req) {
  if (req === null || typeof req !== 'object' || Array.isArray(req)) {
    return errorResponse(null, 'INVALID_REQUEST', 'request must be a JSON object');
  }
  const id = req.id ?? null;
  const op = req.op;
  const version = req.version;
  if (version !== undefined && version !== PROTOCOL_VERSION) {
    return errorResponse(id, 'UNSUPPORTED_VERSION', `unsupported protocol version ${version}`);
  }
  if (typeof op !== 'string') {
    return errorResponse(id, 'INVALID_REQUEST', 'missing op');
  }
  if (op === 'ping') {
    return {
      version: PROTOCOL_VERSION,
      id,
      ok: true,
      pong: true,
      mathjaxVersion: mj.version,
      font: mj.fontName,
      ready: true,
    };
  }
  if (op === 'typeset') {
    const display = req.display === undefined ? true : !!req.display;
    const result = await renderOne(req.source, display);
    const documentVersion = echoDocumentVersion(req);
    if (!result.ok) {
      return {
        version: PROTOCOL_VERSION,
        id,
        ok: false,
        documentVersion,
        error: result.error,
      };
    }
    return {
      version: PROTOCOL_VERSION,
      id,
      ok: true,
      documentVersion,
      svg: result.svg,
      metrics: result.metrics,
      diagnostics: result.diagnostics,
    };
  }
  if (op === 'typeset_batch') {
    const items = req.items;
    if (!Array.isArray(items)) {
      return errorResponse(id, 'INVALID_REQUEST', 'typeset_batch requires an items array');
    }
    if (items.length > MAX_BATCH_ITEMS) {
      return errorResponse(
        id,
        'INVALID_REQUEST',
        `typeset_batch items ${items.length} exceeds limit ${MAX_BATCH_ITEMS}`,
      );
    }
    const results = [];
    for (const item of items) {
      const itemId = item && typeof item === 'object' ? (item.id ?? null) : null;
      if (!item || typeof item !== 'object') {
        results.push({
          version: PROTOCOL_VERSION,
          id: itemId,
          ok: false,
          error: { code: 'INVALID_REQUEST', message: 'batch item must be an object' },
        });
        continue;
      }
      const display = item.display === undefined ? true : !!item.display;
      const result = await renderOne(item.source, display);
      const documentVersion = echoDocumentVersion(item);
      if (result.ok) {
        results.push({
          version: PROTOCOL_VERSION,
          id: itemId,
          ok: true,
          documentVersion,
          svg: result.svg,
          metrics: result.metrics,
          diagnostics: result.diagnostics,
        });
      } else {
        results.push({
          version: PROTOCOL_VERSION,
          id: itemId,
          ok: false,
          documentVersion,
          error: result.error,
        });
      }
    }
    return {
      version: PROTOCOL_VERSION,
      id,
      ok: true,
      documentVersion: echoDocumentVersion(req),
      results,
    };
  }
  if (op === 'shutdown') {
    return { version: PROTOCOL_VERSION, id, ok: true, shutdown: true };
  }
  return errorResponse(id, 'UNSUPPORTED_OP', `unsupported op: ${op}`);
}

async function main() {
  try {
    mj = await loadMathJax();
  } catch (err) {
    stderrLog('fatal init error', err && err.stack ? err.stack : err);
    process.exitCode = 2;
    return;
  }
  stderrLog(
    `ready mathjax=${mj.version} font=${mj.fontName} initMs=${mj.initMs} exEm=${mj.exEm} axisEm=${mj.axisEm}`,
  );
  send({
    version: PROTOCOL_VERSION,
    type: 'ready',
    ready: true,
    protocolVersion: PROTOCOL_VERSION,
    mathjaxVersion: mj.version,
    font: mj.fontName,
    fontFamily: mj.fontFamily,
    exEm: mj.exEm,
    axisEm: mj.axisEm,
    unitsPerEm: UNITS_PER_EM,
    extensions: mj.extensions,
    initMs: mj.initMs,
    pid: process.pid,
  });

  const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
  let chain = Promise.resolve();
  let shuttingDown = false;
  rl.on('line', (line) => {
    if (shuttingDown) return;
    const text = line.trim();
    if (text.length === 0) return;
    chain = chain
      .then(async () => {
        if (shuttingDown) return;
        if (text.length > MAX_SOURCE_CHARS * 4 + 4096) {
          send(errorResponse(null, 'INVALID_REQUEST', 'request line exceeds size limit'));
          return;
        }
        let req;
        try {
          req = JSON.parse(text);
        } catch (err) {
          send(errorResponse(null, 'INVALID_JSON', err.message));
          return;
        }
        let res;
        try {
          res = await handleRequest(req);
        } catch (err) {
          stderrLog('request error', err && err.stack ? err.stack : err);
          res = errorResponse(
            req && typeof req === 'object' ? req.id ?? null : null,
            'INTERNAL_ERROR',
            err && err.message ? err.message : String(err),
          );
        }
        send(res);
        if (res && res.ok && res.shutdown) {
          shuttingDown = true;
          rl.close();
          // Flush stdout before exiting.
          process.stdout.write('', () => process.exit(0));
        }
      })
      .catch((err) => {
        stderrLog('chain error', err && err.stack ? err.stack : err);
      });
  });
  rl.on('close', () => {
    if (!shuttingDown) {
      shuttingDown = true;
      process.stdin.destroy();
      process.stdout.write('', () => process.exit(0));
    }
  });
}

main().catch((err) => {
  stderrLog('fatal', err && err.stack ? err.stack : err);
  process.exit(1);
});
