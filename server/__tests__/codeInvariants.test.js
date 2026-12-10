/**
 * Code invariants checked from source, so the docs need not repeat them as
 * rules. Each failure names the file:line, the rule in one sentence and the
 * doc that explains why. Server code means server/**\/*.js outside __tests__
 * and server/testUtils; comments are blanked before matching (@babel/parser),
 * so prose mentions never count, while string literals do.
 *
 * Every rule also runs on small fixtures: a breaking snippet must fail it and
 * the allowed form must pass, so a loosened pattern shows up here.
 *
 * Secret-shaped strings (the last describe): the repo is public and GitHub
 * secret scanning flags any URI with a password or a key-shaped token, real or
 * not. Build such test values from parts at runtime, on a reserved host
 * (`example.invalid`), and keep comments free of them.
 */

'use strict';

const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { parse } = require('@babel/parser');

const ROOT = path.join(__dirname, '..', '..');
const SERVER = path.join(ROOT, 'server');
const rel = (abs) => path.relative(ROOT, abs).split(path.sep).join('/');
const read = (file) => fs.readFileSync(path.join(ROOT, file), 'utf8');

function walk(dir, out = []) {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
        if (e.name === 'node_modules' || e.name.startsWith('.')) continue;
        const p = path.join(dir, e.name);
        if (e.isDirectory()) walk(p, out);
        else if (e.name.endsWith('.js')) out.push(rel(p));
    }
    return out;
}

const isTestFile = (file) => file.includes('/__tests__/') || file.startsWith('server/testUtils/');

/** The source with every comment blanked to spaces (newlines kept, so offsets and lines hold). */
function stripComments(src, file = '<fixture>') {
    let ast;
    try {
        ast = parse(src, {
            sourceType: 'unambiguous',
            errorRecovery: true,
            allowReturnOutsideFunction: true,
            allowAwaitOutsideFunction: true,
            allowHashBang: true
        });
    } catch (err) {
        throw new Error(`${file}: cannot parse for the invariant scan: ${err.message}`);
    }
    const chars = src.split('');
    for (const c of ast.comments) {
        for (let i = c.start; i < c.end; i++) if (chars[i] !== '\n') chars[i] = ' ';
    }
    return chars.join('');
}

const lineNo = (code, index) => code.slice(0, index).split('\n').length;
function lineAt(code, index) {
    const start = code.lastIndexOf('\n', index - 1) + 1;
    const end = code.indexOf('\n', index);
    return code.slice(start, end === -1 ? code.length : end);
}

const SIMS = (file) => file.startsWith('server/game/assist/sim/') || file.startsWith('server/game/bot/sim/');

/**
 * Each rule: a global `pattern` over the comment-free source of the files in
 * `set` ('server' or 'tests') that pass `scope`; a match is a violation unless
 * its file is in `allow` or `ok(code, index)` accepts it.
 */
