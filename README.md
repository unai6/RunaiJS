# RunaiJs

A native macOS JavaScript and TypeScript playground in Swift, modeled on [RunJS](https://runjs.app) and styled like VS Code. You write code on the left, and the results appear on the right as you type.

## Build and install

```bash
./make-app.sh                          # builds RunaiJs.app in this folder
cp -R RunaiJs.app /Applications/       # install (replaces the previous copy)
```

Or run it straight from SwiftPM: `swift run`. Requires macOS 14+.

## Features

- **TypeScript** with real type checking: pick JavaScript or TypeScript from the dropdown in the status bar. The TypeScript compiler (6.0, in `strict` mode) checks the code as you type: errors get a red squiggle, are listed at the top of the results pane (click one to jump to it), and are counted in the status bar. The code still runs with type errors, as in RunJS.
- **JavaScript** gets syntax errors only, like VS Code; start a file with `// @ts-check` to type-check it too.
- **Suggestions** as you type (after a `.` or while typing a name), or with ⌃Space / ⌥Esc. ↑↓ to choose, Return or Tab to accept, Esc to close.
- **Hover** over a name for its type and documentation, and over a squiggle for the error.
- **Web APIs** on top of JavaScriptCore's ES2025: `fetch` (with `Request`, `Response`, `Headers`, `AbortController`, binary and `FormData` bodies), `URL`, `URLSearchParams`, `TextEncoder`/`TextDecoder`, `structuredClone`, `atob`/`btoa`, `crypto.getRandomValues`/`randomUUID`/`subtle.digest`, `performance`, `EventTarget`/`Event`/`CustomEvent`, `Blob`/`File`, `DOMException`. Their types come from TypeScript's web-worker library, so the checker knows about them.
- The results pane lists output from the top, in the order it happens: values of top-level expressions, plus `console.log`/`warn`/`error` output from any depth (loops, callbacks, timers).
- **Tabs**: ⌘T opens one, ⌘W closes one (asking first if it has code), ⌃Tab / ⌃⇧Tab switch. Each tab has its own code, language and results, and is titled by its first line, like VS Code's untitled tabs, until you rename it (double-click it, or right-click ▸ Rename Tab). The **+** sits right after the last tab; double-clicking the empty part of the tab bar also opens a tab. Right-click a tab for New Tab, Rename Tab, Close Tab and Close Other Tabs. All tabs are saved as you type and come back when you reopen the app.
- Sidebar with **Run** (⌘R), **Stop** (⌘.), **Auto-run** (runs as you type, 300 ms debounce), **Clear** (⌘K, empties the current tab's results) and **Settings** (⌘,).
- **Settings**: theme (VS Code's Dark Modern, Dark+, Light Modern, Monokai or One Dark Pro), code font (any installed monospaced font) and size (9 to 28 pt). Changes apply immediately and are saved.
- **Stop** interrupts code that is still executing, even an infinite loop, and cancels pending timers, intervals and `fetch` requests. It's enabled only while something is running.
- Synchronous code that runs longer than 2 s is stopped automatically.
- Top-level `await`. Promises show their resolved value once they settle.
- `setTimeout`, `setInterval`, `queueMicrotask`. `console` has `log`/`info`/`warn`/`error`, `table`, `group`, `count`, `time`/`timeLog`/`timeEnd`, `assert` and `trace`.
- Readable output for arrays, objects, class instances, `Map`, `Set`, dates, errors and circular references.
- Syntax and runtime errors appear in red.
- Dark Modern and Menlo 13 by default, line numbers, current-line highlight, auto-indent, Tab inserts two spaces. The status bar's bottom-right corner shows how long the last run took and the number of type errors.

## Security

The app runs whatever is in the editor, so it's built to limit what that code can do. That makes it hard to attack, not guaranteed secure: still don't run code you don't trust.

- **App Sandbox** (`Packaging/RunaiJs.entitlements`): macOS only lets the app reach its own container and make outgoing network connections. Even a bug in JavaScriptCore can't reach your files. Nothing can connect to the app.
- **Hardened Runtime**: other processes can't inject code into it. The only exception it asks for is JIT compilation (`allow-jit`), without which JavaScriptCore runs about half as fast.
- **No file access from code**: there's no `fs` or `require`, and `fetch` accepts only `http` and `https` (URLSession would read `file://` URLs).
- **No local network by default**: `fetch` refuses this Mac and private addresses (`localhost`, `127.0.0.0/8`, `10/8`, `172.16/12`, `192.168/16`, link-local, `.local`, IPv6 equivalents), after resolving the host name and on every redirect, so a snippet can't drive your router or dev servers. Turn it on with **Run ▸ Allow Requests to Local Network**. A DNS answer that changes between that check and the connection isn't caught. `fetch` keeps no cookies or cache.
- **Limits**: a run is stopped after 2 s of synchronous work or when the app passes 2 GB of memory.
- **Vendored libraries**: versions and npm integrity hashes are pinned in `scripts/deps`, install scripts are skipped, and `make-app.sh` refuses to build if a vendored file doesn't match `Resources/vendor.sha256`.
- The app is ad-hoc signed, not notarized (that needs an Apple Developer account). The first sandboxed launch moves your saved code into the container (`Packaging/container-migration.plist`).

## How it works

| File | Role |
| --- | --- |
| `Evaluator.swift` | Creates a new JavaScriptCore context for each run on a background queue. Provides the native side of timers, `fetch` (bodies travel as base64), random bytes and SHA digests. JavaScriptCore's watchdog checks every 0.1 s whether to stop, which powers both Stop and the 2 s limit. |
| `Resources/prelude.js` | Runs inside each context. Formats values, implements `console`, and **instruments** the code: [Acorn](https://github.com/acornjs/acorn) parses it and each top-level expression becomes `__r(line, expr)`. The program is then wrapped in an async function so top-level `await` works. No newlines are added, so line numbers stay correct. `console.*` finds its line from the call stack. |
| `Resources/sucrase.js` | [Sucrase](https://github.com/alangpierce/sucrase) 3.35.0, bundled with esbuild into one script that defines `sucrase.transform`. In TypeScript mode `__instrument` runs it first to remove types; it keeps every line in place. |
| `Resources/web.js` | The web APIs listed above, built on `__native`. `Resources/webcompat.js` is [core-js](https://github.com/zloirock/core-js) 3.51 for `URL`, `URLSearchParams`, `structuredClone`, `atob`, `btoa` and `DOMException`. |
| `TypeChecker.swift`, `Resources/checker.js` | One long-lived JavaScriptCore context running a TypeScript language service over the editor's code, on its own queue. It gives errors, completions and hover info. The standard library types (`Resources/tslibs.json`) are parsed once, so checks after the first take a few milliseconds. |
| `Resources/typescript.js` | [TypeScript](https://github.com/microsoft/TypeScript) 6.0.3, bundled to define a global `ts`. TypeScript 7 is the native Go compiler and can't run inside JavaScriptCore; its type checking matches 6.0. Rebuild the vendored bundles with `scripts/bundle-deps.sh`. |
| `PlaygroundModel.swift` | Holds the tabs (saved as JSON in user defaults). Debounces runs, tracks whether a run is still active, drops output from runs that have been replaced, and keeps old results on screen until new ones arrive, so nothing flickers. |
| `PlaygroundView.swift` | Editor (squiggles, current line, hover, suggestion keys) and results pane (problems, then output from the top). |
| `EditorPopups.swift` | The hover box and suggestion list: non-activating child windows, so typing stays in the editor. |
| `NetworkGuard.swift` | The local-network check for `fetch`, and its cookie-less URLSession. |
| `ContentView.swift` | Sidebar, tab bar and status bar. |
| `Settings.swift`, `SettingsView.swift` | The theme palettes, font settings and the settings popover. |
| `Theme.swift` | The current theme's colors and font, and the syntax highlighter. |
| `scripts/make-icon.swift` | Draws the "Ujs" icon into `Assets/AppIcon.icns`. Run `swift scripts/make-icon.swift` after changing it. |

Debug flags (the sandboxed `.app` can't read or write files outside its container, so use them with `swift run RunaiJs …` or `.build/debug/RunaiJs`):
- `RunaiJs --eval file.js` (or `file.ts`, run and type-checked as TypeScript) prints type errors and each line's output to the terminal. Add `--stop-after 0.5` to press Stop after half a second.
- `--snapshot out.png` saves the window, popups included, as an image and quits.
- `--type "text"` types text on a new line at the end of the editor; `--hover 42` shows hover info for the character at offset 42. Combine them with `--snapshot`.

## Not included (vs. RunJS)

npm packages / `import`, multiple tabs, Node APIs (`fs`, `process`, `require`), the DOM, streams (`response.body`), `WebSocket`, and `crypto.subtle` beyond `digest`. The type checker uses the web-worker library, so it knows `WebSocket` and a few other worker APIs that aren't implemented here; using them fails at run time.

Acorn is MIT-licensed © Marijn Haverbeke and others. Sucrase is MIT-licensed © Alan Pierce and others. core-js is MIT-licensed © Denis Pushkarev. TypeScript is Apache-2.0-licensed © Microsoft.
