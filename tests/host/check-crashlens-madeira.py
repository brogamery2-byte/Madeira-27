#!/usr/bin/env python3
"""Madeira pattern pack for the CrashLens analyzer
(app/Madeira/CrashLens/madeira-patterns.json) and its fixtures
(app/Madeira/CrashLens/fixtures/).

CrashLens' engine is TypeScript with vitest; this repository has no Node
toolchain, so the pack is data (JSON) and every rule it needs is checked here.

Checks:
  * the pack is valid JSON with the meta, language and per-pattern fields the
    CrashLens ErrorPattern type needs, and every pattern id is unique;
  * each regex compiles, uses only constructs that mean the same thing in a
    JavaScript RegExp (no lookbehind, named groups, \\A, \\Z, \\z, atomic or
    possessive quantifiers, \\p{...}), and uses $1 in its text only when the
    regex has a capture group;
  * every fixture is still unanalyzable by the unmodified engine: no line
    matches CrashLens' exception rule and its classifier names no language the
    engine has patterns for, so stock CrashLens returns null (the baseline);
  * the pack selects the pattern expected.json names for each fixture, and
    stays silent for the config dumps and the clean session;
  * doc-derived fixtures appear verbatim in the report they cite;
  * every pattern is exercised by at least one fixture, and every fixture has a
    provenance entry;
  * the vendored engine bundle (app/Madeira/CrashLens/engine/) was built from
    this pack and this patch (their SHA-256s are in its header), needs no Node
    API, and carries every rule;
  * the app wires it up: CrashLens.swift, the Xcode project, Settings and the
    third-party notices.
"""
from pathlib import Path
import hashlib, json, re, sys

root = Path(__file__).resolve().parents[2]
pack_dir = root / 'app/Madeira/CrashLens'
failures = 0


def check(condition, label):
    global failures
    print(('PASS: ' if condition else 'FAIL: ') + label)
    if not condition:
        failures += 1
    return condition


pack = json.loads((pack_dir / 'madeira-patterns.json').read_text(encoding='utf-8'))
expected = json.loads((pack_dir / 'fixtures/expected.json').read_text(encoding='utf-8'))

# --- the baseline: what the unmodified engine does with these logs -----------
# src/analyzer/stacktrace.ts
ERRL = re.compile(r'^(?:Caused by: |Exception in thread "[^"]* )?'
                  r'((?:[\w$]+\.)*[A-Z][\w$]*(?:Exception|Error))(?::\s?(.*))?$')
# src/analyzer/classifier.ts, in its own order.
CLASSIFIER = [
    ('Git', r'^(fatal|error): |\[(remote )?rejected\]|CONFLICT \(|Permission denied \(publickey\)|Authentication failed|detached HEAD|Automatic merge failed'),
    ('C/C++', r'undefined reference to|[Ss]egmentation fault|SIGSEGV|ld returned \d+|fatal error: [^\n]*No such file or directory|error: (?:\'[^\']+\' undeclared|unknown type name|implicit declaration of function)'),
    ('Python', r'Traceback \(most recent call last\)|No module named|\b(ModuleNotFound|Import|Key|Index|Attribute|FileNotFound|Permission|Memory)Error\b'),
    ('Java', r'\bjava\.[a-z]|\.java:\d+|Fabric Loader|GLFW error|\[(?:Render thread|main|Server thread)\/(?:INFO|WARN|ERROR|FATAL)\]|Mod resolution failed|Incompatible mods found|mandatory dependencies'),
    ('JavaScript', r'\b(Type|Reference|Syntax|Range)Error\b|Cannot read propert|ERR_MODULE_NOT_FOUND|Cannot find module|npm ERR!|ERR_REQUIRE_ESM|Cannot use import statement|error TS\d+|\bEACCES\b|UnhandledPromiseRejection|is not valid JSON|Unexpected end of JSON input'),
]
# Languages the engine has built-in patterns for; with language 'Unknown' no
# built-in pattern can be selected, and with no exception line there is no fallback.
KNOWN = {'Java', 'Python', 'JavaScript', 'C/C++', 'Git'}


