#!/usr/bin/env node
/**
 * Keeps the Claude docs' references true. The docs are every tracked CLAUDE.md, every
 * docs/claude/*.md and the iOS docs (docs/ios-*.md). The rules:
 *
 * - path: a backticked repo path (`server/game/rules.js`, `State/Table/Shoulder.swift`,
 *   `contract/src`) and every name in a ``` directory tree (├── name) exists. A path resolves
 *   from the repo root, from the doc's folder, or as a path-segment suffix of a file git knows.
 *   URLs, absolute paths (/health), globs, placeholders (<n>) and `...` are not paths.
 * - pointer: in a table, a `doc.md`, Section pointer (cells split on `;`) names a doc that
 *   exists and a Section that is a heading of that doc. A label in quotes ("Play again") must
 *   also appear in the doc; a parenthesised tail may be left off the heading.
 * - coverage: every `## ` heading of docs/claude/{ios,mac}-*.md has a row in
 *   iOSClient/CLAUDE.md's "Where to read" table, and every `## ` heading of the server detail
 *   docs has a row in server/CLAUDE.md's.
 * - test-name / test-func / ui-flag: in the iOS and Mac docs, a backticked `XxxTests` names a
 *   Swift class or file, a `testXxx` prefixes a Swift test func, and a `-uiXxx` launch flag
 *   appears in iOSClient.
 * - type-name: in the iOS and Mac docs, a backticked `Type.member` names a type that the Swift
 *   code (comments and strings stripped) or the web / server JS still spells.
 * - history-heading: no doc heading says "next build" or "roadmap item" (docs say what is
 *   true today; plans go in docs/BACKLOG.md, history in PR bodies).
 *
 * Run: node scripts/check-doc-refs.js   (exit 1 on any problem; --list prints the rules)
 * Tests: server/__tests__/docRefs.test.js
 */
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { stripCommentsAndStrings } = require('./check-apple-platform');

const ROOT = path.join(__dirname, '..');
const WHERE = 'CLAUDE.md, "Where to read"';

const RULES = {
    path: {
        rule: 'A backticked repo path or a directory-tree entry in a Claude doc must name a file or folder that exists; fix the path or drop the reference.',
        doc: WHERE,
    },
    pointer: {
        rule: 'A `doc.md`, Section pointer in a table must name an existing doc and a heading of that doc; rename the pointer with the heading.',
        doc: WHERE,
    },
    coverage: {
        rule: 'Every `## ` section of a docs/claude detail file must have a row in its owner\'s "Where to read" table.',
        doc: 'iOSClient/CLAUDE.md and server/CLAUDE.md, "Where to read"',
    },
    'test-name': {
        rule: 'A backticked XCTest class name in an iOS or Mac doc must name a Swift class or file in iOSClient.',
        doc: 'docs/claude/ios-project.md (keep it current)',
    },
    'test-func': {
        rule: 'A backticked `testXxx` in an iOS or Mac doc must be the name (or a prefix of the name) of a Swift test func in iOSClient.',
        doc: 'docs/claude/ios-project.md (keep it current)',
    },
    'ui-flag': {
        rule: 'A backticked `-uiXxx` launch flag in an iOS or Mac doc must appear in iOSClient\'s Swift code.',
        doc: 'docs/claude/ios-project.md (keep it current)',
    },
    'type-name': {
        rule: 'A backticked `Type.member` in an iOS or Mac doc must name a type the code still uses (Swift outside comments and strings, or a web / server JS name); rename or drop the reference.',
        doc: 'docs/claude/ios-project.md (keep it current)',
    },
    'history-heading': {
        rule: 'Docs say what is true today: a heading must not plan a "next build" or a "roadmap item" (plans go in docs/BACKLOG.md, history in PR bodies).',
        doc: WHERE,
    },
};

