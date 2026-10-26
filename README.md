# RunaiJs

**A fast, native JavaScript and TypeScript playground for macOS.**

Write code on the left and see the results on the right as you type. No project setup, no terminal, no browser tabs: open RunaiJs and start experimenting.

## Why RunaiJs

- **Instant feedback.** Every expression's value, every `console.log`, and every error shows up as you type.
- **Real TypeScript.** Full type checking with the official TypeScript compiler, in strict mode, with errors underlined as you go.
- **Feels like VS Code.** Familiar themes, autocomplete, hover info and keyboard shortcuts.
- **Native and lightweight.** A small Mac app built in Swift, running on macOS's own JavaScript engine. It launches in a moment and your code runs locally on your Mac.

## Features

### Write

- **JavaScript and TypeScript**, switchable per tab.
- **Autocomplete** as you type, or on demand with ⌃Space.
- **Hover** over any name to see its type and documentation.
- **Type errors** underlined in red, listed above the results, and one click away from the code that caused them.
- Syntax highlighting, line numbers, current-line highlight and auto-indent.

### Run

- **Auto-run** as you type, or run on demand with ⌘R.
- **Top-level `await`**, and promises show their value once they resolve.
- **Stop** anything at any time, even an infinite loop. Long-running code is stopped automatically.
- Clear, readable output for objects, arrays, classes, `Map`, `Set`, dates and errors, plus `console.table` and `console.group`.
- **Modern JavaScript** (ES2025) with the web APIs you use every day: `fetch`, `URL`, `URLSearchParams`, `TextEncoder`, `structuredClone`, `crypto.randomUUID`, `AbortController`, `Blob`, timers and more.

### Organize

- **Tabs.** Keep as many experiments open as you like, each with its own code, language and results.
- **Rename tabs** by double-clicking them; otherwise they're named after their first line.
- **Everything is saved automatically** and comes back exactly as you left it when you reopen the app.

### Make it yours

- **Five themes:** Dark Modern, Dark+, Light Modern, Monokai and One Dark Pro.
- **Any monospaced font** installed on your Mac, at the size you like.
- Changes apply instantly.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Run | ⌘R |
| Stop | ⌘. |
| Clear results | ⌘K |
| New tab | ⌘T |
| Close tab | ⌘W |
| Next / previous tab | ⌃⇥ / ⌃⇧⇥ |
| Autocomplete | ⌃Space |
| Settings | ⌘, |

You can also double-click the empty part of the tab bar for a new tab, and right-click a tab to rename or close it.

## Requirements

macOS 14 Sonoma or later.

## Install

Build the app and copy it to your Applications folder:

```bash
./make-app.sh
cp -R RunaiJs.app /Applications/
```

## Acknowledgments

RunaiJs is built with [TypeScript](https://github.com/microsoft/TypeScript) (Apache-2.0, © Microsoft), [Sucrase](https://github.com/alangpierce/sucrase) (MIT, © Alan Pierce and others), [Acorn](https://github.com/acornjs/acorn) (MIT, © Marijn Haverbeke and others) and [core-js](https://github.com/zloirock/core-js) (MIT, © Denis Pushkarev).