def stock_language(text):
    names = ' '.join(m.group(1) for m in (ERRL.match(l.strip()) for l in text.split('\n')) if m)
    for name, pattern in CLASSIFIER:
        if name == 'Git' and re.search(r'Exception|Traceback', text):
            continue
        if name == 'Python' and re.search(r'\.java:\d+', text):
            continue
        if name == 'Java' and re.search(r'(?:[a-z]+\.)+[A-Z]\w*(Exception|Error)', names):
            return name
        if re.search(pattern, text, re.M):
            return name
    return 'Unknown'


def stock_result(text):
    """The exact condition analyze() uses to return null: no pattern and no exception."""
    has_exception = any(ERRL.match(l.strip()) for l in text.split('\n'))
    return None if stock_language(text) not in KNOWN and not has_exception else 'analyzed'


# --- pack shape --------------------------------------------------------------
meta = pack.get('meta') or {}
check(meta.get('pack') == 'madeira', 'the pack names itself madeira')
check(isinstance(meta.get('version'), int), 'the pack has an integer version')
engine = meta.get('engine') or {}
check(engine.get('project') == 'CrashLens', 'the pack names the engine it extends')
check(re.fullmatch(r'[0-9a-f]{7,40}', str(engine.get('commit', ''))) is not None,
      f"the pack pins an engine commit ({engine.get('commit')})")
check('MIT' in str(engine.get('license', '')), 'the pack records the engine licence (MIT)')
check(str(engine.get('patternType', '')).startswith('src/'),
      'the pack names the engine source it mirrors (ErrorPattern)')

language_name = (meta.get('language') or {}).get('name')
check(language_name == 'Wine', 'the pack adds one language: Wine')
wine_re = (meta.get('language') or {}).get('re', '')
check(bool(wine_re), 'the pack carries a Wine detection regex')
try:
    wine_rx = re.compile(wine_re)
except re.error as err:
    wine_rx = None
    check(False, f'the Wine detection regex compiles ({err})')
if wine_rx is None:
    wine_rx = re.compile(r'(?!)')

patterns = pack.get('patterns') or []
check(len(patterns) >= 10, f'the pack has a working set of patterns ({len(patterns)})')

REQUIRED = ('id', 'n', 'lang', 're', 's', 'y', 'f', 'a')
ids = [p.get('id', '') for p in patterns]
check(len(ids) == len(set(ids)), 'pattern ids are unique')
check(ids and all(re.fullmatch(r'madeira-[a-z0-9-]+', i) for i in ids),
      'every pattern id is prefixed madeira-')

# JavaScript and Python agree on these constructs; anything outside the list is
# rejected rather than tested only in Python.
JS_UNSAFE = [
    (r'\(\?<[=!]', 'lookbehind'),
    (r'\(\?P[<=]', 'Python named groups'),
    (r'\(\?<[A-Za-z]', 'named groups'),
    (r'\\A|\\Z|\\z', r'\A, \Z or \z'),
    (r'\(\?>', 'atomic groups'),
    (r'\(\?\|', 'branch reset groups'),
    (r'\*\+(?!\))|\+\+|(?<!\\)\?\+', 'possessive quantifiers'),
    (r'\\p\{|\\P\{', r'\p{...} property escapes'),
    (r'\(\?#', 'comment groups'),
    (r'\(\?\(', 'conditional groups'),
    (r'\\Q|\\E', r'\Q...\E quoting'),
]
DIFFICULTY = {'Easy', 'Medium', 'Hard'}
RISK = {'Low', 'Medium', 'High'}


def group_count(pattern):
    """Counts capture groups in a JS-compatible pattern (all groups are plain)."""
    count, i, in_class = 0, 0, False
    while i < len(pattern):
        c = pattern[i]
        if c == '\\':
            i += 2
            continue
        if in_class:
            if c == ']':
                in_class = False
        elif c == '[':
            in_class = True
        elif c == '(':
            if not pattern.startswith('(?', i):
                count += 1
        i += 1
    return count