/** Backticked tokens that look like paths but are not references to repo files. */
const NOT_PATHS = new Set([
    'gradle/actions/wrapper-validation',                    // a GitHub action
    'client/dist/index.html',                               // the Vite build's output
    'BABOnline.xcodeproj/project.xcworkspace',              // Xcode writes it; not committed
    'agreementA-D.test.js',                                 // agreementA.test.js to agreementD.test.js
    'probe-snapshot.json', 'workspace-state.json',          // files a harness writes at run time
    'client/assets/profileN.png',                           // profile1.png to profile82.png
]);
/** Backticked names that look like XCTest classes but are bundles or placeholders. */
const NOT_TEST_CLASSES = new Set(['BABOnlineTests', 'BABOnlineUITests', 'FooTests']);
/** Backticked words that start with `test` but are not test funcs. */
const NOT_TEST_FUNCS = new Set(['testUtils', 'testPlan', 'testPlans', 'testFlight', 'testMatch', 'testRegex', 'testPathIgnorePatterns', 'testEnvironment', 'testTimeout']);

/** Types a doc may name that the app's code never spells: library and system types. */
const OUTSIDE_TYPES = new Set(['SocketEngine', 'UIBarButtonItem', 'AFUITargetDetectionController']);
/** `Name.ext` tokens that are files, not `Type.member` (PrivacyInfo.xcprivacy). */
const FILE_MEMBERS = /^(xcprivacy|resolved|plist|entitlements|xctestplan|xcscheme|xcodeproj|xcassets|h|m|md|swift|json|js|png)$/;

/** Server detail docs whose `## ` sections server/CLAUDE.md's table lists one row each. */
const SERVER_COVERED = ['engine', 'bots', 'records', 'seats', 'lobbies', 'tournaments', 'gyb']
    .map((n) => `docs/claude/server-${n}.md`);

/** Extensions a doc may leave off a Swift or JS file, an asset catalog entry or a bundle. */
const STEM_EXTS = ['.swift', '.js', '.mjs', '.ts', '.kt', '.imageset', '.colorset', '.appiconset', '.xcassets'];
/** A bare file name (no `/`) is a reference only with one of these: source, docs, config, data. */
const BARE_EXT = /\.(js|mjs|cjs|ts|md|swift|sh|py|json|ya?ml|kt|kts|gradle|plist|xcstrings|xcscheme|xctestplan|entitlements|xcconfig|pbxproj)$/;
const PATH_EXT = /\.(js|mjs|cjs|ts|md|swift|sh|py|json|ya?ml|html|css|kt|kts|gradle|plist|xcstrings|xcscheme|xctestplan|entitlements|xcconfig|txt|pbxproj|png|webp|svg|wav|m4a|caf|lock)$/;

// ---------------------------------------------------------------- the file tree

/** The repo as git sees it (tracked plus untracked-not-ignored files that exist). */
function diskTree(root = ROOT) {
    const out = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard'], {
        cwd: root, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024,
    });
    const files = [...new Set(out.split('\0').filter(Boolean))]
        .filter((f) => fs.existsSync(path.join(root, f)));
    const cache = new Map();
    return {
        files,
        read(rel) {
            if (!cache.has(rel)) {
                let text = null;
                try { text = fs.readFileSync(path.join(root, rel), 'utf8'); } catch { /* missing */ }
                cache.set(rel, text);
            }
            return cache.get(rel);
        },
    };
}

/** `base` with `changes` applied: a string replaces or adds a file, null removes it. */
function overlayTree(base, changes) {
    const files = new Set(base.files);
    for (const [rel, text] of Object.entries(changes)) {
        if (text == null) files.delete(rel); else files.add(rel);
    }
    return {
        files: [...files],
        read: (rel) => (rel in changes ? changes[rel] : base.read(rel)),
    };
}

/** A tree made only of `files` ({path: text}). */
function memoryTree(files) {
    return { files: Object.keys(files), read: (rel) => (rel in files ? files[rel] : null) };
}

// ---------------------------------------------------------------- parsing

/** The docs checked: every CLAUDE.md, docs/claude/*.md and docs/ios-*.md. */
function docFiles(tree) {
    return tree.files.filter((f) => /(^|\/)CLAUDE\.md$/.test(f)
        || /^docs\/claude\/[^/]+\.md$/.test(f)
        || /^docs\/ios-[^/]+\.md$/.test(f)).sort();
}

