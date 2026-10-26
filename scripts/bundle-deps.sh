#!/bin/bash
# Rebuilds the vendored scripts in Sources/RunaiJs/Resources from npm:
#   typescript.js  TypeScript's compiler and language service, exposed as a global `ts`
#   tslibs.json    the lib.*.d.ts files the type checker loads (ES2025 + web worker APIs)
#   webcompat.js   core-js polyfills for URL, URLSearchParams, structuredClone, atob, btoa, DOMException
# TypeScript stays on 6.x: 7.x is the native (Go) compiler and can't run inside JavaScriptCore.
#
# Versions are pinned in scripts/deps; `npm ci` checks every package against the integrity
# hashes in its package-lock.json and install scripts are skipped. Afterwards the SHA-256 of
# each vendored file goes to Resources/vendor.sha256, which make-app.sh verifies before building.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/Sources/RunaiJs/Resources"
DEPS="$PWD/scripts/deps"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

cp "$DEPS/package.json" "$DEPS/package-lock.json" .
npm ci --ignore-scripts --silent

echo 'globalThis.ts = require("typescript");' > ts-entry.js
npx esbuild ts-entry.js --bundle --minify --platform=neutral --format=iife --main-fields=main --log-level=warning \
  --external:fs --external:path --external:os --external:crypto --external:buffer --external:perf_hooks \
  --external:inspector --external:source-map-support --outfile="$OUT/typescript.js"

cat > web-entry.js <<'EOF'
require("core-js/actual/url");
require("core-js/actual/url-search-params");
require("core-js/actual/structured-clone");
require("core-js/actual/atob");
require("core-js/actual/btoa");
require("core-js/actual/dom-exception");
EOF
npx esbuild web-entry.js --bundle --minify --format=iife --legal-comments=none --log-level=warning --outfile="$OUT/webcompat.js"

# Each lib file plus every lib it references, keyed by file name.
node -e '
const fs = require("fs"), dir = "node_modules/typescript/lib/", out = {};
const visit = (name) => {
  const file = "lib." + name + ".d.ts";
  if (out[file]) return;
  out[file] = fs.readFileSync(dir + file, "utf8");
  for (const m of out[file].matchAll(/<reference lib="([^"]+)"/g)) visit(m[1]);
};
["es2025", "webworker", "webworker.iterable", "webworker.asynciterable", "decorators", "decorators.legacy"].forEach(visit);
fs.writeFileSync(process.argv[1], JSON.stringify(out));
' "$OUT/tslibs.json"

cd "$OUT"
shasum -a 256 acorn.js sucrase.js typescript.js tslibs.json webcompat.js > vendor.sha256
echo "Updated typescript.js, tslibs.json, webcompat.js and vendor.sha256 in $OUT"
