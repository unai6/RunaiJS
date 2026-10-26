// Loaded into every fresh JSContext before the user's code runs.
// `__native` is provided by Evaluator.swift; acorn.js, sucrase.js and webcompat.js are loaded
// just before this file, and web.js just after it.
(function (global) {
  "use strict";
  const N = global.__native;
  const MAIN = /main\.js:(\d+)/;

  // ---------------------------------------------------------------------------
  // Value formatting (a small util.inspect)

  const IDENT = /^[A-Za-z_$][\w$]*$/;
  const MAX_ITEMS = 100;
  const MAX_DEPTH = 3;
  const MAX_LENGTH = 2000;
  // Classes whose state is private (Headers, URL, Blob, …) return a plain object to show from this method.
  const INSPECT = Symbol.for("runaijs.inspect");

  function quote(s) {
    return "'" + s.replace(/\\/g, "\\\\").replace(/'/g, "\\'").replace(/\n/g, "\\n").replace(/\t/g, "\\t") + "'";
  }

  function fmt(value, depth, seen) {
    switch (typeof value) {
      case "undefined": return "undefined";
      case "string": return quote(value);
      case "number": return Object.is(value, -0) ? "-0" : String(value);
      case "bigint": return value + "n";
      case "boolean": return String(value);
      case "symbol": return value.toString();
      case "function": {
        const src = Function.prototype.toString.call(value);
        if (/^class\b/.test(src)) return `[class ${value.name || "(anonymous)"}]`;
        return `[Function: ${value.name || "(anonymous)"}]`;
      }
    }
    if (value === null) return "null";
    if (seen.has(value)) return "[Circular]";

    if (value instanceof Error) return `${value.name}: ${value.message}`;
    if (value instanceof Date) return isNaN(value) ? "Invalid Date" : value.toISOString();
    if (value instanceof RegExp) return String(value);
    if (value instanceof Promise) return "Promise { <pending> }";
    if (value instanceof WeakMap) return "WeakMap { <items unknown> }";
    if (value instanceof WeakSet) return "WeakSet { <items unknown> }";
    if (typeof value[INSPECT] === "function") {
      const name = value.constructor && value.constructor.name;
      return (name ? name + " " : "") + fmt(value[INSPECT](), depth, seen);
    }

    seen.add(value);
    try {
      if (Array.isArray(value) || ArrayBuffer.isView(value)) {
        if (depth > MAX_DEPTH) return "[Array]";
        const items = Array.prototype.slice.call(value, 0, MAX_ITEMS).map((v) => fmt(v, depth + 1, seen));
        if (value.length > MAX_ITEMS) items.push(`... ${value.length - MAX_ITEMS} more items`);
        const prefix = Array.isArray(value) ? "" : `${value.constructor.name}(${value.length}) `;
        return prefix + "[" + items.join(", ") + "]";
      }
      if (value instanceof Map) {
        if (depth > MAX_DEPTH) return "[Map]";
        const items = [...value].slice(0, MAX_ITEMS).map(([k, v]) => `${fmt(k, depth + 1, seen)} => ${fmt(v, depth + 1, seen)}`);
        return `Map(${value.size}) {` + (items.length ? " " + items.join(", ") + " " : "") + "}";
      }
      if (value instanceof Set) {
        if (depth > MAX_DEPTH) return "[Set]";
        const items = [...value].slice(0, MAX_ITEMS).map((v) => fmt(v, depth + 1, seen));
        return `Set(${value.size}) {` + (items.length ? " " + items.join(", ") + " " : "") + "}";
      }

      const proto = Object.getPrototypeOf(value);
      const name = proto === null ? "[Object: null prototype] "
        : proto !== Object.prototype && proto.constructor && proto.constructor.name ? proto.constructor.name + " "
        : "";
      if (depth > MAX_DEPTH) return name ? `[${name.trim()}]` : "[Object]";
      const keys = Object.keys(value);
      const items = keys.slice(0, MAX_ITEMS).map((k) => (IDENT.test(k) ? k : quote(k)) + ": " + fmt(value[k], depth + 1, seen));
      if (keys.length > MAX_ITEMS) items.push(`... ${keys.length - MAX_ITEMS} more properties`);
      return name + (items.length ? "{ " + items.join(", ") + " }" : "{}");
    } finally {
      seen.delete(value);
    }
  }

  function inspect(value) {
    const out = fmt(value, 0, new Set());
    return out.length > MAX_LENGTH ? out.slice(0, MAX_LENGTH) + "…" : out;
  }

  // ---------------------------------------------------------------------------
  // Reporting back to Swift

  // The line of the user's code that called us: the first main.js frame on the stack.
  function callerLine() {
    const m = MAIN.exec(new Error().stack || "");
    return m ? Number(m[1]) : 0;
  }

  function errorLine(e) {
    const m = e && MAIN.exec(e.stack || "");
    if (m) return Number(m[1]);
    return e && typeof e.line === "number" && MAIN.test(e.sourceURL || "") ? e.line : 0;
  }

  function errorText(e) {
    return e instanceof Error ? `${e.name}: ${e.message}` : "Uncaught " + inspect(e);
  }

  global.__err = (e) => N.report(errorLine(e), "error", errorText(e));

  // Wraps every top-level expression. Promises show their settled value.
  global.__r = (line, value) => {
    if (value && typeof value.then === "function") {
      value.then(
        (v) => { if (v !== undefined) N.report(line, "result", inspect(v)); },
        (e) => N.report(line, "error", errorText(e)),
      );
    } else if (value !== undefined) {
      N.report(line, "result", inspect(value));
    }
    return value;
  };

  // ---------------------------------------------------------------------------
  // console

  const format = (args) => args.map((a) => (typeof a === "string" ? a : inspect(a))).join(" ");
  const timers = new Map();
  const counts = new Map();
  let indent = "";
  const emit = (kind, text) => N.report(callerLine(), kind, indent ? text.replace(/^/gm, indent) : text);
  const log = (...a) => emit("log", format(a));

  // console.table: rows are the entries of an array or object, columns their keys.
  function table(data, columns) {
    if (data === null || typeof data !== "object") return format([data]);
    const rows = data instanceof Map ? [...data] : Object.entries(data);
    const keys = [];
    const isRecord = (v) => v !== null && typeof v === "object";
    for (const [, v] of rows) if (isRecord(v)) for (const k of Object.keys(v)) if (!keys.includes(k)) keys.push(k);
    const cols = columns || keys;
    const hasValues = rows.some(([, v]) => !isRecord(v));
    const header = ["(index)", ...cols, ...(hasValues ? ["Values"] : [])];
    const cell = (v) => (v === undefined ? "" : typeof v === "string" ? v : inspect(v));
    const body = rows.map(([k, v]) => [String(k), ...cols.map((c) => (isRecord(v) ? cell(v[c]) : "")), ...(hasValues ? [isRecord(v) ? "" : cell(v)] : [])]);
    const widths = header.map((h, i) => Math.max(h.length, ...body.map((r) => r[i].length)));
    const line = (l, m, r) => l + widths.map((w) => "─".repeat(w + 2)).join(m) + r;
    const row = (cells) => "│" + cells.map((c, i) => " " + c.padEnd(widths[i]) + " ").join("│") + "│";
    return [line("┌", "┬", "┐"), row(header), line("├", "┼", "┤"), ...body.map(row), line("└", "┴", "┘")].join("\n");
  }

  global.console = {
    log,
    info: log,
    debug: log,
    dir: (value) => emit("log", inspect(value)),
    dirxml: log,
    table: (data, columns) => emit("log", table(data, columns)),
    warn: (...a) => emit("warn", format(a)),
    error: (...a) => emit("error", format(a)),
    trace: (...a) => emit("log", "Trace" + (a.length ? ": " + format(a) : "")),
    assert: (ok, ...a) => { if (!ok) emit("error", "Assertion failed" + (a.length ? ": " + format(a) : "")); },
    count: (label = "default") => {
      counts.set(label, (counts.get(label) || 0) + 1);
      emit("log", `${label}: ${counts.get(label)}`);
    },
    countReset: (label = "default") => counts.delete(label),
    group: (...a) => { if (a.length) log(...a); indent += "  "; },
    groupCollapsed: (...a) => { if (a.length) log(...a); indent += "  "; },
    groupEnd: () => { indent = indent.slice(2); },
    time: (label = "default") => timers.set(label, N.now()),
    timeLog: (label = "default", ...a) => {
      if (!timers.has(label)) return emit("warn", `Timer '${label}' does not exist`);
      emit("log", `${label}: ${(N.now() - timers.get(label)).toFixed(3)} ms` + (a.length ? " " + format(a) : ""));
    },
    timeEnd: (label = "default") => {
      if (!timers.has(label)) return emit("warn", `Timer '${label}' does not exist`);
      emit("log", `${label}: ${(N.now() - timers.get(label)).toFixed(3)} ms`);
      timers.delete(label);
    },
    clear: () => {},
  };

  // ---------------------------------------------------------------------------
  // Timers (JavaScriptCore has none; fetch and the other web APIs are in web.js)

  const guard = (fn, args) => () => { try { fn(...args); } catch (e) { global.__err(e); } };
  global.setTimeout = (fn, ms = 0, ...args) => N.setTimer(guard(fn, args), Number(ms) || 0, false);
  global.setInterval = (fn, ms = 0, ...args) => N.setTimer(guard(fn, args), Math.max(Number(ms) || 0, 4), true);
  global.clearTimeout = global.clearInterval = (id) => N.clearTimer(Number(id) || 0);
  global.queueMicrotask = (fn) => Promise.resolve().then(fn).catch(global.__err);

  // ---------------------------------------------------------------------------
  // Instrumentation

  // Rewrites `expr` into `__r(line, (expr))` for each top-level expression and wraps
  // the program in an async function so top-level `await` works. Nothing adds
  // newlines, so line numbers in stack traces still match the editor.
  // TypeScript is first stripped to JavaScript by Sucrase, which also keeps every line in place.
  global.__instrument = (source, typescript) => {
    if (typescript) {
      try {
        source = sucrase.transform(source, { transforms: ["typescript"], disableESTransforms: true }).code;
      } catch (e) {
        return { error: "SyntaxError: " + e.message.replace(/ \(\d+:\d+\)$/, ""), line: e.loc ? e.loc.line : 0 };
      }
    }
    let ast;
    try {
      ast = acorn.parse(source, {
        ecmaVersion: "latest",
        sourceType: "script",
        allowAwaitOutsideFunction: true,
        allowReturnOutsideFunction: true,
        locations: true,
      });
    } catch (e) {
      return { error: "SyntaxError: " + e.message.replace(/ \(\d+:\d+\)$/, ""), line: e.loc ? e.loc.line : 0 };
    }
    let code = "";
    let pos = 0;
    for (const node of ast.body) {
      if (node.type !== "ExpressionStatement" || node.directive) continue;
      const e = node.expression;
      code += source.slice(pos, e.start) + `__r(${e.loc.end.line}, (` + source.slice(e.start, e.end) + "))";
      pos = e.end;
    }
    code += source.slice(pos);
    return { code: "(async () => {" + code + "\n})().catch(__err);" };
  };
})(globalThis);