/** Lines of `text`, each with its 1-based number and whether it sits in a ``` fence. */
function lines(text) {
    let fenced = false;
    return text.split('\n').map((raw, i) => {
        const fence = /^\s*```/.test(raw);
        const row = { n: i + 1, text: raw, fenced: fenced || fence, fence };
        if (fence) fenced = !fenced;
        return row;
    });
}

/** Backticked spans of a line outside fences: [{token, col}]. */
function backticks(line) {
    const out = [];
    const re = /(`+)([^`]+?)\1(?!`)/g;
    let m;
    while ((m = re.exec(line))) out.push(m[2].trim());
    return out;
}

/** Headings of `text`: [{level, title, n}]. */
function headings(text) {
    return lines(text).filter((l) => !l.fenced && /^#{1,6}\s/.test(l.text)).map((l) => {
        const m = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(l.text);
        return { level: m[1].length, title: m[2], n: l.n };
    });
}

/** The cells of a markdown table row (`\|` is an escaped pipe), or null for a non-row. */
function tableCells(line) {
    const t = line.trim();
    if (!t.startsWith('|')) return null;
    const cells = t.slice(1).replace(/\|\s*$/, '').split(/(?<!\\)\|/).map((c) => c.trim().replace(/\\\|/g, '|'));
    if (cells.every((c) => /^:?-{3,}:?$/.test(c))) return null;
    return cells;
}

// ---------------------------------------------------------------- path resolution

/**
 * A backticked token's path, or null when the token is not a path reference. A bare name (no
 * `/`) counts only with a source extension; a token with `/` and no file extension counts only
 * when its first segment is a folder name in the repo (so `botStatsBefore/After`,
 * `tricks.team1/team2` and `railway/iac` are words, `Mac/MacInputTests` is a path).
 */
function pathToken(raw, index) {
    let t = raw.trim().replace(/[.,;:]+$/, '');
    if (!t || /\s/.test(t)) return null;
    if (t.startsWith('/') || t.startsWith('~') || t.startsWith('-') || t.includes('://')) return null;
    if (/[<>*+{}[\]$=…|?#@!'"()\\,%]/.test(t) || t.includes('...')) return null;
    t = t.replace(/:\d+(-\d+)?$/, '').replace(/^\.\//, '').replace(/\/+$/, '');   // file.js:42, ./x, dir/
    if (NOT_PATHS.has(t)) return null;
    if (!t.includes('/')) {
        if (t.startsWith('.')) return null;          // `.swift`, `.decodes.json`: a suffix, not a file
        return BARE_EXT.test(t) ? t : null;
    }
    if (!/^[\w.@-]+(\/[\w.@-]+)*$/.test(t)) return null;
    if (PATH_EXT.test(t)) return t;
    const first = t.split('/')[0];
    return first.startsWith('.') || index.dirNames.has(first) ? t : null;
}

/** Ways a doc names a file: as is, without the extension, or as `File.member`. */
function spellings(p) {
    const out = [p];
    const slash = p.lastIndexOf('/');
    const last = p.slice(slash + 1);
    const dot = last.indexOf('.');
    const stems = [p];
    if (dot > 0 && !PATH_EXT.test(p)) stems.push(p.slice(0, slash + 1 + dot));   // restoreGame.adoptGame
    for (const stem of stems) {
        for (const ext of STEM_EXTS) out.push(stem + ext);
    }
    return out;
}

/** An index of `files` for suffix and folder lookups. */
function pathIndex(files) {
    const exact = new Set(files);
    const dirs = new Set();
    for (const f of files) {
        const parts = f.split('/');
        for (let i = 1; i < parts.length; i++) dirs.add(parts.slice(0, i).join('/'));
    }
    const dirNames = new Set([...dirs].map((d) => d.slice(d.lastIndexOf('/') + 1)));
    const all = [...exact, ...dirs];
    const memo = new Map();
    const one = (p, fromDir) => {
        const local = path.posix.normalize(path.posix.join(fromDir || '.', p));
        if (exact.has(p) || dirs.has(p) || exact.has(local) || dirs.has(local)) return true;
        if (p.startsWith('../')) return false;
        if (!memo.has(p)) memo.set(p, all.some((f) => f.endsWith(`/${p}`)));
        return memo.get(p);
    };
    return {
        dirNames,
        /** True when `p` is a file or folder from the root or `fromDir`, or a segment suffix of one. */
        has: (p, fromDir) => spellings(p).some((s) => one(s, fromDir)),
    };
}

// ---------------------------------------------------------------- the checks

function problem(id, file, line, found) {
    return { id, file, line, found };
}

function checkPaths(tree, docs, index) {
    const out = [];
    for (const doc of docs) {
        const text = tree.read(doc);
        const dir = path.posix.dirname(doc);
        const stack = [];
        for (const l of lines(text)) {
            if (l.fenced) {
                // A directory tree: "│   ├── name   # comment", nested 4 columns a level.
                const m = /^([│\s]*)[├└]──\s+(\S+)/.exec(l.text);
                if (m) {
                    const depth = Math.floor([...m[1]].length / 4);
                    stack.length = depth;
                    const name = m[2].replace(/\/+$/, '');
                    stack[depth] = name;
                    const p = stack.join('/');
                    if (!index.has(p, '.')) out.push(problem('path', doc, l.n, `the directory tree names ${p}, which does not exist`));
                } else if (/^\S+\/\s*$/.test(l.text.trim()) && !/[├└]/.test(l.text)) {
                    stack.length = 0;  // the tree's root line (bab-online/)
                }
                continue;
            }
            for (const tok of backticks(l.text)) {
                const p = pathToken(tok, index);
                if (p && !index.has(p, dir)) out.push(problem('path', doc, l.n, `\`${tok}\` is not a file or folder in the repo`));
            }
        }
    }
    return out;
}

/** Normalizes a heading or label for comparison: case, curly quotes, trailing colon. */
function norm(s) {
    return s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/`/g, '').replace(/\s+/g, ' ').replace(/[:.]$/, '').trim().toLowerCase();
}

function escapeRe(s) {
    return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/** True when `text` has a heading named `label`, or a bullet that starts with it as a label. */
function hasSection(label, text) {
    const want = norm(label);
    const titles = headings(text).map((h) => norm(h.title));
    // A heading may carry a parenthesised or colon tail the pointer leaves off.
    if (titles.some((t) => t === want || t.startsWith(`${want} (`) || t.startsWith(`${want}:`))) return true;
    // A bullet label: "- Label (", "- Label:", "- **Label**", "- Label, web (".
    const bullet = new RegExp(`^\\s*[-*]\\s+(?:\\*\\*)?${escapeRe(want)}(?:\\*\\*)?(?:\\s*[(:]|\\s*$|\\s+[—-]\\s)`, 'i');
    return lines(text).some((l) => !l.fenced && bullet.test(norm(l.text)));
}

/** Why `label` does not name a section of `text`, or null when it does. */
function labelMiss(label, text) {
    if (hasSection(label, text)) return null;
    const head = label.split(/\s*[("“]/)[0].trim();
    if (!head) return `"${label}" has no section name`;
    if (!hasSection(head, text)) return `"${head}" is not a heading or bullet label`;
    const quoted = [...label.matchAll(/"([^"]+)"|“([^”]+)”/g)].map((m) => m[1] || m[2]);
    const lower = text.toLowerCase();
    const missing = quoted.filter((q) => !lower.includes(q.toLowerCase()));
    if (missing.length) return `"${missing[0]}" does not appear in it`;
    return null;
}

/** The doc a pointer names (from the root, the pointing doc's folder, or a unique suffix). */
function pointerTarget(tree, doc, ref) {
    const dir = path.posix.dirname(doc);
    return [ref, path.posix.normalize(path.posix.join(dir, ref))].find((p) => tree.files.includes(p))
        || tree.files.find((f) => f.endsWith(`/${ref}`));
}

function checkPointers(tree, docs, index) {
    const out = [];
    for (const doc of docs) {
        const dir = path.posix.dirname(doc);
        for (const l of lines(tree.read(doc))) {
            if (l.fenced) continue;
            const cells = tableCells(l.text);
            const pointers = [];
            if (cells) {
                // A table cell: `doc.md`, Section; `other.md`, Section
                for (const cell of cells) {
                    for (const seg of cell.split(';').map((s) => s.trim())) {
                        const m = /^`([^`\s]+\.md)`(?:,\s*(.+))?$/.exec(seg);
                        if (m) pointers.push([m[1], m[2]]);
                    }
                }
            } else {
                // Prose: `doc.md` "Section" (or `doc.md`, "Section").
                for (const m of l.text.matchAll(/`([^`\s]+\.md)`,?\s+"([^"]+)"/g)) pointers.push([m[1], m[2]]);
            }
            for (const [ref, label] of pointers) {
                const target = pointerTarget(tree, doc, ref);
                if (!target) {
                    if (!index.has(ref, dir)) out.push(problem('pointer', doc, l.n, `\`${ref}\` does not exist`));
                    continue;
                }
                if (!label) continue;
                const miss = labelMiss(label, tree.read(target));
                if (miss) out.push(problem('pointer', doc, l.n, `\`${ref}\`, ${label}: ${miss} in ${target}`));
            }
        }
    }
    return out;
}

