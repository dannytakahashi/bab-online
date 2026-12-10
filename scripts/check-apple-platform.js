#!/usr/bin/env node
/**
 * The Apple app's platform rule (iOSClient/CLAUDE.md, "iOS project": the platform rules):
 * no UIKit or AppKit in a shared Swift file, and no iOS-only API in code that macOS compiles.
 * Every .swift file under iOSClient/BABOnline (and the unit and UI tests) compiles for iOS
 * and, with the macOS platform, for macOS, so:
 *
 * - `import UIKit` and `UIApplication` only in a whole-file iOS file (first code line
 *   `#if os(iOS)`, e.g. `Foo+iOS.swift`) and only in code macOS never compiles (so not after
 *   the leading block's `#endif`, nor in its `#else`), or under the app's `Platform/`;
 * - `import AppKit`, `NSApp` and `NSApplication` likewise only in a whole-file `#if os(macOS)`
 *   file, in code iOS never compiles, or under the app's `Platform/`;
 * - iOS-only SwiftUI (`textInputAutocapitalization`, `navigationBarDrawer`,
 *   `navigationBarTitleDisplayMode`, the `topBar*` / `navigationBar*` toolbar placements,
 *   `keyboardType`, `fullScreenCover`, `insetGrouped`, `statusBarHidden`), every other `UI…`
 *   name (UIKit's types and functions, `UIHostingController`, `UIGraphicsImageRenderer`,
 *   `@UIApplicationDelegateAdaptor`, …; not this project's `UIFixture`), the `AVAudioSession…`
 *   and `RTCAudioSession…` names (in a scoped import too), `XCUIDevice` (the UI tests turn the
 *   simulator and press Home through Fixture's iOS half) and any `.orientation = …` only in
 *   code macOS does not compile: inside an `#if` branch that excludes macOS (`#if os(iOS)`,
 *   `#if !os(macOS)`, `#if os(iOS) || os(visionOS)`, the `#else` of `#if os(macOS)`; any
 *   nesting), or under the app's `Platform/`. A branch that may hold on macOS
 *   (`#if os(iOS) || os(macOS)`, `#if DEBUG`) is checked.
 *
 * And every XCTestCase subclass in BABOnlineUITests (and any subclass of one that declares tests
 * or overrides setUpWithError; attributes, generics and a `{` on a later line allowed) starts
 * its `setUpWithError` with `try MacUIGuard.require(…)` (macOS XCUITest drives the real cursor:
 * on macOS the guard skips unless BABOnlineUI-macOS.xctestplan runs it in a VM, which
 * MacUIGuard.swift checks in the test process: `kern.hv_vmm_present`, kept by this script;
 * iOSClient/CLAUDE.md, "macOS app"), in code macOS compiles.
 *
 * Comments and string literals are not read; the code in a string's interpolation is. Run
 * by CI (ci.yml) on Ubuntu, so the rule holds before any macOS build runs.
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
 * Names that start `UI` and a capital but are not UIKit's: this project's own (the DEBUG
 * fixtures' `UIFixture`), and the two the whole-file rules own (`UIKit`, the module, as in
 * `#if canImport(UIKit)`; `UIApplication`). Every other `UI…` name is UIKit's, or iOS-only
 * SwiftUI (`UIViewRepresentable`, `@UIApplicationDelegateAdaptor`).
 */
const UI_NAMES_ALLOWED = new Set(['UIFixture', 'UIKit', 'UIApplication']);

