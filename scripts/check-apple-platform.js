#!/usr/bin/env node
/**
 * The Apple app's platform rule (iOSClient/CLAUDE.md, "iOS project": the platform rules):
 * no UIKit or AppKit in a shared Swift file, and no iOS-only API in code that macOS compiles.
 * Every .swift file under iOSClient/BABOnline (and the unit and UI tests) compiles for iOS
 * and, with the macOS platform, for macOS, so:
 *
 * - `import UIKit` and `UIApplication` only in a file whose first code line is `#if os(iOS)`
 *   (a whole-file iOS file, e.g. `Foo+iOS.swift`), or under the app's `Platform/`;
 * - `import AppKit`, `NSApp` and `NSApplication` only in a file whose first code line is `#if os(macOS)`, or
 *   under the app's `Platform/`;
 * - iOS-only SwiftUI (`textInputAutocapitalization`, `navigationBarDrawer`,
 *   `navigationBarTitleDisplayMode`, the `topBar*` / `navigationBar*` toolbar placements,
 *   `keyboardType`, `fullScreenCover`, `insetGrouped`, `statusBarHidden`), the UIKit types
 *   `UIColor` / `UIImage` / `UIFont` / `UIScreen` / `UIDevice`, `AVAudioSession`,
 *   `RTCAudioSession` and `XCUIDevice.shared.orientation` only in code macOS does not compile:
 *   inside an `#if` branch that excludes macOS (`#if os(iOS)`, `#if !os(macOS)`,
 *   `#if os(iOS) || os(visionOS)`, the `#else` of `#if os(macOS)`; any nesting), or under the
 *   app's `Platform/`. A branch that may hold on macOS (`#if os(iOS) || os(macOS)`,
 *   `#if DEBUG`) is checked.
 *
 * Comments and string literals are not read. Run by CI (ci.yml) on Ubuntu, so the rule holds
 * before any macOS build runs.
 *
 *   node scripts/check-apple-platform.js          the app and both test folders
 *   node scripts/check-apple-platform.js --app    the app only
 *   node scripts/check-apple-platform.js --tests  the test folders only
 * Exit 1 and list every offending line.
 */
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const IOS_CLIENT = path.join(ROOT, 'iOSClient');
const APP = path.join(IOS_CLIENT, 'BABOnline');
/** The test folders, scanned like the app but with no `Platform/` exemption. */
const TEST_DIRS = ['BABOnlineTests', 'BABOnlineUITests'].map((d) => path.join(IOS_CLIENT, d));

/** What may appear only in a whole file of one platform: the pattern and the platform. */
const RULES = [
    { what: 'import UIKit', re: /^\s*(@\w+\s+)*import\s+((class|struct|enum|protocol|typealias|func|var|let)\s+)?UIKit\b/, os: 'iOS' },
    { what: 'UIApplication', re: /\bUIApplication\b/, os: 'iOS' },
    { what: 'import AppKit', re: /^\s*(@\w+\s+)*import\s+((class|struct|enum|protocol|typealias|func|var|let)\s+)?AppKit\b/, os: 'macOS' },
    { what: 'NSApp', re: /\bNSApp\b/, os: 'macOS' },
    { what: 'NSApplication', re: /\bNSApplication\b/, os: 'macOS' },
];

/**
 * What macOS does not have: allowed only in code macOS does not compile (an `#if` branch
 * that excludes macOS, at any depth), or under the app's `Platform/` (View+Platform.swift's
 * helpers, PlatformTypes).
 */
const IOS_ONLY = [
    { what: 'textInputAutocapitalization', re: /\btextInputAutocapitalization\b/ },
    { what: 'navigationBarDrawer', re: /\bnavigationBarDrawer\b/ },
    { what: 'navigationBarTitleDisplayMode', re: /\bnavigationBarTitleDisplayMode\b/ },
    { what: 'topBarLeading', re: /\btopBarLeading\b/ },
    { what: 'topBarTrailing', re: /\btopBarTrailing\b/ },
    { what: 'navigationBarLeading', re: /\bnavigationBarLeading\b/ },
    { what: 'navigationBarTrailing', re: /\bnavigationBarTrailing\b/ },
    { what: 'keyboardType', re: /\bkeyboardType\b/ },
    { what: 'fullScreenCover', re: /\bfullScreenCover\b/ },
    { what: 'insetGrouped', re: /\b(insetGrouped|InsetGroupedListStyle)\b/ },
    { what: 'statusBarHidden', re: /\bstatusBarHidden\b/ },
    { what: 'UIColor', re: /\bUIColor\b/ },
    { what: 'UIImage', re: /\bUIImage\b/ },
    { what: 'UIFont', re: /\bUIFont\b/ },
    { what: 'UIScreen', re: /\bUIScreen\b/ },
    { what: 'UIDevice', re: /\bUIDevice\b/ },
    { what: 'AVAudioSession', re: /\bAVAudioSession\b/ },
    { what: 'RTCAudioSession', re: /\bRTCAudioSession\b/ },
    { what: 'XCUIDevice.shared.orientation', re: /\bXCUIDevice\s*\.\s*shared\s*\.\s*orientation\b/ },
];