/** The rows of `owner`'s "Where to read" table as `${doc}\0${normalized section}`. */
function tableRows(text) {
    const rows = new Set();
    let inTable = false;
    for (const l of lines(text)) {
        if (l.fenced) continue;
        if (/^#{1,6}\s/.test(l.text)) { inTable = /^##\s+Where to read\s*$/.test(l.text); continue; }
        if (!inTable) continue;
        const cells = tableCells(l.text);
        if (!cells) continue;
        for (const cell of cells) {
            for (const seg of cell.split(';')) {
                const m = /^`([^`\s]+\.md)`,\s*(.+)$/.exec(seg.trim());
                if (m) rows.add(`${m[1]}\0${norm(m[2])}`);
            }
        }
    }
    return rows;
}

function checkCoverage(tree) {
    const out = [];
    const owners = [
        ['iOSClient/CLAUDE.md', tree.files.filter((f) => /^docs\/claude\/(ios|mac)-[^/]+\.md$/.test(f)).sort()],
        ['server/CLAUDE.md', SERVER_COVERED.filter((f) => tree.files.includes(f))],
    ];
    for (const [owner, covered] of owners) {
        const text = tree.read(owner);
        if (text == null) continue;
        const rows = tableRows(text);
        for (const doc of covered) {
            for (const h of headings(tree.read(doc)).filter((x) => x.level === 2)) {
                if (!rows.has(`${doc}\0${norm(h.title)}`)) {
                    out.push(problem('coverage', doc, h.n, `"## ${h.title}" has no \`${doc}\`, ${h.title} row in ${owner}'s "Where to read" table`));
                }
            }
        }
    }
    return out;
}

