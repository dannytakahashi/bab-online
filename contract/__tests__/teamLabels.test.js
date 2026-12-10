/**
 * Teams are always labelled by their players' names ("ann & cat"), never by
 * number or side: no "Team 1" / "Team 2" / "T1" / "Your Team" / "Opponents"
 * in any text a client shows (owner rule; iOSClient/CLAUDE.md,
 * docs/claude/web-client.md, docs/claude/web-table.md,
 * docs/claude/ios-table.md). The per-view tests check their own screens; this
 * one reads every string literal of the shipped code, so a new screen is
 * covered too: the web client (client/src, not tests), the server (whose
 * texts reach every client), the iOS / Mac app and the Android app.
 *
 * Only the text inside string literals is read (comments may say "Team 1":
 * they describe seats 1 & 3). The one allowed form is the seat pips' trick
 * count "Team <won> of <need>", built by interpolation.
 */

const fs = require('fs');
const path = require('path');
const babel = require('@babel/parser');

const ROOT = path.join(__dirname, '..', '..');
const RULE = 'teams are labelled by their players\' names, never "Team 1/2", "T1/T2", "Your Team" or "Opponents" ' +
    '(owner rule: iOSClient/CLAUDE.md, docs/claude/web-client.md, docs/claude/web-table.md, docs/claude/ios-table.md); ' +
    'only the seat pips\' trick count "Team <won> of <need>" may say Team';

/** Stands for an interpolation (`${x}`, `\(x)`, `$x`) in a literal's text. */
const HOLE = '\u0001';
const BANNED = /\b(?:Team [0-9]|Your [Tt]eam|Opponents|T[12])\b/;
// "Team " then an interpolation: allowed only as the pips' "Team <won> of ..."
const TEAM_HOLE = new RegExp(`\\bTeam ${HOLE}(?! of )`);

/** The labels a literal's text breaks the rule with (none: []). */
function badLabels(text) {
    const out = [];
    const m = BANNED.exec(text);
    if (m) out.push(m[0]);
    if (TEAM_HOLE.test(text)) out.push('Team <n>');
    return out;
}

const lineStarts = (src) => {
    const starts = [0];
    for (let i = 0; i < src.length; i += 1) if (src[i] === '\n') starts.push(i + 1);
    return starts;
};
const lineOf = (starts, offset) => {
    let lo = 0;
    let hi = starts.length - 1;
    while (lo < hi) {
        const mid = (lo + hi + 1) >> 1;
        if (starts[mid] <= offset) lo = mid; else hi = mid - 1;
    }
    return lo + 1;
};

/** JavaScript: every string, template and JSX text, by the real parser (comments are never literals). */
function jsLiterals(src) {
    const ast = babel.parse(src, {
        sourceType: 'unambiguous', allowReturnOutsideFunction: true, allowAwaitOutsideFunction: true, errorRecovery: true, plugins: ['jsx'],
    });
    const out = [];
    const SKIP = new Set(['loc', 'start', 'end', 'extra', 'comments', 'leadingComments', 'trailingComments', 'innerComments', 'tokens', 'errors']);
    const walk = (n) => {
        if (!n || typeof n !== 'object') return;
        if (Array.isArray(n)) { n.forEach(walk); return; }
        if (n.type === 'StringLiteral' || n.type === 'DirectiveLiteral' || n.type === 'JSXText') out.push({ line: n.loc.start.line, text: n.value });
        if (n.type === 'TemplateLiteral') out.push({ line: n.loc.start.line, text: n.quasis.map((q) => q.value.cooked ?? q.value.raw).join(HOLE) });
        for (const [k, v] of Object.entries(n)) if (!SKIP.has(k)) walk(v);
    };
    walk(ast.program);
    return out;
}

/**
 * Swift or Kotlin: the string literals, comments (nested block comments
 * too) skipped, interpolations as HOLE (their own literals listed too).
 * Swift: "…", """…""", #"…"# raw strings, \( ) and \#( ). Kotlin: "…",
 * """…""", ${ } and $name, 'c' char literals.
 */