/**
 * `source` with comments and string literals blanked (line breaks kept, so line numbers
 * hold). Handles `//`, nested block comments, "..." with escapes and """ multi-line strings.
 */
function stripCommentsAndStrings(source) {
    let out = '';
    let i = 0;
    let depth = 0; // block comment nesting
    let inString = null; // '"' or '"""'
    const n = source.length;
    while (i < n) {
        const c = source[i];
        const next = source.slice(i, i + 3);
        if (depth > 0) {
            if (source.startsWith('/*', i)) { depth += 1; i += 2; continue; }
            if (source.startsWith('*/', i)) { depth -= 1; i += 2; continue; }
            out += c === '\n' ? '\n' : ' ';
            i += 1;
            continue;
        }
        if (inString) {
            if (c === '\\') { out += '  '; i += 2; continue; }
            if (inString === '"""' && next === '"""') { inString = null; out += '   '; i += 3; continue; }
            if (inString === '"' && (c === '"' || c === '\n')) { inString = null; out += c === '\n' ? '\n' : ' '; i += 1; continue; }
            out += c === '\n' ? '\n' : ' ';
            i += 1;
            continue;
        }
        if (source.startsWith('//', i)) {
            while (i < n && source[i] !== '\n') { out += ' '; i += 1; }
            continue;
        }
        if (source.startsWith('/*', i)) { depth = 1; i += 2; out += '  '; continue; }
        if (next === '"""') { inString = '"""'; out += '   '; i += 3; continue; }
        if (c === '"') { inString = '"'; out += ' '; i += 1; continue; }
        out += c;
        i += 1;
    }
    return out;
}