/**
 * What macOS does not have: allowed only in code macOS does not compile (an `#if` branch
 * that excludes macOS, at any depth), or under the app's `Platform/` (View+Platform.swift's
 * helpers, PlatformTypes). `what` is the name reported (a function: of the match). A rule's
 * `supersedes` drops those names' reports from the same line (one report for
 * `XCUIDevice.shared.orientation = …`).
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
    // swiftc: 'unavailable in macOS' (checked on the macOS 26 SDK)
    { what: 'hoverEffect', re: /\bhoverEffect\b/ },
    { what: 'navigationBarHidden', re: /\bnavigationBarHidden\b/ },
    { what: 'statusBar(hidden:)', re: /\bstatusBar\s*\(\s*hidden\b/ },
    { what: 'tabViewStyle(.page)', re: /\btabViewStyle\s*\(\s*\.page\b/ },
    { what: 'listStyle(.grouped)', re: /\blistStyle\s*\(\s*\.grouped\b/ },
    { what: 'placement: .bottomBar', re: /\bplacement\s*:\s*\.bottomBar\b/ },
    { what: 'EditButton', re: /\bEditButton\b/ },
    { what: 'for: .navigationBar', re: /\bfor\s*:\s*\.navigationBar\b/ },
    { what: 'pickerStyle(.wheel)', re: /\bpickerStyle\s*\(\s*\.wheel\b/ },
    // UIKit's types and functions (UIColor, UIHostingController, UIGraphicsImageRenderer, …)
    { what: (m) => m[0], re: /\bUI[A-Z]\w*/g, skip: (m) => UI_NAMES_ALLOWED.has(m[0]) },
    { what: (m) => m[0], re: /\bAVAudioSession\w*/g },
    { what: (m) => m[0], re: /\bRTCAudioSession\w*/g },
    // the simulator's device: turned, or its Home button pressed, only through Fixture's iOS half
    { what: 'XCUIDevice.shared.orientation', re: /\bXCUIDevice\s*\.\s*shared\s*\.\s*orientation\b/, supersedes: ['XCUIDevice', 'orientation ='] },
    { what: 'XCUIDevice', re: /\bXCUIDevice\b/ },
    // the simulator's orientation set in a UI test (the app may have its own `orientation`)
    { what: 'orientation =', re: /\.\s*orientation\s*=(?!=)/, testsOnly: true },
];

/** Blanked text for `c`: a space, or the line break itself (line numbers hold). */
const blank = (c) => (c === '\n' ? '\n' : ' ');

/**
 * `source` with comments and string literals blanked (same length, line breaks kept, so
 * line numbers and columns hold). Handles `//`, nested block comments, "..." with escapes,
 * """ multi-line strings, raw strings (`#"..."#`, `##"..."##`, `#"""..."""#`: no escapes,
 * the closing quote wants the same number of `#`), and interpolation: the code inside
 * `\( … )` (`\#( … )` in a raw string) is kept and read, with its own parentheses, strings
 * and interpolations at any depth. With `keepStrings` the string literals (their quotes and
 * escapes too) are copied instead of blanked, and only comments go (check-apple-rules.js
 * compares the two to read the literals alone).
 */