const RULES = [
    {
        id: 'single calculateScore',
        pattern: /\bfunction\s*\*?\s*calculateScore\b|\bcalculateScore\s*=(?!=)/g,
        allow: ['server/game/rules.js'],
        rule: 'calculateScore is defined once, in server/game/rules.js; import it instead of writing a copy',
        doc: 'CLAUDE.md, Cross-client rules',
        bad: [['server/game/x.js', 'const a = 1;\nconst calculateScore = (b, t) => b * t;\n', 2]],
        good: [['server/game/x.js', "const { calculateScore } = require('./rules');\n// function calculateScore() in a comment\nif (calculateScore == null) {}\n"]]
    },
    {
        id: 'single HAND_PROGRESSION',
        pattern: /\[\s*12\s*,\s*10\s*,\s*8\s*,\s*6\s*,\s*4\s*,\s*2\s*,\s*1\s*,\s*3\b|\bHAND_PROGRESSION\s*=(?!=)/g,
        allow: ['server/game/rules.js', 'server/game/bot/sim/legacyStrategy.js'],
        rule: 'the hand order (HAND_PROGRESSION / nextHandSize) is defined once, in server/game/rules.js (bot/sim/legacyStrategy.js is a frozen snapshot); import it',
        doc: 'CLAUDE.md, Cross-client rules',
        bad: [
            ['server/game/x.js', 'const sizes = [\n  12, 10, 8, 6, 4, 2, 1, 3, 5, 7, 9, 11, 13];\n', 1],
            ['server/socket/y.js', 'let HAND_PROGRESSION = other;\n', 1]
        ],
        good: [['server/game/x.js', "const { HAND_PROGRESSION } = require('./rules');\nconst HAND_SEQUENCE = HAND_PROGRESSION;\nconst s = '[12, 10, 8]';\n"]]
    },
    {
        id: 'single STOCK_AVATAR_COUNT',
        pattern: /\bSTOCK_AVATAR_COUNT\s*=(?!=)/g,
        allow: ['server/avatar/stockAvatars.js'],
        rule: 'the stock avatar count is STOCK_AVATAR_COUNT in server/avatar/stockAvatars.js; import it',
        doc: 'CLAUDE.md, Cross-client rules; docs/avatars.md',
        bad: [['server/socket/x.js', 'const STOCK_AVATAR_COUNT = 83;\n', 1]],
        good: [['server/socket/x.js', "const { STOCK_AVATAR_COUNT } = require('../avatar/stockAvatars');\n"]]
    },
    {
        id: 'no bare avatar count',
        pattern: /\b82\b/g,
        allow: ['server/avatar/stockAvatars.js'],
        ok: (code, i) => !/avatar|profilePic/i.test(lineAt(code, i)),
        rule: 'the stock avatar count is STOCK_AVATAR_COUNT (server/avatar/stockAvatars.js), never a bare 82 beside avatar or profilePic code',
        doc: 'CLAUDE.md, Cross-client rules; docs/avatars.md',
        bad: [['server/socket/x.js', 'if (profilePic > 82) return;\n', 1]],
        good: [['server/avatar/image.js', 'const WEBP_OPTS = { quality: 82 };\n// profilePic 1-82\n']]
    },
    {
        id: 'guarded transition',
        pattern: /\.transition\(/g,
        scope: (f) => !SIMS(f),
        ok: (code, i) => /\bif\s*\(\s*!\s*[\w$.]+$/.test(code.slice(code.lastIndexOf('\n', i - 1) + 1, i)),
        rule: 'game.stage changes only as `if (!game.transition(F, T)) return;`: a refused transition must stop the caller (the offline sims under game/assist/sim and game/bot/sim are exempt)',
        doc: 'server/CLAUDE.md and docs/claude/server-engine.md, Game phase FSM',
        bad: [
            ['server/socket/x.js', 'function f(game) {\n    game.transition(Phase.BIDDING, Phase.PLAYING);\n}\n', 2],
            ['server/socket/y.js', 'const ok = game.transition(a, b);\n', 1]
        ],
        good: [
            ['server/socket/x.js', 'if (!game.transition(Phase.BIDDING, Phase.PLAYING)) return;\n    if (!this.game.transition(a, b)) return false;\n'],
            ['server/game/assist/sim/table.js', 'game.transition(Phase.CREATED, Phase.DRAWING);\n']
        ]
    },
    {
        id: 'abort through gameLifecycle',
        pattern: /\b(?!gameLifecycle\.)[\w$]+\.abortGame\(/g,
        allow: ['server/socket/gameLifecycle.js'],
        rule: 'a live game is aborted only through gameLifecycle.abortGame(io, game, reason); only that function calls gameManager.abortGame',
        doc: 'server/CLAUDE.md, Game phase FSM',
        bad: [['server/socket/x.js', 'gameManager.abortGame(gameId, io);\n', 1]],
        good: [['server/socket/x.js', "const { abortGame } = require('./gameLifecycle');\nabortGame(io, game, 'r');\ngameLifecycle.abortGame(io, game, 'r');\nrequire('./gameLifecycle').abortGame(io, game, 'r');\n"]]
    },
    {
        id: 'ABORTED only through abort paths',
        pattern: /\.terminate\([^;]*?\bPhase\.ABORTED\b/g,
        allow: ['server/socket/gameLifecycle.js', 'server/game/GameManager.js'],
        rule: 'only gameLifecycle.abortGame (and GameManager\'s own end/abort internals) terminate a game to Phase.ABORTED',
        doc: 'server/CLAUDE.md, Game phase FSM',
        bad: [['server/socket/x.js', "game.terminate(io,\n    Phase.ABORTED, 'abortGame');\n", 1]],
        good: [['server/socket/x.js', "game.terminate(io, Phase.ENDED, 'gameEnd');\n"]]
    },
    {
        id: 'draw through beginDraw',
        pattern: /\b(?:t|tryT)ransition\(\s*Phase\.CREATED\s*,\s*Phase\.DRAWING\b/g,
        scope: (f) => !SIMS(f),
        allow: ['server/socket/gameLifecycle.js'],
        rule: 'the draw starts only through gameLifecycle.beginDraw (the one CREATED -> DRAWING transition)',
        doc: 'server/CLAUDE.md, Game phase FSM',
        bad: [['server/socket/x.js', 'if (!game.tryTransition(Phase.CREATED, Phase.DRAWING)) return;\n', 1]],
        good: [['server/socket/x.js', "const { beginDraw } = require('./gameLifecycle');\nbeginDraw(io, game);\n"]]
    },
    {
        id: 'restoreFrom only from hydrate',
        pattern: /\.restoreFrom\(/g,
        allow: ['server/game/persist/gameCodec.js'],
        rule: 'GameState.restoreFrom is called only by persist/gameCodec.js hydrate, on a fresh GameState',
        doc: 'server/CLAUDE.md, Game phase FSM',
        bad: [['server/socket/x.js', 'game.restoreFrom(stage, state);\n', 1]],
        good: [['server/socket/x.js', "const { hydrate } = require('../game/persist/gameCodec');\n"]]
    },
    {
        id: 'restoreSeats only from restoreFrom',
        pattern: /\.restoreSeats\(/g,
        allow: ['server/game/GameState.js'],
        rule: 'GameState.restoreSeats is called only from GameState.restoreFrom (gameCodec.js hydrate, on a fresh GameState)',
        doc: 'server/CLAUDE.md, Game phase FSM',
        bad: [['server/game/persist/gameCodec.js', 'game.restoreSeats(state.seats);\n', 1]],
        good: [['server/game/GameState.js', '    restoreSeats(records, opts) {}\n']]
    },
    {
        id: 'pacing read at call time',
        pattern: /^(?:const|let|var)\s+[^=\n]+=\s*pacing(?:\.pacing)?\(|^(?:const|let|var)\s*\{[^}]*\}\s*=\s*require\([^)]*\bpacing['"]\)/gm,
        rule: 'read pacing(game).X at call time: never capture pacing() at module scope or destructure pacing\'s require, since tests and the ambient / SOLO overlays swap the values',
        doc: 'server/CLAUDE.md, Pacing; the server/game/pacing.js header',
        bad: [
            ['server/socket/x.js', "const pacing = require('../game/pacing');\nconst { TRICK_VIEW_MS } = pacing();\n", 2],
            ['server/socket/y.js', "const { setPacingForTests } = require('../game/pacing');\n", 1]
        ],
        good: [['server/socket/x.js', "const pacing = require('../game/pacing');\nfunction f(game) {\n    const { TEAMS_MS } = pacing(game);\n    const p = pacing(game);\n}\n"]]
    },
    {
        id: 'tournament notices through systemLine',
        pattern: /\bsystem\s*:\s*true\b/g,
        allow: ['server/socket/tournamentLiveness.js'],
        rule: 'a server notice in tournament chat is built only by tournamentLiveness.systemLine (username System, system: true, type: system); call it instead of building the object',
        doc: 'server/CLAUDE.md, Tournament lifecycle; docs/claude/server-tournaments.md, Tournament server notices',
        bad: [['server/socket/x.js', "io.to(r).emit('tournamentMessage', { username: 'System', message: m, system: true });\n", 1]],
        good: [['server/socket/x.js', "io.to(r).emit('tournamentMessage', systemLine(m));\nconst o = { system: false };\n"]]
    },
    {
        id: 'lobbiesUpdated through emitLobbiesUpdated',
        pattern: /\.emit\(\s*['"`]lobbiesUpdated['"`]|\bgetInProgressGames\(\s*null\b/g,
        allow: ['server/socket/gameLifecycle.js'],
        rule: 'every lobbiesUpdated goes through gameLifecycle.emitLobbiesUpdated, and only it lists games for no viewer (getInProgressGames(null)); a direct emit shows the demo game to everyone',
        doc: 'server/demo/CLAUDE.md',
        bad: [
            ['server/socket/x.js', "io.to('mainRoom').emit(\n  'lobbiesUpdated', lists);\n", 1],
            ['server/socket/y.js', 'const g = gameManager.getInProgressGames(null, {});\n', 1]
        ],
        good: [['server/socket/x.js', "emitLobbiesUpdated(io);\nsocket.emit('mainRoomJoined', { inProgressGames: gameManager.getInProgressGames(username) });\n"]]
    },
    {
        id: 'SFU secret env',
        pattern: /\bCF_SFU_APP_SECRET\b/g,
        allow: ['server/voice/sfu/config.js'],
        rule: 'only server/voice/sfu/config.js reads CF_SFU_APP_SECRET',
        doc: 'docs/claude/voice.md, SFU voice (server)',
        bad: [['server/index.js', 'const s = process.env.CF_SFU_APP_SECRET;\n', 1]],
        good: [['server/index.js', '// CF_SFU_APP_SECRET is read by sfu/config.js\n']]
    },
    {
        id: 'SFU secret users',
        pattern: /\.secret\b/g,
        allow: ['server/voice/sfu/cloudflareClient.js', 'server/voice/sfu/sessionToken.js'],
        rule: 'the Cloudflare app secret (sfu config .secret) is used only by voice/sfu/cloudflareClient.js (the Bearer header) and voice/sfu/sessionToken.js (the HMAC key); never logged, never sent',
        doc: 'docs/claude/voice.md, SFU voice (server)',
        bad: [['server/socket/sfuHandlers.js', "socketLogger.info('sfu', { s: cfg.secret });\n", 1]],
        good: [['server/socket/sfuHandlers.js', 'const { appId } = cfg;\n']]
    },
    {
        id: 'no connectDB in tests',
        set: 'tests',
        pattern: /\bconnectDB\s*\(/g,
        ok: (code) => /\bjest\.mock\(\s*['"]mongodb['"]/.test(code),
        rule: 'tests never call connectDB against a real mongod (its database is DB_NAME, else babonline, the dev data); only a file that jest.mock()s mongodb may call it',
        doc: 'docs/claude/server-infra.md, Startup DB and indexes',
        bad: [['server/__tests__/x.test.js', "const db = require('../database');\nawait db.connectDB();\n", 2]],
        good: [['server/__tests__/x.test.js', "jest.mock('mongodb', () => ({}));\nawait database.connectDB();\n"]]
    }
];

function violations(rule, files) {
    const out = [];
    for (const { file, code } of files) {
        if (rule.scope && !rule.scope(file)) continue;
        if (rule.allow && rule.allow.includes(file)) continue;
        for (const m of code.matchAll(rule.pattern)) {
            if (rule.ok && rule.ok(code, m.index)) continue;
            out.push(`${file}:${lineNo(code, m.index)}: \`${lineAt(code, m.index).trim()}\`: ${rule.rule} (${rule.doc})`);
        }
    }
    return out;
}

describe('server code invariants', () => {
    const all = walk(SERVER);
    const load = (files) => files.map((file) => ({ file, code: stripComments(read(file), file) }));
    const sets = {
        server: load(all.filter((f) => !isTestFile(f))),
        tests: load([...all.filter(isTestFile), ...walk(path.join(ROOT, 'contract'))])
    };

    test('the scan sees the server', () => {
        expect(sets.server.length).toBeGreaterThan(100);
        expect(sets.server.map((f) => f.file)).toContain('server/socket/gameLifecycle.js');
        expect(sets.tests.map((f) => f.file)).toContain('server/__tests__/database.test.js');
    });

    test.each(RULES.map((r) => [r.id, r]))('%s', (_id, rule) => {
        expect(violations(rule, sets[rule.set || 'server'])).toEqual([]);
    });

    describe('each rule fails on a breaking fixture and passes the allowed form', () => {
        test.each(RULES.map((r) => [r.id, r]))('%s', (_id, rule) => {
            for (const [file, src, line] of rule.bad) {
                const v = violations(rule, [{ file, code: stripComments(src) }]);
                expect(v).toHaveLength(1);
                expect(v[0].startsWith(`${file}:${line}: `)).toBe(true);
                expect(v[0]).toContain(rule.doc);
            }
            for (const [file, src] of rule.good) {
                expect(violations(rule, [{ file, code: stripComments(src) }])).toEqual([]);
            }
        });
    });
});

describe('versions and sizes kept in step', () => {
    test('socket.io and socket.io-client resolve to the same version', () => {
        const lock = JSON.parse(read('package-lock.json'));
        const server = lock.packages['node_modules/socket.io']?.version;
        const client = lock.packages['node_modules/socket.io-client']?.version;
        expect(server).toBeTruthy();
        expect({ rule: 'package-lock.json: the web bundles socket.io-client at the server\'s socket.io version; bump both together (client/src/socket/createSocket.js; CLAUDE.md, Tech Stack)', client })
            .toEqual({ rule: expect.any(String), client: server });
    });

    test('the web audio pool covers a tournament voice room at its ceiling', () => {
        const pool = /^export const AUDIO_POOL_SIZE = (\d+);/m.exec(read('client/src/voice/VoiceChatManager.js'));
        const max = /^const MAX_ROOM_MAX = (\d+);/m.exec(read('server/voice/tournamentVoice.js'));
        expect({ pool: !!pool, max: !!max }).toEqual({ pool: true, max: true }); // the constants moved: update this check
        expect({
            rule: 'client/src/voice/VoiceChatManager.js AUDIO_POOL_SIZE must be at least server/voice/tournamentVoice.js MAX_ROOM_MAX (the most calls plus a spare), or calls past the pool stay silent in WebKit until a gesture (docs/claude/voice.md, Tournament voice)',
            enough: Number(pool[1]) >= Number(max[1])
        }).toEqual({ rule: expect.any(String), enough: true });
    });
});

const tracked = (...args) => execFileSync('git', ['ls-files', '-z', ...args], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
    .split('\0').filter(Boolean);

/** client/ is served as static files as a whole (server/staticAssets.js): no docs or secrets there. */
const CLIENT_PUBLIC_ALLOW = ['client/assets/fonts/README.md']; // the font's OFL attribution, public on purpose
function clientNotPublic(files) {
    return files
        .filter((f) => !CLIENT_PUBLIC_ALLOW.includes(f))
        .filter((f) => /\.md$/i.test(f) || /(^|\/)\.env(\.|$)/.test(f) || /\.(pem|key|p8|p12)$/i.test(f))
        .map((f) => `${f}: server/staticAssets.js serves all of client/ as public files, so no doc, .env or key file goes there (docs/claude/web-client.md)`);
}

describe('client/ holds only public files', () => {
    test('no tracked doc, .env or key file under client/', () => {
        expect(clientNotPublic(tracked('client'))).toEqual([]);
    });

    test('the rule catches a doc, a CLAUDE.md, an env file and a key; the font notice and code pass', () => {
        expect(clientNotPublic([
            'client/src/NOTES.md', 'client/CLAUDE.md', 'client/.env.local', 'client/certs/dev.pem',
            'client/assets/fonts/README.md', 'client/src/main.js', 'client/vite.config.js'
        ]).map((v) => v.split(':')[0])).toEqual(['client/src/NOTES.md', 'client/CLAUDE.md', 'client/.env.local', 'client/certs/dev.pem']);
    });
});

const SECRET_SHAPES = [
    // a URI with a user and a password of 6 or more characters before its host, unless the host is a reserved .invalid name
    ['a URI with a password', /:\/\/[^\s:/@'"`()[\]\\|<>]+:[^\s@$*{}'"`()[\]\\|<>]{6,}@(?![^\s/'"`]*\.invalid\b)/g],
    ['an OpenAI-style key', /\bsk-[A-Za-z0-9_-]{20,}/g],
    ['a GitHub token', /\bgh[pousr]_[A-Za-z0-9]{36,}/g],
    ['an AWS access key id', /\bAKIA[0-9A-Z]{16}\b/g],
    ['a private key block', /-----BEGIN [A-Z ]*PRIVATE KEY-----/g],
    ['a Slack token', /\bxox[baprs]-[A-Za-z0-9-]{10,}/g],
    ['a Google API key', /\bAIza[0-9A-Za-z_-]{35}\b/g]
];
function secretShapes(file, text) {
    const out = [];
    for (const [what, re] of SECRET_SHAPES) {
        for (const m of text.matchAll(re)) {
            out.push(`${file}:${lineNo(text, m.index)}: ${what}: the repo is public and secret scanning flags it, real or not; build test values from parts at runtime on an .invalid host and keep them out of comments (server/__tests__/codeInvariants.test.js header)`);
        }
    }
    return out;
}

describe('no secret-shaped strings in tracked files', () => {
    test('every tracked text file is free of them', () => {
        const out = [];
        for (const file of tracked()) {
            let buf;
            try {
                buf = fs.readFileSync(path.join(ROOT, file));
            } catch {
                continue; // deleted in the working tree
            }
            if (buf.subarray(0, 8000).includes(0)) continue; // binary
            out.push(...secretShapes(file, buf.toString('utf8')));
        }
        expect(out).toEqual([]);
    });

    test('the shapes are caught; parts, placeholders and .invalid hosts pass', () => {
        const uri = (host, pass = ['hunter', '2hunter2'].join('')) => ['mongodb+srv', '://', 'admin', ':', pass, '@', host].join('');
        const caught = (text) => secretShapes('f.js', text).map((v) => v.split(': ')[1]);
        expect(caught(`x\nconst u = '${uri('cluster0.example.com/db')}';`)).toEqual(['a URI with a password']);
        expect(secretShapes('f.js', `x\n${uri('db.example.com')}`)[0].startsWith('f.js:2: ')).toBe(true);
        expect(caught(['s', 'k-', 'a'.repeat(24)].join(''))).toEqual(['an OpenAI-style key']);
        expect(caught(['gh', 'p_', 'b'.repeat(36)].join(''))).toEqual(['a GitHub token']);
        expect(caught(['AK', 'IA', 'C'.repeat(16)].join(''))).toEqual(['an AWS access key id']);
        expect(caught(['-----BEGIN ', 'RSA PRIVATE', ' KEY-----'].join(''))).toEqual(['a private key block']);

        expect(caught(uri('db.example.invalid/x'))).toEqual([]);
        expect(caught(uri('localhost', 'p'))).toEqual([]); // too short to be a password
        expect(caught('mongodb://user:${password}@host')).toEqual([]);
        expect(caught('mongodb://(127\\.0\\.0\\.1|localhost):([0-9]+)(/[^@]*)?@x')).toEqual([]);
        expect(caught('const r = /\\bsk-[A-Za-z0-9_-]{20,}/;')).toEqual([]);
    });
});