/** What iOSClient's Swift declares: class/struct names, file stems, test funcs, all text. */
function swiftFacts(tree) {
    const swift = tree.files.filter((f) => f.startsWith('iOSClient/') && f.endsWith('.swift'));
    const types = new Set();
    const funcs = [];
    const texts = [];
    const used = new Set();   // UpperCamel names the code spells (Swift outside comments and strings)
    for (const f of swift) {
        types.add(path.posix.basename(f, '.swift'));
        const text = tree.read(f) || '';
        texts.push(text);
        for (const m of text.matchAll(/\b(?:class|struct|enum|extension|actor)\s+([A-Za-z_]\w*)/g)) types.add(m[1]);
        for (const m of text.matchAll(/\bfunc\s+(test\w*)/g)) funcs.push(m[1]);
        for (const m of stripCommentsAndStrings(text).matchAll(/\b[A-Z]\w*/g)) used.add(m[0]);
    }
    // Web and server counterparts an iOS doc names (`ScoreModal.formatFaultMessages`).
    for (const f of tree.files.filter((x) => /^(client\/src|server|contract)\/.*\.(js|mjs)$/.test(x) && !/(__tests__\/|\.test\.m?js$)/.test(x))) {
        used.add(path.posix.basename(f).replace(/\.\w+$/, ''));
        for (const m of (tree.read(f) || '').matchAll(/\b[A-Z]\w*/g)) used.add(m[0]);
    }
    // Test plans and schemes name test classes too.
    for (const f of tree.files.filter((x) => x.startsWith('iOSClient/') && /\.(xctestplan|xcscheme)$/.test(x))) {
        texts.push(tree.read(f) || '');
    }
    return { types, funcs, used, all: texts.join('\n') };
}