/** The platform a whole file is for (its first code line `#if os(iOS)` / `#if os(macOS)`), or null. */
function filePlatform(code) {
    const first = code.split('\n').map((l) => l.trim()).find((l) => l.length > 0);
    const m = first && first.match(/^#if\s+os\((iOS|macOS)\)\s*$/);
    return m ? m[1] : null;
}

/**
 * The value of an `#if` condition when compiling for native macOS: true, false or null
 * (unknown: a build flag such as DEBUG, `canImport` of another module, `swift(>=…)`).
 * `os(macOS)` is true and every other `os(…)` false; `targetEnvironment(simulator)` and
 * `targetEnvironment(macCatalyst)` are false (a native Mac build is neither);
 * `canImport(UIKit)` is false. `!`, `&&`, `||` and parentheses use three-valued logic.
 */
function onMacOS(condition) {
    const tokens = condition.match(/\|\||&&|!|\(|\)|[A-Za-z_][\w.]*\s*\([^()]*\)|[A-Za-z_]\w*/g) || [];
    let i = 0;
    const not = (v) => (v === null ? null : !v);
    const and = (a, b) => (a === false || b === false ? false : a === null || b === null ? null : true);
    const or = (a, b) => (a === true || b === true ? true : a === null || b === null ? null : false);
    function atom(t) {
        const call = t.match(/^(\w+)\s*\(\s*([^()]*?)\s*\)$/);
        if (call) {
            const [, fn, arg] = call;
            if (fn === 'os') return arg === 'macOS';
            if (fn === 'targetEnvironment') return arg === 'simulator' || arg === 'macCatalyst' ? false : null;
            if (fn === 'canImport') return arg === 'UIKit' ? false : arg === 'AppKit' ? true : null;
            return null;
        }
        if (t === 'true') return true;
        if (t === 'false') return false;
        return null;
    }
    function primary() {
        const t = tokens[i++];
        if (t === '!') return not(primary());
        if (t === '(') { const v = disjunction(); i += 1; return v; }
        return t === undefined ? null : atom(t);
    }
    function conjunction() {
        let v = primary();
        while (tokens[i] === '&&') { i += 1; v = and(v, primary()); }
        return v;
    }
    function disjunction() {
        let v = conjunction();
        while (tokens[i] === '||') { i += 1; v = or(v, conjunction()); }
        return v;
    }
    return disjunction();
}

/**
 * For each line of `code` (comments and strings already blanked): true when macOS never
 * compiles it, because it sits in an `#if` / `#elseif` / `#else` branch whose condition is
 * false on macOS (at any depth). A branch's condition includes "no earlier branch held".
 * The directive lines themselves count as compiled.
 */
function macOSExcludedLines(code) {
    const stack = []; // per open #if: { earlier: any earlier branch may hold on macOS?, excluded }
    const excludedNow = () => stack.some((f) => f.excluded);
    return code.split('\n').map((text) => {
        const line = text.trim();
        let m;
        if ((m = line.match(/^#if\b(.*)$/))) {
            const v = onMacOS(m[1]);
            stack.push({ earlier: v, excluded: v === false });
            return false;
        }
        if ((m = line.match(/^#elseif\b(.*)$/)) && stack.length) {
            const f = stack[stack.length - 1];
            const v = onMacOS(m[1]);
            // this branch holds when no earlier one did and its own condition does
            const holds = f.earlier === true ? false : v === false ? false : f.earlier === false && v === true ? true : null;
            f.excluded = holds === false;
            f.earlier = f.earlier === true || v === true ? true : f.earlier === false && v === false ? false : null;
            return false;
        }
        if (/^#else\b/.test(line) && stack.length) {
            const f = stack[stack.length - 1];
            f.excluded = f.earlier === true;
            f.earlier = true;
            return false;
        }
        if (/^#endif\b/.test(line)) {
            stack.pop();
            return false;
        }
        return excludedNow();
    });
}

/**
 * The offending lines of one file: [{ line, what, os }]. `rel` is the path under the scanned
 * folder; `platformExempt` (the app) lets `Platform/` hold both halves.
 */
function checkSource(rel, source, { platformExempt = true } = {}) {
    if (platformExempt && rel.split(/[\\/]/)[0] === 'Platform') return [];
    const code = stripCommentsAndStrings(source);
    const platform = filePlatform(code);
    const excluded = macOSExcludedLines(code);
    const problems = [];
    code.split('\n').forEach((text, index) => {
        for (const rule of RULES) {
            if (rule.re.test(text) && platform !== rule.os) {
                problems.push({ line: index + 1, what: rule.what, os: rule.os });
            }
        }
        // an import line is the import rules' (`import class UIKit.UIImage` is one problem)
        if (excluded[index] || /^\s*(@\w+\s+)*import\b/.test(text)) return;
        for (const rule of IOS_ONLY) {
            if (rule.re.test(text)) problems.push({ line: index + 1, what: rule.what, os: 'iOS', block: true });
        }
    });
    return problems;
}

function swiftFiles(dir) {
    return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
        const p = path.join(dir, e.name);
        if (e.isDirectory()) return swiftFiles(p);
        return e.name.endsWith('.swift') ? [p] : [];
    });
}

/** Every offending line under `dir`: [{ file, line, what, os }], `file` relative to `dir`. */
function checkDir(dir, options) {
    return swiftFiles(dir).sort().flatMap((file) => {
        const rel = path.relative(dir, file);
        return checkSource(rel, fs.readFileSync(file, 'utf8'), options).map((p) => ({ file: rel, ...p }));
    });
}

/** Every offending line under the app folder (`Platform/` exempt). */
function checkApp(appDir = APP) {
    return checkDir(appDir, { platformExempt: true });
}

/** Every offending line under the test folders (no exemption): `file` relative to iOSClient. */
function checkTests(testDirs = TEST_DIRS) {
    return testDirs.flatMap((dir) => checkDir(dir, { platformExempt: false })
        .map((p) => ({ ...p, file: path.join(path.basename(dir), p.file) })));
}

if (require.main === module) {
    const args = process.argv.slice(2);
    const app = !args.includes('--tests');
    const tests = !args.includes('--app');
    const problems = [
        ...(app ? checkApp().map((p) => ({ ...p, file: path.join('BABOnline', p.file) })) : []),
        ...(tests ? checkTests() : []),
    ];
    if (problems.length) {
        for (const p of problems) {
            const where = p.block
                ? 'outside an #if branch that excludes macOS or Platform/'
                : `outside a whole-file #if os(${p.os}) file or Platform/`;
            console.error(`iOSClient/${p.file}:${p.line}: ${p.what} ${where}`);
        }
        console.error(`\n${problems.length} platform rule violation(s): see iOSClient/CLAUDE.md, "iOS project" (the platform rules).`);
        process.exit(1);
    }
    console.log('Apple platform rule: ok');
}

module.exports = { checkSource, checkApp, checkTests, checkDir, stripCommentsAndStrings, filePlatform, onMacOS, macOSExcludedLines };