function cLikeLiterals(src, lang) {
    const swift = lang === 'swift';
    const starts = lineStarts(src);
    const out = [];
    const n = src.length;
    let i = 0;
    // contexts: {code: true, closer: ')' | '}' | null, depth} or {str: true, triple, hashes, buf, at}
    const stack = [{ code: true, closer: null, depth: 0 }];
    const finish = (s) => out.push({ line: lineOf(starts, s.at), text: s.buf });
    while (i < n) {
        const top = stack[stack.length - 1];
        const c = src[i];
        if (top.code) {
            if (src.startsWith('//', i)) { while (i < n && src[i] !== '\n') i += 1; continue; }
            if (src.startsWith('/*', i)) {
                let depth = 1;
                i += 2;
                while (i < n && depth) {
                    if (src.startsWith('/*', i)) { depth += 1; i += 2; } else if (src.startsWith('*/', i)) { depth -= 1; i += 2; } else i += 1;
                }
                continue;
            }
            if (!swift && c === "'") { // a char literal
                let j = i + 1;
                if (src[j] === '\\') j += 2;
                while (j < n && src[j] !== "'" && src[j] !== '\n') j += 1;
                i = j + 1;
                continue;
            }
            let h = 0;
            if (swift) while (src[i + h] === '#') h += 1;
            if (src.startsWith('"""', i + h)) { stack.push({ str: true, triple: true, hashes: h, buf: '', at: i }); i += h + 3; continue; }
            if (src[i + h] === '"') { stack.push({ str: true, triple: false, hashes: h, buf: '', at: i }); i += h + 1; continue; }
            if (h) { i += h; continue; }
            if (top.closer) {
                const opener = top.closer === ')' ? '(' : '{';
                if (c === opener) top.depth += 1;
                else if (c === top.closer) {
                    if (top.depth === 0) { stack.pop(); i += 1; continue; }
                    top.depth -= 1;
                }
            }
            i += 1;
            continue;
        }
        // inside a string literal
        const hashes = '#'.repeat(top.hashes);
        const closer = (top.triple ? '"""' : '"') + hashes;
        if (src.startsWith(closer, i)) { finish(stack.pop()); i += closer.length; continue; }
        if (!top.triple && c === '\n') { finish(stack.pop()); i += 1; continue; } // unterminated: never run on
        if (swift && src.startsWith(`\\${hashes}`, i)) {
            const j = i + 1 + top.hashes;
            if (src[j] === '(') { top.buf += HOLE; stack.push({ code: true, closer: ')', depth: 0 }); i = j + 1; continue; }
            top.buf += src[j] === 'n' ? '\n' : (src[j] || '');
            i = j + 1;
            continue;
        }
        if (!swift && !top.triple && c === '\\') { top.buf += src[i + 1] === 'n' ? '\n' : (src[i + 1] || ''); i += 2; continue; }
        if (!swift && c === '$') {
            if (src[i + 1] === '{') { top.buf += HOLE; stack.push({ code: true, closer: '}', depth: 0 }); i += 2; continue; }
            const id = /^[A-Za-z_][A-Za-z0-9_]*/.exec(src.slice(i + 1, i + 80));
            if (id) { top.buf += HOLE; i += 1 + id[0].length; continue; }
        }
        top.buf += c;
        i += 1;
    }
    return out;
}

/** Android resources and Apple .strings: the text between tags, comments skipped. */
function xmlTexts(src) {
    const starts = lineStarts(src);
    const out = [];
    const re = /<!--[\s\S]*?-->|<string[^>]*>([\s\S]*?)<\/string>|<item[^>]*>([\s\S]*?)<\/item>/g;
    for (const m of src.matchAll(re)) {
        const text = m[1] ?? m[2];
        if (text !== undefined) out.push({ line: lineOf(starts, m.index), text: text.replace(/%\d*\$?[sd]/g, HOLE) });
    }
    return out;
}
function stringsFileTexts(src) {
    return cLikeLiterals(src, 'swift');
}
function xcstringsTexts(src) {
    const out = [];
    const walk = (v) => {
        if (typeof v === 'string') out.push({ line: 1, text: v.replace(/%(?:\d+\$)?(?:lld|ld|d|@)/g, HOLE) });
        else if (v && typeof v === 'object') Object.entries(v).forEach(([k, x]) => { out.push({ line: 1, text: k }); walk(x); });
    };
    walk(JSON.parse(src));
    return out;
}

function literalsOf(file, src) {
    if (file.endsWith('.js') || file.endsWith('.mjs')) return jsLiterals(src);
    if (file.endsWith('.swift')) return cLikeLiterals(src, 'swift');
    if (file.endsWith('.kt')) return cLikeLiterals(src, 'kotlin');
    if (file.endsWith('.xml')) return xmlTexts(src);
    if (file.endsWith('.strings')) return stringsFileTexts(src);
    if (file.endsWith('.xcstrings')) return xcstringsTexts(src);
    return [];
}

