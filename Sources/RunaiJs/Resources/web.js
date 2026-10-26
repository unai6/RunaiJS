// Web platform APIs JavaScriptCore doesn't ship, loaded after prelude.js.
// webcompat.js (core-js) has already added URL, URLSearchParams, structuredClone,
// atob, btoa and DOMException. Their types come from TypeScript's lib.webworker.d.ts,
// so the type checker knows about everything defined here.
(function (global) {
  "use strict";
  const N = global.__native;

  global.self = global;
  global.reportError = (e) => global.__err(e);

  const define = (name, value) =>
    Object.defineProperty(global, name, { value, writable: true, configurable: true, enumerable: false });

  // ---------------------------------------------------------------------------
  // Bytes

  const toBytes = (data) => {
    if (data instanceof ArrayBuffer) return new Uint8Array(data.slice(0));
    if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
    throw new TypeError("Expected an ArrayBuffer or a typed array");
  };

  function bytesToBase64(bytes) {
    let binary = "";
    for (let i = 0; i < bytes.length; i += 0x8000) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(binary);
  }

  function base64ToBytes(base64) {
    const binary = atob(base64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  }

  const concat = (chunks) => {
    const out = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
    let offset = 0;
    for (const c of chunks) { out.set(c, offset); offset += c.length; }
    return out;
  };

  // ---------------------------------------------------------------------------
  // TextEncoder / TextDecoder (UTF-8)

  class TextEncoder {
    get encoding() { return "utf-8"; }
    encode(input = "") {
      const s = String(input);
      const out = [];
      for (let i = 0; i < s.length; i++) {
        let c = s.charCodeAt(i);
        if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
          const d = s.charCodeAt(i + 1);
          if (d >= 0xdc00 && d <= 0xdfff) { c = 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00); i++; }
        }
        if (c >= 0xd800 && c <= 0xdfff) c = 0xfffd; // lone surrogate
        if (c < 0x80) out.push(c);
        else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63));
        else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      }
      return new Uint8Array(out);
    }
    encodeInto(input, dest) {
      const bytes = this.encode(input);
      const written = Math.min(bytes.length, dest.length);
      dest.set(bytes.subarray(0, written));
      return { read: String(input).length, written };
    }
  }

  class TextDecoder {
    #fatal;
    #ignoreBOM;
    constructor(label = "utf-8", options = {}) {
      if (!/^(utf-?8|unicode-1-1-utf-8)$/i.test(String(label).trim())) {
        throw new RangeError(`The encoding "${label}" is not supported (only UTF-8 is).`);
      }
      this.#fatal = Boolean(options.fatal);
      this.#ignoreBOM = Boolean(options.ignoreBOM);
    }
    get encoding() { return "utf-8"; }
    get fatal() { return this.#fatal; }
    get ignoreBOM() { return this.#ignoreBOM; }
    decode(input) {
      if (input == null) return "";
      const b = toBytes(input);
      let i = !this.#ignoreBOM && b[0] === 0xef && b[1] === 0xbb && b[2] === 0xbf ? 3 : 0;
      let out = "";
      const bad = () => {
        if (this.#fatal) throw new TypeError("The encoded data was not valid UTF-8.");
        out += "�";
      };
      const cont = (k) => k < b.length && (b[k] & 0xc0) === 0x80;
      while (i < b.length) {
        const c = b[i];
        let code, size;
        if (c < 0x80) { code = c; size = 1; }
        else if (c >= 0xc2 && c < 0xe0 && cont(i + 1)) { code = ((c & 31) << 6) | (b[i + 1] & 63); size = 2; }
        else if (c >= 0xe0 && c < 0xf0 && cont(i + 1) && cont(i + 2)) {
          code = ((c & 15) << 12) | ((b[i + 1] & 63) << 6) | (b[i + 2] & 63); size = 3;
          if (code < 0x800 || (code >= 0xd800 && code <= 0xdfff)) code = -1;
        } else if (c >= 0xf0 && c < 0xf5 && cont(i + 1) && cont(i + 2) && cont(i + 3)) {
          code = ((c & 7) << 18) | ((b[i + 1] & 63) << 12) | ((b[i + 2] & 63) << 6) | (b[i + 3] & 63); size = 4;
          if (code < 0x10000 || code > 0x10ffff) code = -1;
        } else { code = -1; size = 1; }
        if (code < 0) bad();
        else out += String.fromCodePoint(code);
        i += size;
      }
      return out;
    }
  }

  define("TextEncoder", TextEncoder);
  define("TextDecoder", TextDecoder);
  const utf8 = new TextEncoder();
  const fromUtf8 = new TextDecoder();

  // ---------------------------------------------------------------------------
  // Events

  class Event {
    #stopped = false;
    constructor(type, init = {}) {
      if (arguments.length === 0) throw new TypeError("Event requires a type");
      this.type = String(type);
      this.bubbles = Boolean(init.bubbles);
      this.cancelable = Boolean(init.cancelable);
      this.composed = Boolean(init.composed);
      this.defaultPrevented = false;
      this.target = null;
      this.currentTarget = null;
      this.timeStamp = global.performance ? global.performance.now() : 0;
      this.isTrusted = false;
    }
    preventDefault() { if (this.cancelable) this.defaultPrevented = true; }
    stopPropagation() {}
    stopImmediatePropagation() { this.#stopped = true; }
    get _stopped() { return this.#stopped; }
  }

  class CustomEvent extends Event {
    constructor(type, init = {}) {
      super(type, init);
      this.detail = init.detail ?? null;
    }
  }

  class EventTarget {
    #listeners = new Map();
    addEventListener(type, callback, options = {}) {
      if (!callback) return;
      if (typeof options === "boolean") options = { capture: options };
      if (options.signal && options.signal.aborted) return;
      const list = this.#listeners.get(type) || [];
      if (list.some((l) => l.callback === callback)) return;
      const listener = { callback, once: Boolean(options.once) };
      list.push(listener);
      this.#listeners.set(type, list);
      if (options.signal) options.signal.addEventListener("abort", () => this.removeEventListener(type, callback));
    }
    removeEventListener(type, callback) {
      const list = this.#listeners.get(type);
      if (list) this.#listeners.set(type, list.filter((l) => l.callback !== callback));
    }
    dispatchEvent(event) {
      if (!(event instanceof Event)) throw new TypeError("dispatchEvent expects an Event");
      event.target = this;
      event.currentTarget = this;
      for (const listener of [...(this.#listeners.get(event.type) || [])]) {
        if (listener.once) this.removeEventListener(event.type, listener.callback);
        try {
          if (typeof listener.callback === "function") listener.callback.call(this, event);
          else listener.callback.handleEvent(event);
        } catch (e) {
          global.__err(e);
        }
        if (event._stopped) break;
      }
      event.currentTarget = null;
      return !event.defaultPrevented;
    }
  }

  define("Event", Event);
  define("CustomEvent", CustomEvent);
  define("EventTarget", EventTarget);

  // ---------------------------------------------------------------------------
  // AbortController / AbortSignal

  const abortSignal = Symbol("abort");

  class AbortSignal extends EventTarget {
    #aborted = false;
    #reason = undefined;
    onabort = null;
    constructor(key) {
      if (key !== abortSignal) throw new TypeError("Illegal constructor");
      super();
    }
    get aborted() { return this.#aborted; }
    get reason() { return this.#reason; }
    throwIfAborted() { if (this.#aborted) throw this.#reason; }
    [abortSignal](reason) {
      if (this.#aborted) return;
      this.#aborted = true;
      this.#reason = reason === undefined ? new DOMException("This operation was aborted", "AbortError") : reason;
      const event = new Event("abort");
      if (typeof this.onabort === "function") {
        try { this.onabort.call(this, event); } catch (e) { global.__err(e); }
      }
      this.dispatchEvent(event);
    }
    static abort(reason) {
      const signal = new AbortSignal(abortSignal);
      signal[abortSignal](reason);
      return signal;
    }
    static timeout(ms) {
      const signal = new AbortSignal(abortSignal);
      setTimeout(() => signal[abortSignal](new DOMException("The operation timed out.", "TimeoutError")), ms);
      return signal;
    }
    static any(signals) {
      const signal = new AbortSignal(abortSignal);
      for (const s of signals) {
        if (s.aborted) { signal[abortSignal](s.reason); break; }
        s.addEventListener("abort", () => signal[abortSignal](s.reason), { once: true });
      }
      return signal;
    }
  }

  class AbortController {
    #signal = new AbortSignal(abortSignal);
    get signal() { return this.#signal; }
    abort(reason) { this.#signal[abortSignal](reason); }
  }

  define("AbortSignal", AbortSignal);
  define("AbortController", AbortController);

  // ---------------------------------------------------------------------------
  // performance

  const timeOrigin = Date.now();
  const start = N.now();
  const entries = [];
  const findMark = (name) => {
    for (let i = entries.length - 1; i >= 0; i--) if (entries[i].entryType === "mark" && entries[i].name === name) return entries[i].startTime;
    throw new DOMException(`The mark '${name}' does not exist.`, "SyntaxError");
  };
  const toTime = (v, fallback) => (v === undefined ? fallback : typeof v === "number" ? v : findMark(v));

  define("performance", {
    timeOrigin,
    now: () => N.now() - start,
    mark(name, options = {}) {
      const entry = { name, entryType: "mark", startTime: options.startTime ?? this.now(), duration: 0, detail: options.detail ?? null };
      entries.push(entry);
      return entry;
    },
    measure(name, startOrOptions, endMark) {
      let from = 0, to = this.now(), detail = null;
      if (startOrOptions && typeof startOrOptions === "object") {
        from = toTime(startOrOptions.start, 0);
        to = toTime(startOrOptions.end, startOrOptions.duration !== undefined ? from + startOrOptions.duration : to);
        detail = startOrOptions.detail ?? null;
      } else {
        from = toTime(startOrOptions, 0);
        to = toTime(endMark, to);
      }
      const entry = { name, entryType: "measure", startTime: from, duration: to - from, detail };
      entries.push(entry);
      return entry;
    },
    getEntries: () => entries.slice(),
    getEntriesByName: (name, type) => entries.filter((e) => e.name === name && (!type || e.entryType === type)),
    getEntriesByType: (type) => entries.filter((e) => e.entryType === type),
    clearMarks(name) { remove("mark", name); },
    clearMeasures(name) { remove("measure", name); },
    toJSON: () => ({ timeOrigin }),
  });
  function remove(type, name) {
    for (let i = entries.length - 1; i >= 0; i--) {
      if (entries[i].entryType === type && (name === undefined || entries[i].name === name)) entries.splice(i, 1);
    }
  }

  // ---------------------------------------------------------------------------
  // crypto

  const digestNames = { "SHA-1": "SHA-1", "SHA-256": "SHA-256", "SHA-384": "SHA-384", "SHA-512": "SHA-512" };

  define("crypto", {
    getRandomValues(array) {
      if (!ArrayBuffer.isView(array) || array instanceof Float32Array || array instanceof Float64Array || array instanceof DataView) {
        throw new DOMException("The provided ArrayBufferView must be an integer array.", "TypeMismatchError");
      }
      if (array.byteLength > 65536) {
        throw new DOMException(`The ArrayBufferView's byte length (${array.byteLength}) exceeds 65536.`, "QuotaExceededError");
      }
      new Uint8Array(array.buffer, array.byteOffset, array.byteLength).set(base64ToBytes(N.randomBytes(array.byteLength)));
      return array;
    },
    randomUUID() {
      const b = base64ToBytes(N.randomBytes(16));
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      const hex = [...b].map((x) => x.toString(16).padStart(2, "0")).join("");
      return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
    },
    subtle: {
      async digest(algorithm, data) {
        const name = digestNames[String(typeof algorithm === "object" ? algorithm.name : algorithm).toUpperCase()];
        if (!name) throw new DOMException("Unrecognized algorithm name", "NotSupportedError");
        return base64ToBytes(N.digest(name, bytesToBase64(toBytes(data)))).buffer;
      },
    },
  });

  // ---------------------------------------------------------------------------
  // Blob, File, FormData

  let blobBytes;

  class Blob {
    static { blobBytes = (blob) => blob.#bytes; }
    #bytes;
    #type;
    constructor(parts = [], options = {}) {
      const chunks = [];
      for (const part of parts) {
        if (part instanceof Blob) chunks.push(part.#bytes);
        else if (part instanceof ArrayBuffer || ArrayBuffer.isView(part)) chunks.push(toBytes(part));
        else chunks.push(utf8.encode(String(part)));
      }
      this.#bytes = concat(chunks);
      this.#type = options.type ? String(options.type).toLowerCase() : "";
    }
    get size() { return this.#bytes.length; }
    get type() { return this.#type; }
    async text() { return fromUtf8.decode(this.#bytes); }
    async arrayBuffer() { return this.#bytes.slice().buffer; }
    async bytes() { return this.#bytes.slice(); }
    slice(start = 0, end = this.size, type = "") {
      return new Blob([this.#bytes.slice(start, end)], { type });
    }
  }

  class File extends Blob {
    constructor(parts, name, options = {}) {
      super(parts, options);
      this.name = String(name);
      this.lastModified = options.lastModified ?? Date.now();
    }
  }

  class FormData {
    #entries = [];
    #value(value, filename) {
      if (!(value instanceof Blob)) return String(value);
      if (value instanceof File && filename === undefined) return value;
      return new File([value], filename ?? "blob", { type: value.type });
    }
    append(name, value, filename) { this.#entries.push([String(name), this.#value(value, filename)]); }
    set(name, value, filename) {
      const i = this.#entries.findIndex(([n]) => n === name);
      this.delete(name);
      this.#entries.splice(i < 0 ? this.#entries.length : i, 0, [String(name), this.#value(value, filename)]);
    }
    get(name) { const e = this.#entries.find(([n]) => n === name); return e ? e[1] : null; }
    getAll(name) { return this.#entries.filter(([n]) => n === name).map(([, v]) => v); }
    has(name) { return this.#entries.some(([n]) => n === name); }
    delete(name) { this.#entries = this.#entries.filter(([n]) => n !== name); }
    forEach(fn, thisArg) { for (const [n, v] of this.#entries) fn.call(thisArg, v, n, this); }
    *entries() { yield* this.#entries.map((e) => e.slice()); }
    *keys() { for (const [n] of this.#entries) yield n; }
    *values() { for (const [, v] of this.#entries) yield v; }
    [Symbol.iterator]() { return this.entries(); }
  }

  define("Blob", Blob);
  define("File", File);
  define("FormData", FormData);

  // ---------------------------------------------------------------------------
  // Headers, Request, Response

  const normalizeName = (name) => {
    name = String(name);
    if (!/^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/.test(name)) throw new TypeError(`Invalid header name: "${name}"`);
    return name.toLowerCase();
  };

  class Headers {
    #map = new Map();
    constructor(init) {
      if (init == null) return;
      const pairs = init instanceof Headers ? [...init] : Symbol.iterator in Object(init) ? init : Object.entries(init);
      for (const pair of pairs) {
        const [name, value, ...rest] = pair;
        if (rest.length || value === undefined) throw new TypeError("Each header must be a [name, value] pair");
        this.append(name, value);
      }
    }
    append(name, value) {
      const key = normalizeName(name);
      const v = String(value).trim();
      this.#map.set(key, this.#map.has(key) ? this.#map.get(key) + ", " + v : v);
    }
    set(name, value) { this.#map.set(normalizeName(name), String(value).trim()); }
    get(name) { return this.#map.get(normalizeName(name)) ?? null; }
    has(name) { return this.#map.has(normalizeName(name)); }
    delete(name) { this.#map.delete(normalizeName(name)); }
    getSetCookie() { const v = this.get("set-cookie"); return v ? [v] : []; }
    forEach(fn, thisArg) { for (const [k, v] of this) fn.call(thisArg, v, k, this); }
    *entries() { yield* [...this.#map].sort(([a], [b]) => (a < b ? -1 : 1)); }
    *keys() { for (const [k] of this.entries()) yield k; }
    *values() { for (const [, v] of this.entries()) yield v; }
    [Symbol.iterator]() { return this.entries(); }
  }

  // Turns a request or response body into bytes plus the content type it implies.
  function extractBody(body) {
    if (body == null) return { bytes: null, type: null };
    if (typeof body === "string") return { bytes: utf8.encode(body), type: "text/plain;charset=UTF-8" };
    if (body instanceof URLSearchParams) return { bytes: utf8.encode(body.toString()), type: "application/x-www-form-urlencoded;charset=UTF-8" };
    if (body instanceof Blob) return { bytes: blobBytes(body), type: body.type || null };
    if (body instanceof ArrayBuffer || ArrayBuffer.isView(body)) return { bytes: toBytes(body), type: null };
    if (body instanceof FormData) {
      const boundary = "----RunaiJsFormBoundary" + crypto.randomUUID().replace(/-/g, "");
      const chunks = [];
      for (const [name, value] of body) {
        const escaped = name.replace(/"/g, "%22").replace(/\n/g, "%0A");
        if (typeof value === "string") {
          chunks.push(utf8.encode(`--${boundary}\r\nContent-Disposition: form-data; name="${escaped}"\r\n\r\n${value}\r\n`));
        } else {
          chunks.push(utf8.encode(`--${boundary}\r\nContent-Disposition: form-data; name="${escaped}"; filename="${value.name.replace(/"/g, "%22")}"\r\nContent-Type: ${value.type || "application/octet-stream"}\r\n\r\n`));
          chunks.push(blobBytes(value), utf8.encode("\r\n"));
        }
      }
      chunks.push(utf8.encode(`--${boundary}--\r\n`));
      return { bytes: concat(chunks), type: "multipart/form-data; boundary=" + boundary };
    }
    return { bytes: utf8.encode(String(body)), type: "text/plain;charset=UTF-8" };
  }

  class Body {
    #bytes;
    #used = false;
    constructor(bytes) { this.#bytes = bytes; }
    get body() { return null; }
    get bodyUsed() { return this.#used; }
    #consume() {
      if (this.#used) return Promise.reject(new TypeError("Body has already been used"));
      this.#used = true;
      return Promise.resolve(this.#bytes ?? new Uint8Array(0));
    }
    _peekBytes() { return this.#bytes; }
    async text() { return fromUtf8.decode(await this.#consume()); }
    async json() { return JSON.parse(await this.text()); }
    async arrayBuffer() { return (await this.#consume()).slice().buffer; }
    async bytes() { return (await this.#consume()).slice(); }
    async blob() {
      const type = this.headers.get("content-type") || "";
      return new Blob([await this.#consume()], { type });
    }
    async formData() {
      const type = this.headers.get("content-type") || "";
      if (!type.startsWith("application/x-www-form-urlencoded")) throw new TypeError("Only URL-encoded form bodies can be read as FormData");
      const form = new FormData();
      for (const [k, v] of new URLSearchParams(await this.text())) form.append(k, v);
      return form;
    }
  }

  const METHODS = ["DELETE", "GET", "HEAD", "OPTIONS", "POST", "PUT", "PATCH"];

  class Request extends Body {
    constructor(input, init = {}) {
      const from = input instanceof Request ? input : null;
      const body = init.body !== undefined ? extractBody(init.body) : { bytes: from ? from._peekBytes() : null, type: null };
      super(body.bytes);
      this.url = from ? from.url : new URL(String(input)).href;
      const method = String(init.method ?? (from ? from.method : "GET"));
      this.method = METHODS.includes(method.toUpperCase()) ? method.toUpperCase() : method;
      this.headers = new Headers(init.headers ?? (from ? from.headers : undefined));
      if (body.type && !this.headers.has("content-type")) this.headers.set("content-type", body.type);
      this.signal = init.signal ?? (from ? from.signal : new AbortController().signal);
      this.redirect = init.redirect ?? (from ? from.redirect : "follow");
      this.credentials = init.credentials ?? "same-origin";
      this.mode = init.mode ?? "cors";
      this.cache = init.cache ?? "default";
      if ((this.method === "GET" || this.method === "HEAD") && body.bytes) {
        throw new TypeError("Request with GET/HEAD method cannot have body.");
      }
    }
    clone() {
      if (this.bodyUsed) throw new TypeError("Body has already been used");
      return new Request(this);
    }
  }

  class Response extends Body {
    constructor(body = null, init = {}) {
      const extracted = extractBody(body);
      super(extracted.bytes);
      this.status = init.status ?? 200;
      if (this.status < 200 || this.status > 599) throw new RangeError(`Invalid status code ${this.status}`);
      this.statusText = init.statusText ?? "";
      this.headers = new Headers(init.headers);
      if (extracted.type && !this.headers.has("content-type")) this.headers.set("content-type", extracted.type);
      this.url = init._url ?? "";
      this.redirected = init._redirected ?? false;
      this.type = init._type ?? "default";
    }
    get ok() { return this.status >= 200 && this.status < 300; }
    clone() {
      if (this.bodyUsed) throw new TypeError("Body has already been used");
      return new Response(this._peekBytes(), {
        status: this.status, statusText: this.statusText, headers: this.headers,
        _url: this.url, _redirected: this.redirected, _type: this.type,
      });
    }
    static json(data, init = {}) {
      const headers = new Headers(init.headers);
      if (!headers.has("content-type")) headers.set("content-type", "application/json");
      return new Response(JSON.stringify(data), { ...init, headers });
    }
    static error() {
      const r = new Response(null, { status: 200, _type: "error" });
      Object.defineProperty(r, "status", { value: 0 });
      return r;
    }
    static redirect(url, status = 302) {
      return new Response(null, { status, headers: { location: new URL(String(url)).href } });
    }
  }

  define("Headers", Headers);
  define("Request", Request);
  define("Response", Response);

  global.fetch = (input, init) => new Promise((resolve, reject) => {
    let request;
    try {
      request = new Request(input, init);
    } catch (e) {
      return reject(e);
    }
    const { signal } = request;
    if (signal.aborted) return reject(signal.reason);

    const bytes = request._peekBytes();
    const id = N.fetch(request.url, request.method, JSON.stringify(Object.fromEntries(request.headers)),
      bytes ? bytesToBase64(bytes) : null,
      (error, status, statusText, headers, body, url, redirected) => {
        signal.removeEventListener("abort", onAbort);
        if (error) return reject(new TypeError("Failed to fetch: " + error));
        resolve(new Response(base64ToBytes(body), {
          status: status < 200 ? 200 : status, statusText, headers, _url: url, _redirected: redirected, _type: "basic",
        }));
      });
    function onAbort() {
      N.cancelFetch(id);
      reject(signal.reason);
    }
    signal.addEventListener("abort", onAbort);
  });

  // ---------------------------------------------------------------------------
  // How these show up in the results pane (see INSPECT in prelude.js)

  const INSPECT = Symbol.for("runaijs.inspect");
  const show = (cls, fn) => Object.defineProperty(cls.prototype, INSPECT, { value: fn, configurable: true });
  show(URL, function () {
    const { href, origin, protocol, username, password, host, hostname, port, pathname, search, hash } = this;
    return { href, origin, protocol, username, password, host, hostname, port, pathname, search, searchParams: this.searchParams, hash };
  });
  show(URLSearchParams, function () { return Object.fromEntries(this); });
  show(Headers, function () { return Object.fromEntries(this); });
  show(FormData, function () { return Object.fromEntries(this); });
  show(Blob, function () { return { size: this.size, type: this.type }; });
  show(File, function () { return { name: this.name, size: this.size, type: this.type, lastModified: this.lastModified }; });
  show(AbortSignal, function () { return { aborted: this.aborted, reason: this.reason }; });
  show(TextEncoder, function () { return { encoding: this.encoding }; });
  show(TextDecoder, function () { return { encoding: this.encoding, fatal: this.fatal, ignoreBOM: this.ignoreBOM }; });
  show(Response, function () {
    return { status: this.status, statusText: this.statusText, ok: this.ok, url: this.url, redirected: this.redirected, headers: this.headers, bodyUsed: this.bodyUsed };
  });
  show(Request, function () { return { method: this.method, url: this.url, headers: this.headers }; });
})(globalThis);
