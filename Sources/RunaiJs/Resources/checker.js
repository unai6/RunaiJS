// Loaded into the type checker's long-lived JSContext, after typescript.js.
// Wraps a TypeScript language service over a single in-memory file, the editor's code.
// `__libs` (lib file name -> contents) is set by TypeChecker.swift before this runs.
(function (global) {
  "use strict";
  const libs = global.__libs;
  delete global.__libs;

  // Like a tsconfig.json. `moduleDetection: force` makes the editor a module, so
  // top-level `await` type-checks and its variables don't clash with globals.
  const options = {
    target: ts.ScriptTarget.ESNext,
    module: ts.ModuleKind.ESNext,
    moduleDetection: ts.ModuleDetectionKind.Force,
    lib: ["lib.es2025.d.ts", "lib.webworker.d.ts", "lib.webworker.iterable.d.ts", "lib.webworker.asynciterable.d.ts", "lib.decorators.d.ts"],
    strict: true,
    noEmit: true,
    allowJs: true,
    checkJs: false,
    skipLibCheck: true,
    noFallthroughCasesInSwitch: true,
  };

  let code = "";
  let version = 0;
  let fileName = "main.ts";

  const host = {
    getCompilationSettings: () => options,
    getScriptFileNames: () => [fileName],
    getScriptVersion: (name) => (name === fileName ? String(version) : "0"),
    getScriptSnapshot: (name) => {
      if (name === fileName) return ts.ScriptSnapshot.fromString(code);
      return name in libs ? ts.ScriptSnapshot.fromString(libs[name]) : undefined;
    },
    getCurrentDirectory: () => "/",
    getDefaultLibFileName: () => "lib.es2025.d.ts",
    fileExists: (name) => name === fileName || name in libs,
    readFile: (name) => (name === fileName ? code : libs[name]),
    // The editor has no other files and no node_modules, so `import` can't resolve anything.
    resolveModuleNameLiterals: (literals) => literals.map(() => ({ resolvedModule: undefined })),
  };
  const service = ts.createLanguageService(host, ts.createDocumentRegistry());

  function update(source, typescript) {
    const name = typescript ? "main.ts" : "main.js";
    if (source === code && name === fileName) return;
    code = source;
    fileName = name;
    version += 1;
  }

  const message = (d) => ts.flattenDiagnosticMessageText(d.messageText, "\n");

  // Problems in the code, as { line, start, length, text } with a 1-based line and
  // UTF-16 offsets into the source (the same units as NSString ranges).
  // JavaScript only gets syntax errors, as in an editor without `// @ts-check`.
  global.__check = (source, typescript) => {
    update(source, typescript);
    const diagnostics = service.getSyntacticDiagnostics(fileName).slice();
    if (typescript || /^\s*\/\/\s*@ts-check/.test(source)) {
      diagnostics.push(...service.getSemanticDiagnostics(fileName));
    }
    const file = service.getProgram().getSourceFile(fileName);
    return diagnostics
      .filter((d) => d.category === ts.DiagnosticCategory.Error && d.start !== undefined)
      .sort((a, b) => a.start - b.start)
      .map((d) => ({
        line: file.getLineAndCharacterOfPosition(d.start).line + 1,
        start: d.start,
        length: Math.max(d.length || 0, 1),
        text: message(d),
        code: d.code,
      }));
  };

  // The type of the symbol at `position`, for hover tooltips.
  global.__quickInfo = (source, typescript, position) => {
    update(source, typescript);
    const info = service.getQuickInfoAtPosition(fileName, position);
    if (!info) return null;
    const signature = ts.displayPartsToString(info.displayParts);
    const docs = ts.displayPartsToString(info.documentation);
    return { start: info.textSpan.start, length: info.textSpan.length, text: docs ? signature + "\n\n" + docs : signature };
  };

  // Completions at `position`, best first, as { name, kind, detail }.
  global.__completions = (source, typescript, position) => {
    update(source, typescript);
    const result = service.getCompletionsAtPosition(fileName, position, {
      includeCompletionsWithInsertText: true,
      includeCompletionsForModuleExports: false,
    });
    if (!result) return [];
    return result.entries
      .filter((e) => e.kind !== ts.ScriptElementKind.warning)
      .sort((a, b) => (a.sortText < b.sortText ? -1 : a.sortText > b.sortText ? 1 : a.name.localeCompare(b.name)))
      .slice(0, 300)
      .map((e) => ({ name: e.name, kind: e.kind }));
  };
})(globalThis);