/** Problems in one file's text, each `file:line: "…" …`. */
function problemsIn(file, src) {
    const out = [];
    for (const { line, text } of literalsOf(file, src)) {
        const bad = badLabels(text);
        if (bad.length) out.push(`${file}:${line}: the text ${JSON.stringify(text.replace(new RegExp(HOLE, 'g'), '…').slice(0, 80))} says ${bad.map((b) => `"${b}"`).join(', ')}: ${RULE}`);
    }
    return out;
}

/** The shipped sources of each tree, repo-relative. */
const TREES = [
    { dir: 'client/src', ext: /\.(m?js)$/, skip: /(\.test\.js$|\/testing\/|\/__tests__\/)/ },
    { dir: 'server', ext: /\.js$/, skip: /(\.test\.js$|\/__tests__\/|\/testUtils\/|\/node_modules\/)/ },
    { dir: 'iOSClient/BABOnline', ext: /\.(swift|strings|xcstrings)$/, skip: null },
    { dir: 'androidClient/app/src/main', ext: /\.(kt|xml)$/, skip: null },
];
function filesOf(tree) {
    const out = [];
    const walk = (rel) => {
        for (const e of fs.readdirSync(path.join(ROOT, rel), { withFileTypes: true })) {
            const r = `${rel}/${e.name}`;
            if (e.isDirectory()) { if (e.name !== 'node_modules' && e.name !== 'build') walk(r); } else if (tree.ext.test(r) && !(tree.skip && tree.skip.test(r))) out.push(r);
        }
    };
    walk(tree.dir);
    return out;
}

test.each(TREES.map((t) => [t.dir, t]))('no string in %s labels a team by number or side (players\' names only)', (_, tree) => {
    const files = filesOf(tree);
    expect(files.length).toBeGreaterThan(10);
    const out = files.flatMap((f) => problemsIn(f, fs.readFileSync(path.join(ROOT, f), 'utf8')));
    if (out.length) throw new Error(out.join('\n'));
});

describe('fault injection: what the scan reads and what it flags', () => {
    test('JS: strings, templates and JSX text are read; comments and identifiers are not; the pips\' "Team ${n} of" passes', () => {
        const src = [
            '// Team 1 = positions 1 & 3',
            'const areOpponents = true; /* "Your Team" */',
            'const pip = `Team ${won} of ${need}`;',
            'const a = "Opponents";',
            "const b = `Team ${n}`;",
            "const c = 'T1: B';",
            'const d = <p>Your team</p>;',
            "const e = 'Team 2 wins';",
            "const ok = 'team1'; const ok2 = 'T10';",
        ].join('\n');
        expect(problemsIn('x.js', src).map((p) => p.split(': the text')[0])).toEqual(['x.js:4', 'x.js:5', 'x.js:6', 'x.js:7', 'x.js:8']);
        expect(problemsIn('x.js', 'const a = "Opponents";')[0]).toMatch(/^x\.js:1: the text "Opponents" says "Opponents": teams are labelled by their players' names.*iOSClient\/CLAUDE\.md/);
    });

    test('Swift: literals, raw and multi-line strings, nested interpolations; doc comments are skipped', () => {
        const src = [
            '/// never "Team 1" (owner)',
            '/* outer /* nested "Your Team" */ still a comment */',
            'let pips = "Team \\(won) of \\(need), bore"',
            'let bad = "Team \\(n)"',
            'let raw = #"Opponents"#',
            'let nested = "\\(flag ? "T2" : "ann & cat")"',
            'let multi = """',
            '  Your Team',
            '  """',
            'let fine = "ann & cat"; let areOpponents = true',
        ].join('\n');
        expect(problemsIn('A.swift', src).map((p) => p.split(': the text')[0]).sort()).toEqual(['A.swift:4', 'A.swift:5', 'A.swift:6', 'A.swift:7']);
    });

    test('Kotlin: templates and char literals; comments are skipped', () => {
        const src = [
            '// Opponents\' row on top',
            "val q = '\"'",
            'val ok = "Team ${won} of $need"',
            'val bad = "Team $n"',
            'val bad2 = "${if (a) "Opponents" else "x"}"',
        ].join('\n');
        expect(problemsIn('A.kt', src).map((p) => p.split(': the text')[0]).sort()).toEqual(['A.kt:4', 'A.kt:5']);
    });

    test('Android strings.xml: the strings are read, comments are not', () => {
        const src = '<resources>\n<!-- Team 1 -->\n<string name="a">ann &amp; cat</string>\n<string name="b">Your Team</string>\n</resources>';
        expect(problemsIn('strings.xml', src).map((p) => p.split(': the text')[0])).toEqual(['strings.xml:4']);
    });
});