function checkIosNames(tree, docs) {
    const out = [];
    const iosDocs = docs.filter((d) => /^docs\/(claude\/)?(ios|mac)-[^/]+\.md$/.test(d) || d === 'iOSClient/CLAUDE.md');
    if (!iosDocs.length) return out;
    const facts = swiftFacts(tree);
    for (const doc of iosDocs) {
        for (const l of lines(tree.read(doc))) {
            if (l.fenced) continue;
            for (const tok of backticks(l.text)) {
                for (const m of tok.matchAll(/(?<![\w.-])([A-Z]\w*(?:UI)?Tests)\b/g)) {
                    const name = m[1];
                    if (!NOT_TEST_CLASSES.has(name) && !facts.types.has(name)) {
                        out.push(problem('test-name', doc, l.n, `\`${name}\` is not a Swift class or file in iOSClient`));
                    }
                }
                for (const m of tok.matchAll(/(?<![\w.-])(test[A-Z_]\w*)/g)) {
                    const name = m[1];
                    if (!NOT_TEST_FUNCS.has(name) && !facts.funcs.some((f) => f.startsWith(name))) {
                        out.push(problem('test-func', doc, l.n, `\`${name}\` is not a Swift test func (or the start of one) in iOSClient`));
                    }
                }
                const tm = /^([A-Z][A-Za-z0-9]*)\.([a-z]\w*)(?:\(.*\))?$/.exec(tok);
                if (tm && !FILE_MEMBERS.test(tm[2]) && !OUTSIDE_TYPES.has(tm[1]) && !facts.used.has(tm[1])) {
                    out.push(problem('type-name', doc, l.n, `\`${tok}\`: no code in the repo uses the type ${tm[1]}`));
                }
                for (const m of tok.matchAll(/(?<![\w-])(-ui[A-Z]\w*)/g)) {
                    const flag = m[1];
                    if (!facts.all.includes(flag) && !facts.all.includes(`"${flag.slice(1)}`)) {
                        out.push(problem('ui-flag', doc, l.n, `the launch flag \`${flag}\` appears nowhere in iOSClient`));
                    }
                }
            }
        }
    }
    return out;
}

function checkHistoryHeadings(tree, docs) {
    const out = [];
    for (const doc of docs) {
        for (const h of headings(tree.read(doc))) {
            if (/next build|roadmap item/i.test(h.title)) {
                out.push(problem('history-heading', doc, h.n, `the heading "${h.title}" plans a build or a roadmap item`));
            }
        }
    }
    return out;
}

/** Every problem in `tree`, sorted by file and line. */
function runChecks(tree = diskTree()) {
    const docs = docFiles(tree);
    const index = pathIndex(tree.files);
    const found = [
        ...checkPaths(tree, docs, index),
        ...checkPointers(tree, docs, index),
        ...checkCoverage(tree),
        ...checkIosNames(tree, docs),
        ...checkHistoryHeadings(tree, docs),
    ];
    // A pointer to a missing doc is reported once, as a pointer.
    const pointed = new Set(found.filter((p) => p.id === 'pointer').map((p) => `${p.file}:${p.line}:${p.found.split(' ')[0]}`));
    return found
        .filter((p) => p.id !== 'path' || !pointed.has(`${p.file}:${p.line}:${p.found.split(' ')[0]}`))
        .sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
}

function formatProblem(p) {
    const r = RULES[p.id];
    return `${p.file}:${p.line}: [${p.id}] ${p.found}. ${r.rule} (${r.doc})`;
}

module.exports = { RULES, runChecks, formatProblem, diskTree, overlayTree, memoryTree, pathToken, docFiles };

if (require.main === module) {
    if (process.argv.includes('--list')) {
        for (const [id, r] of Object.entries(RULES)) console.log(`${id}: ${r.rule} (${r.doc})`);
        process.exit(0);
    }
    const found = runChecks();
    for (const p of found) console.log(formatProblem(p));
    console.log(found.length ? `\n${found.length} doc reference problem(s).` : 'ok   doc references: every path, pointer and section resolves');
    process.exit(found.length ? 1 : 0);
}