function stripCommentsAndStrings(source, { keepStrings = false } = {}) {
    let out = '';
    let i = 0;
    let depth = 0; // block comment nesting
    const n = source.length;
    // the open contexts: { code: true, interp, parens } or { quote: '"' | '"""', hashes }
    const stack = [{ code: true, interp: false, parens: 0 }];
    const hashesAt = (j) => { let h = 0; while (source[j + h] === '#') h += 1; return h; };
    const skip = (count) => { for (let k = 0; k < count && i < n; k += 1) { out += blank(source[i]); i += 1; } };
    // a string literal's characters: blanked, or copied with keepStrings
    const lit = (count) => { if (!keepStrings) { skip(count); return; } out += source.slice(i, i + count); i = Math.min(n, i + count); };
    while (i < n) {
        const c = source[i];
        const top = stack[stack.length - 1];
        if (depth > 0) {
            if (source.startsWith('/*', i)) { depth += 1; skip(2); continue; }
            if (source.startsWith('*/', i)) { depth -= 1; skip(2); continue; }
            skip(1);
            continue;
        }
        if (top.code) {
            if (source.startsWith('//', i)) {
                while (i < n && source[i] !== '\n') skip(1);
                continue;
            }
            if (source.startsWith('/*', i)) { depth = 1; skip(2); continue; }
            const h = hashesAt(i);
            if (source.startsWith('"""', i + h)) { stack.push({ quote: '"""', hashes: h }); lit(h + 3); continue; }
            if (source[i + h] === '"') { stack.push({ quote: '"', hashes: h }); lit(h + 1); continue; }
            if (h > 0) { out += source.slice(i, i + h); i += h; continue; } // #if, #available, #selector…
            if (top.interp) {
                if (c === '(') top.parens += 1;
                if (c === ')') {
                    if (top.parens === 0) { stack.pop(); skip(1); continue; } // the interpolation's end
                    top.parens -= 1;
                }
            }
            out += c;
            i += 1;
            continue;
        }
        // in a string literal
        const closer = top.quote + '#'.repeat(top.hashes);
        if (source.startsWith(closer, i)) { stack.pop(); lit(closer.length); continue; }
        if (top.quote === '"' && c === '\n') { stack.pop(); skip(1); continue; } // unterminated: stop at the line's end
        if (c === '\\' && hashesAt(i + 1) >= top.hashes) {
            const after = i + 1 + top.hashes;
            if (source[after] === '(') { lit(after + 1 - i); stack.push({ code: true, interp: true, parens: 0 }); continue; }
            lit(after + 1 - i); // an escape: the backslash, the hashes and the escaped character
            continue;
        }
        lit(1);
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
 * The value of an `#if` condition when compiling for `platform` ('macOS', the default: a
 * native Mac build; or 'iOS'): true, false or null (unknown: a build flag such as DEBUG,
 * `canImport` of another module, `swift(>=…)`). `os(<platform>)` is true and every other
 * `os(…)` false. On macOS `targetEnvironment(simulator)` and `targetEnvironment(macCatalyst)`
 * are false (a native Mac build is neither), `canImport(UIKit)` false and `canImport(AppKit)`
 * true; on iOS the reverse imports, and the target environments are unknown.
 * `!`, `&&`, `||` and parentheses use three-valued logic.
 */
function onPlatform(condition, platform = 'macOS') {
    const tokens = condition.match(/\|\||&&|!|\(|\)|[A-Za-z_][\w.]*\s*\([^()]*\)|[A-Za-z_]\w*/g) || [];
    let i = 0;
    const not = (v) => (v === null ? null : !v);
    const and = (a, b) => (a === false || b === false ? false : a === null || b === null ? null : true);
    const or = (a, b) => (a === true || b === true ? true : a === null || b === null ? null : false);
    const mac = platform === 'macOS';
    function atom(t) {
        const call = t.match(/^(\w+)\s*\(\s*([^()]*?)\s*\)$/);
        if (call) {
            const [, fn, arg] = call;
            // `OSX` is Swift's still-accepted alias for macOS
            if (fn === 'os') return (arg === 'OSX' ? 'macOS' : arg) === platform;
            if (fn === 'targetEnvironment') return mac && (arg === 'simulator' || arg === 'macCatalyst') ? false : null;
            if (fn === 'canImport') return arg === 'UIKit' ? !mac : arg === 'AppKit' ? mac : null;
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

/** The value of an `#if` condition on native macOS (see onPlatform). */
function onMacOS(condition) {
    return onPlatform(condition, 'macOS');
}

/**
 * For each line of `code` (comments and strings already blanked): true when `platform`
 * ('macOS', the default, or 'iOS') never compiles it, because it sits in an `#if` /
 * `#elseif` / `#else` branch whose condition is false there (at any depth). A branch's
 * condition includes "no earlier branch held". The directive lines themselves count as
 * compiled.
 */
function excludedLines(code, platform = 'macOS') {
    const stack = []; // per open #if: { earlier: any earlier branch may hold?, excluded }
    const excludedNow = () => stack.some((f) => f.excluded);
    return code.split('\n').map((text) => {
        const line = text.trim();
        let m;
        if ((m = line.match(/^#if\b(.*)$/))) {
            const v = onPlatform(m[1], platform);
            stack.push({ earlier: v, excluded: v === false });
            return false;
        }
        if ((m = line.match(/^#elseif\b(.*)$/)) && stack.length) {
            const f = stack[stack.length - 1];
            const v = onPlatform(m[1], platform);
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

/** The lines native macOS never compiles (see excludedLines). */
function macOSExcludedLines(code) {
    return excludedLines(code, 'macOS');
}

const OTHER_OS = { iOS: 'macOS', macOS: 'iOS' };
const DIRECTIVE_LINE = /^\s*#(if|elseif|else|endif)\b/;

/** The iOS-only names `text` (one blanked line) uses: [what], once each. */
function iosOnlyUses(text, { tests = true } = {}) {
    const found = [];
    const dropped = new Set();
    for (const rule of IOS_ONLY) {
        if (rule.testsOnly && !tests) continue;
        const re = rule.re.global ? rule.re : new RegExp(rule.re.source, 'g');
        re.lastIndex = 0;
        let m;
        while ((m = re.exec(text))) {
            if (m[0].length === 0) re.lastIndex += 1;
            if (rule.skip && rule.skip(m)) continue;
            const what = typeof rule.what === 'function' ? rule.what(m) : rule.what;
            if (!found.includes(what)) found.push(what);
            (rule.supersedes || []).forEach((w) => dropped.add(w));
        }
    }
    return found.filter((w) => !dropped.has(w));
}

/**
 * The offending lines of one file: [{ line, what, os }]. `rel` is the path under the scanned
 * folder; `platformExempt` (the app) lets `Platform/` hold both halves.
 *
 * A whole-file rule (UIKit, AppKit) holds on a line of a whole-file file of its platform
 * (first code line `#if os(iOS)` / `#if os(macOS)`) that the other platform never compiles,
 * so code after the leading block's `#endif`, or in its `#else`, is checked.
 */
function checkSource(rel, source, { platformExempt = true } = {}) {
    if (platformExempt && rel.split(/[\\/]/)[0] === 'Platform') return [];
    const code = stripCommentsAndStrings(source);
    const platform = filePlatform(code);
    const excluded = { macOS: excludedLines(code, 'macOS'), iOS: excludedLines(code, 'iOS') };
    const problems = [];
    code.split('\n').forEach((text, index) => {
        let importRule = false;
        for (const rule of RULES) {
            if (!rule.re.test(text)) continue;
            if (rule.what.startsWith('import ')) importRule = true;
            if (platform !== rule.os || !excluded[OTHER_OS[rule.os]][index]) {
                problems.push({ line: index + 1, what: rule.what, os: rule.os });
            }
        }
        // an import of a whole module is the import rules' (`import class UIKit.UIImage` is
        // one problem); a scoped import of another module's iOS-only type is checked
        // (`import class AVFAudio.AVAudioSession`); directives (`#if canImport(UIKit)`) are not code
        if (excluded.macOS[index] || DIRECTIVE_LINE.test(text) || importRule) return;
        for (const what of iosOnlyUses(text, { tests: !platformExempt })) problems.push({ line: index + 1, what, os: 'iOS', block: true });
    });
    return problems;
}

/** The UI-test folder, whose test classes must call MacUIGuard first (checkUITestGuards). */
const UI_TEST_DIR_NAME = 'BABOnlineUITests';
/**
 * A class with an inheritance clause: attributes before it on the same line (`@MainActor`,
 * `@objc(Name)`), modifiers, a generic clause; its `{` may be on a later line. [1] the name,
 * [2] the superclass (the first inherited type).
 */
const UI_TEST_CLASS = /^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:final|public|internal|open|private|fileprivate)\s+)*class\s+(?!(?:var|let|func|subscript)\b)(\w+)\s*(?:<[^>]*>)?\s*:\s*([\w.]+)/;
const SET_UP_WITH_ERROR = /\boverride\s+func\s+setUpWithError\s*\(\s*\)\s*throws\b/;
/** A class-level setUpWithError's header from where it starts (attributes allowed); its `{` may follow on a later line. */
const SET_UP_HEAD = /^\s*(?:@\w+(?:\([^)]*\))?\s+)*override\s+func\s+setUpWithError\s*\(\s*\)\s*throws\b/;
const TEST_METHOD = /\bfunc\s+test\w*\s*\(/;
const MAC_UI_GUARD = /^\s*try\s+MacUIGuard\s*\.\s*require\s*\(/;

/**
 * The classes of one (comment- and string-free) source that must call MacUIGuard: every
 * XCTestCase subclass, and any other class (a subclass of a test class) that declares a test
 * method or overrides setUpWithError, so a subclass cannot replace a guarded setUp with an
 * unguarded one. [{ name, superclass, index (the class's line), open, end (its body's lines) }]
 */
function uiTestClassBodies(code) {
    const lines = code.split('\n');
    const found = [];
    lines.forEach((text, index) => {
        const m = text.match(UI_TEST_CLASS);
        if (!m) return;
        // the class body: from its first `{` (on this line or a later one) to the matching `}`
        let open = -1;
        let end = lines.length - 1;
        let depth = 0;
        for (let j = index; j < lines.length; j += 1) {
            const from = j === index ? m.index + m[0].length : 0;
            let closed = false;
            for (let k = from; k < lines[j].length; k += 1) {
                if (lines[j][k] === '{') { if (open < 0) open = j; depth += 1; }
                if (lines[j][k] === '}' && open >= 0) { depth -= 1; if (depth === 0) { closed = true; break; } }
            }
            if (closed) { end = j; break; }
        }
        if (open < 0) return;
        // what the class itself declares (depth 1 of its body)
        let tests = false;
        let setUp = false;
        depth = 0;
        for (let j = open; j <= end; j += 1) {
            const from = j === open ? lines[j].indexOf('{', j === index ? m.index + m[0].length : 0) : 0;
            const atClassLevel = depth === 1 || (j === open && depth === 0);
            const rest = lines[j].slice(Math.max(from, 0));
            if (atClassLevel && TEST_METHOD.test(rest)) tests = true;
            if (atClassLevel && SET_UP_WITH_ERROR.test(rest)) setUp = true;
            for (const c of rest) { if (c === '{') depth += 1; if (c === '}') depth -= 1; }
        }
        if (m[2] !== 'XCTestCase' && !tests && !setUp) return;
        found.push({ name: m[1], superclass: m[2], index, open, end });
    });
    return { lines, found };
}

/**
 * The UI-test classes of one file that do not start `setUpWithError` with
 * `try MacUIGuard.require(…)`: [{ line, what, guard: true }], at the class's line. The call
 * must be the method's first statement, in a method macOS compiles (not inside an `#if` that
 * excludes macOS), directly in the class's body. Every XCTestCase subclass is checked, and so is
 * a subclass of one that declares tests or overrides setUpWithError (uiTestClassBodies).
 */
function checkUITestGuards(source) {
    const code = stripCommentsAndStrings(source);
    const excluded = excludedLines(code, 'macOS');
    const { lines, found } = uiTestClassBodies(code);
    return found.flatMap(({ name, index, open, end }) => {
        let guarded = false;
        let depth = 0;
        for (let j = open; j <= end && !guarded; j += 1) {
            const from = j === open ? lines[j].indexOf('{') : 0;
            const text = lines[j];
            for (let k = 0; k < text.length; k += 1) {
                if (k < from) continue;
                // a setUpWithError that opens at class level (depth 1, just inside the body)
                if (depth === 1 && !excluded[j] && (k === 0 || /[\s;{}]/.test(text[k - 1]))) {
                    const h = text.slice(k).match(SET_UP_HEAD);
                    if (h) {
                        // the method's body: its `{` (here or on a later line), then its first code line
                        const rest = [text.slice(k + h[0].length), ...lines.slice(j + 1, end + 1)].join('\n');
                        const brace = rest.match(/^\s*\{/);
                        const body = brace ? rest.slice(brace[0].length).split('\n') : [];
                        const next = body.find((l) => l.trim()) || '';
                        guarded = guarded || (MAC_UI_GUARD.test(next) && !DIRECTIVE_LINE.test(next));
                    }
                }
                if (text[k] === '{') depth += 1;
                if (text[k] === '}') depth -= 1;
            }
        }
        return guarded ? [] : [{ line: index + 1, what: `${name}: setUpWithError must start with try MacUIGuard.require(…)`, guard: true }];
    });
}

/**
 * MacUIGuard.swift must keep its in-process VM check (`kern.hv_vmm_present` read in the test
 * process, so a macOS UI plan picked in Xcode or run by xcodebuild on a real Mac skips) and
 * the at-the-keyboard escape only mac-ui-tests.sh sets: [{ line, what, guard: true }].
 */
function checkMacUIGuardSource(source) {
    const code = stripCommentsAndStrings(source);
    // the string literals the check needs, outside comments (MacUIGuard.swift has no `//` in a string)
    const literals = source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
    const problems = [];
    const need = (ok, what) => { if (!ok) problems.push({ line: 1, what, guard: true }); };
    need(/\bsysctlbyname\s*\(/.test(code) && literals.includes('"kern.hv_vmm_present"'),
        'MacUIGuard must read sysctl kern.hv_vmm_present in the test process');
    need(/\bvmmPresent\s*==\s*1\b/.test(code), 'MacUIGuard.enabled must require vmmPresent == 1 (or the at-the-keyboard run)');
    need(literals.includes('"BAB_MAC_UI_AT_KEYBOARD"'), 'MacUIGuard must honour only the script\'s BAB_MAC_UI_AT_KEYBOARD escape');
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
    const uiTests = path.basename(dir) === UI_TEST_DIR_NAME;
    return swiftFiles(dir).sort().flatMap((file) => {
        const rel = path.relative(dir, file);
        const source = fs.readFileSync(file, 'utf8');
        const guards = uiTests
            ? [...checkUITestGuards(source), ...(rel === 'MacUIGuard.swift' ? checkMacUIGuardSource(source) : [])]
            : [];
        return [...checkSource(rel, source, options), ...guards]
            .map((p) => ({ file: rel, ...p }));
    });
}

/** The classes under `dir` (the UI-test folder) that must call MacUIGuard: [{ file, line, name }]. */
function uiTestClasses(dir = TEST_DIRS[1]) {
    return swiftFiles(dir).sort().flatMap((file) => uiTestClassBodies(stripCommentsAndStrings(fs.readFileSync(file, 'utf8')))
        .found.map(({ name, index }) => ({ file: path.relative(dir, file), line: index + 1, name })));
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
            const where = p.guard ? '(MacUIGuard: macOS UI tests run only in a VM)'
                : p.block
                ? 'outside an #if branch that excludes macOS or Platform/'
                : `outside a whole-file #if os(${p.os}) file or Platform/`;
            console.error(`iOSClient/${p.file}:${p.line}: ${p.what} ${where}`);
        }
        console.error(`\n${problems.length} platform rule violation(s): see iOSClient/CLAUDE.md, "iOS project" (the platform rules).`);
        process.exit(1);
    }
    console.log(tests ? `Apple platform rule: ok (${uiTestClasses().length} UI test classes call MacUIGuard)` : 'Apple platform rule: ok');
}

module.exports = {
    checkSource, checkApp, checkTests, checkDir, stripCommentsAndStrings, filePlatform, onMacOS, onPlatform,
    macOSExcludedLines, excludedLines, checkUITestGuards, checkMacUIGuardSource, uiTestClasses,
};
