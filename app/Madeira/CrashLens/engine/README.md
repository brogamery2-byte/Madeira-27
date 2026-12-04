# CrashLens engine, vendored

`crashlens-engine.js` is CrashLens' analyzer bundled for JavaScriptCore, which
`app/Madeira/CrashLens.swift` evaluates for **Settings › Advanced › Diagnostics ›
Analyze last session**. It runs on the device: no network, no AI, no Worker.

- Upstream: <https://github.com/brogamery2-byte/CrashLens>, commit `fb53aa8`, MIT
  (Copyright (c) 2026 Boris). License text: `LICENSES/MIT-CrashLens.txt`.
- What is bundled: `src/analyzer/` (`normalize`, `stacktrace`, `classifier`,
  `environment`, `confidence`, `patterns`, `analyze`), unmodified except for the
  three edits in `crashlens-madeira.patch`:
  1. `types.ts` — `'Wine'` is a language.
  2. `classifier.ts` — a Wine branch ahead of Git, driven by the pack's own
     `meta.language.re`, so the JSON stays the one source of truth for the gate.
  3. `patterns.ts` — the pack's patterns are appended **after** the built-ins;
     `analyze()` takes the first match, so a Madeira rule never shadows one of
     CrashLens' own rules for Java, Python, JavaScript, C/C++ or Git.
- Data: `../madeira-patterns.json` is embedded as `PACK`, so the app carries no
  second copy and needs no resource load at analyze time.

## API

| Member | Meaning |
|---|---|
| `CrashLensEngine.analyzeJSON(text)` | The `AnalysisResult` as JSON text, or the string `"null"` when no pattern and no `Exception`/`Error` line matched. `lines` (the split log) is dropped: the caller already has the text. |
| `CrashLensEngine.shrink(text)` | `[text, note]` from `reduceLog`: a log over 1e6 characters or 8000 lines is cut down to error-adjacent lines, `note` says so, else `null`. |
| `CrashLensEngine.patternIds` | Every rule id, built-in then Madeira. |
| `CrashLensEngine.commit` | `fb53aa8`. |

## Rebuilding

Nothing in the app's build runs this — the bundle is committed, because this
repository has no Node toolchain. Rebuild only when the pack or the patch
changes:

```sh
git clone https://github.com/brogamery2-byte/CrashLens.git /tmp/crashlens
git -C /tmp/crashlens checkout fb53aa8
(cd /tmp/crashlens && npm ci)
node app/Madeira/CrashLens/engine/build.mjs --checkout /tmp/crashlens
```

`build.mjs` requires the checkout at that commit and clean, applies the patch,
writes the bundle, and restores the checkout. The bundle's header records the
SHA-256 of the pack and of the patch it was built from;
`tests/host/check-crashlens-madeira.py` recomputes both, so a pack change that
was not followed by a rebuild fails the build.