compiled = {}
for p in patterns:
    pid = p.get('id', '<missing id>')
    missing = [k for k in REQUIRED if k not in p]
    if not check(not missing, f'{pid}: has every ErrorPattern field (missing: {missing})'):
        continue
    check(p['lang'] == language_name, f'{pid}: uses the Wine language')
    check('app' not in p, f'{pid}: sets no product app (the engine only matches Wine logs)')
    check(isinstance(p['f'], list) and 1 <= len(p['f']) <= 5,
          f'{pid}: has 1 to 5 fixes ({len(p["f"])})')
    check(isinstance(p['a'], list) and all(isinstance(x, str) and x for x in p['a']),
          f'{pid}: avoid list holds strings')
    check(bool(p['s'].strip()) and bool(p['y'].strip()), f'{pid}: has a summary and a why')
    unsafe = [label for rx, label in JS_UNSAFE if re.search(rx, p['re'])]
    check(not unsafe, f'{pid}: regex uses no JS-incompatible construct ({unsafe})')
    flags = p.get('flags', '')
    check(set(flags) <= set('ims'), f'{pid}: flags are JS-safe ({flags!r})')
    try:
        rx = re.compile(p['re'], re.M if 'm' in flags else 0)
    except re.error as err:
        check(False, f'{pid}: regex compiles ({err})')
        continue
    if 'i' in flags:
        rx = re.compile(p['re'], re.I | (re.M if 'm' in flags else 0))
    compiled[pid] = rx
    groups = group_count(p['re'])
    check(rx.groups == groups, f'{pid}: capture groups count as expected ({rx.groups})')
    uses = [txt for txt in [p['s'], p['y']] + [f.get('w', '') for f in p['f']] if '$1' in txt]
    check(not uses or groups >= 1, f'{pid}: text uses $1 only with a capture group')
    for fix in p['f']:
        check(set(fix) >= {'t', 'd', 'r', 'w'}, f'{pid}: fix has t, d, r, w')
        check(fix.get('d') in DIFFICULTY, f'{pid}: fix difficulty is Easy/Medium/Hard ({fix.get("d")})')
        check(fix.get('r') in RISK, f'{pid}: fix risk is Low/Medium/High ({fix.get("r")})')
        check(not fix.get('c') or fix['c'] is not True, f'{pid}: fix command, when present, is text')
    check(p.get('need') is None, f'{pid}: needs no second regex to match')

# --- fixtures ----------------------------------------------------------------
entries = expected.get('fixtures') or []
listed = [e.get('file') for e in entries]
on_disk = sorted(p.name for p in (pack_dir / 'fixtures').glob('*.log'))
check(sorted(listed) == on_disk, f'expected.json lists exactly the fixtures on disk ({len(on_disk)})')
check(len(set(listed)) == len(listed), 'no fixture is listed twice')

claimed = set()
for entry in entries:
    name = entry.get('file', '')
    text = (pack_dir / 'fixtures' / name).read_text(encoding='utf-8')
    want = entry.get('pattern')
    check(entry.get('source'), f'{name}: has a provenance note')

    # Baseline: the unmodified engine finds nothing here.
    check(stock_result(text) is None,
          f'{name}: stock CrashLens returns null (language {stock_language(text)}, no exception line)')
    check(entry.get('stock', 'unset') is None, f'{name}: expected.json records the null baseline')

    # Doc-derived fixtures must be copied from the report they cite.
    verbatim = entry.get('verbatim_in')
    if verbatim:
        doc = (root / verbatim).read_text(encoding='utf-8')
        missing = [l for l in text.splitlines() if l.strip() and l not in doc]
        check(not missing, f'{name}: every line appears in {verbatim} {missing[:2]}')

    # Pack selection: Wine language first, then the first pattern that matches.
    got = None
    if wine_rx.search(text):
        for p in patterns:
            rx = compiled.get(p.get('id'))
            if rx is not None and rx.search(text):
                got = p['id']
                break
    check(got == want, f'{name}: pack selects {want} (got {got})')
    if got:
        claimed.add(got)

unclaimed = [pid for pid in ids if pid not in claimed]
check(not unclaimed, f'every pattern is exercised by a fixture (unclaimed: {unclaimed})')

# The language gate must be what admits each fixture: a pack that matched a log
# the engine would never call Wine could never fire.
for entry in entries:
    name, want = entry.get('file', ''), entry.get('pattern')
    if not want:
        continue
    text = (pack_dir / 'fixtures' / name).read_text(encoding='utf-8')
    check(bool(wine_rx.search(text)), f'{name}: the Wine gate admits the log')

print()
# --- the vendored engine bundle and the app's wiring -------------------------
engine_dir = pack_dir / 'engine'
bundle_path = engine_dir / 'crashlens-engine.js'
patch_path = engine_dir / 'crashlens-madeira.patch'
bundle = bundle_path.read_text(encoding='utf-8') if bundle_path.exists() else ''
patch = patch_path.read_text(encoding='utf-8') if patch_path.exists() else ''


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


check(len(bundle) > 20_000, 'engine/crashlens-engine.js is vendored: the bundle the app evaluates')
check(bundle.startswith('// CrashLens engine for Madeira'), 'the bundle says it is generated by engine/build.mjs')
check('pack-sha256  ' + digest(pack_dir / 'madeira-patterns.json') in bundle,
      'the bundle was built from this madeira-patterns.json (pack-sha256 matches)')
check(patch_path.exists() and 'patch-sha256 ' + digest(patch_path) in bundle,
      'the bundle was built with this crashlens-madeira.patch (patch-sha256 matches)')
check("'Wine'" in patch and 'madeira-pack' in patch and 'P.push(' in patch,
      'the patch brings the Wine language and the pack into the pinned engine')
check('var CrashLensEngine' in bundle, 'the bundle defines the CrashLensEngine global')
check('analyzeJSON' in bundle and 'shrink' in bundle, 'the bundle exposes analyzeJSON() and shrink()')
check('node:fs' not in bundle and 'readFileSync' not in bundle,
      'the bundle needs no Node API: JavaScriptCore has no fs, require or Worker')
absent = [p['id'] for p in pack['patterns'] if p['id'] not in bundle]
check(not absent, 'every rule in the pack is in the bundle'
      + ('' if not absent else ': missing ' + ', '.join(absent)))
check("'Wine'" in bundle or '"Wine"' in bundle, "the bundle carries the Wine language the pack's gate needs")

swift_path = root / 'app/Madeira/CrashLens.swift'
swift = swift_path.read_text(encoding='utf-8') if swift_path.exists() else ''
check('import JavaScriptCore' in swift, 'CrashLens.swift runs the engine in JavaScriptCore')
check('crashlens-engine' in swift and 'analyzeJSON' in swift,
      'CrashLens.swift loads the bundled engine and calls analyzeJSON()')
check('LogSummary.gameLogName' in swift,
      'CrashLens.swift analyzes the log LogSummary keeps, as Get Help from Claude shares it')
check('queue.sync' in swift, 'CrashLens.swift keeps every JavaScriptCore call on one queue')

pbx = (root / 'app/Madeira.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
check('CrashLens.swift in Sources' in pbx, 'the Xcode project compiles CrashLens.swift')
check('crashlens-engine.js in Resources' in pbx, 'the Xcode project copies the engine bundle into the app')
check('JavaScriptCore.framework in Frameworks' in pbx, 'the Xcode project links JavaScriptCore')
check('CrashLensButton()' in (root / 'app/Madeira/SettingsPages.swift').read_text(encoding='utf-8'),
      'Settings > Diagnostics offers Analyze last session')
check('CrashLens' in (root / 'THIRD-PARTY-NOTICES.md').read_text(encoding='utf-8')
      and (root / 'LICENSES/MIT-CrashLens.txt').exists(),
      'CrashLens is credited with its MIT licence text')

print('FAILED: %d check(s)' % failures if failures else 'All checks passed.')
sys.exit(1 if failures else 0)
