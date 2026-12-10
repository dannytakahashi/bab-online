/**
 * scripts/check-doc-refs.js: the Claude docs' paths, "Where to read" pointers, section
 * coverage and iOS test / type / flag names resolve. The checkout passes; each rule fails on a
 * checkout with one breaking change (an in-memory overlay: a doc edited, a file removed), and
 * the forms that are not references pass.
 */

const { RULES, runChecks, formatProblem, diskTree, overlayTree, memoryTree, pathToken } = require('../../scripts/check-doc-refs');

const disk = diskTree();
const read = (rel) => {
    const text = disk.read(rel);
    if (text == null) throw new Error(`${rel} is missing`);
    return text;
};
/** `rel`'s text with `from` (a string or regex) replaced; throws when nothing changes. */
const edit = (rel, from, to) => {
    const text = read(rel);
    const out = text.replace(from, to);
    if (out === text) throw new Error(`${rel}: ${from} not found`);
    return out;
};
/** `rel`'s text with `line` appended as a new paragraph. */
const append = (rel, line) => `${read(rel).replace(/\n*$/, '')}\n\n${line}\n`;
const problems = (changes) => runChecks(overlayTree(disk, changes));
const broken = (changes) => [...new Set(problems(changes).map((p) => p.id))].sort();
const lineOf = (text, needle) => text.split('\n').findIndex((l) => l.includes(needle)) + 1;

describe('Claude doc references', () => {
    test('the checkout passes every rule', () => {
        expect(runChecks(disk).map(formatProblem)).toEqual([]);
    });

    test('every rule has a one-sentence rule and the doc that explains it', () => {
        for (const r of Object.values(RULES)) {
            expect(r.rule.length).toBeGreaterThan(30);
            expect(r.doc).toMatch(/\.md\b/);
        }
    });

    test('a problem prints its file:line, the rule and the doc', () => {
        const text = append('docs/claude/server-bots.md', 'See `server/game/bot/NoSuchFile.js`.');
        const [p] = problems({ 'docs/claude/server-bots.md': text });
        const line = formatProblem(p);
        expect(line).toBe(`docs/claude/server-bots.md:${lineOf(text, 'NoSuchFile')}: [path] \`server/game/bot/NoSuchFile.js\` is not a file or folder in the repo. ${RULES.path.rule} (${RULES.path.doc})`);
    });

    describe('path', () => {
        test('a backticked path to a missing file fails', () => {
            expect(broken({ 'server/CLAUDE.md': append('server/CLAUDE.md', 'Read `game/noSuchModule.js` first.') })).toEqual(['path']);
        });

        test('removing a file a doc names fails that doc', () => {
            const found = problems({ 'server/game/SeatState.js': null });
            expect(found.some((p) => p.id === 'path' && p.file === 'CLAUDE.md' && /SeatState\.js/.test(p.found))).toBe(true);
        });

        test('a directory-tree entry that does not exist fails at its line', () => {
            const text = edit('CLAUDE.md', '│   │   ├── Deck.js ', '│   │   ├── Dekc.js ');
            const found = problems({ 'CLAUDE.md': text });
            expect(found.map((p) => [p.id, p.line, p.found])).toEqual([
                ['path', lineOf(text, 'Dekc.js'), 'the directory tree names server/game/Dekc.js, which does not exist'],
            ]);
        });

        test('paths resolve from the root, the doc folder, a suffix, without .swift / .js, or as File.member', () => {
            const ok = [
                '`server/game/rules.js`', '`contract/src`', '`server/utils/`', '`socket/gameNotes.js`', '`State/Table/Shoulder.swift`',
                '`State/Table/TableReducer`', '`persist/restoreGame.adoptGame`', '`Resources/Misc.xcassets/logo-lettering`',
                '`rules.js:12`', '`./scripts/check-doc-refs.js`', '`.railway/railway.ts`',
            ];
            expect(broken({ 'docs/claude/ios-table.md': append('docs/claude/ios-table.md', ok.join(', ')) })).toEqual([]);
        });

        test('tokens that are not paths are not checked', () => {
            const index = { dirNames: new Set(['server', 'game', 'Mac', 'gradle']) };
            for (const tok of ['/health', 'https://example.invalid/x', 'ios-<v>-b<n>.json', 'rules.gyb*', 'botStatsBefore/After',
                'tricks.team1/team2', 'railway/iac', '.decodes.json', '-uiAdmin', 'a b.js', 'frame.png', 'GameState', '...', 'x/{a,b}.js']) {
                expect([tok, pathToken(tok, index)]).toEqual([tok, null]);
            }
            expect(pathToken('Mac/MacInputTests', index)).toBe('Mac/MacInputTests');
            expect(pathToken('server/x.js:42', index)).toBe('server/x.js');
            expect(pathToken('Deck.js', index)).toBe('Deck.js');
        });
    });

    describe('pointer', () => {
        test('renaming a heading breaks the pointers to it (and the row that covers it)', () => {
            const found = problems({ 'docs/claude/server-engine.md': edit('docs/claude/server-engine.md', /^## Pacing$/m, '## Pacing profiles') });
            expect([...new Set(found.map((p) => p.id))].sort()).toEqual(['coverage', 'pointer']);
            expect(found.filter((p) => p.id === 'pointer').map((p) => p.file).sort()).toEqual(['CLAUDE.md', 'server/CLAUDE.md']);
            expect(found.find((p) => p.file === 'CLAUDE.md').found).toMatch(/"Pacing" is not a heading or bullet label in docs\/claude\/server-engine\.md/);
        });

        test('a pointer to a missing doc fails', () => {
            const text = edit('CLAUDE.md', '| `docs/claude/spectators.md` |', '| `docs/claude/watchers.md` |');
            expect(problems({ 'CLAUDE.md': text }).map((p) => [p.id, p.line, p.found]))
                .toEqual([['pointer', lineOf(text, 'watchers.md'), '`docs/claude/watchers.md` does not exist']]);
        });

        test('a quoted label must appear in the doc', () => {
            const text = edit('CLAUDE.md', 'Game history "Game notes"', 'Game history "Game jottings"');
            expect(problems({ 'CLAUDE.md': text }).map((p) => p.found))
                .toEqual(['`server/CLAUDE.md`, Game history "Game jottings": "Game jottings" does not appear in it in server/CLAUDE.md']);
        });

        test('a prose pointer `doc.md` "Section" is checked too', () => {
            const text = edit('docs/claude/ios-table.md', '"Snapshots the app cannot show"', '"Snapshots this build cannot show"');
            expect(broken({ 'docs/claude/ios-table.md': text })).toEqual(['pointer']);
        });

        test('headings with a tail, bullet labels and escaped pipes match', () => {
            const tree = memoryTree({
                'CLAUDE.md': [
                    '# Root', '', '## Where to read', '', '| Topic | Read |', '| --- | --- |',
                    '| A | `docs/claude/a.md`, Family lobbies; `docs/claude/a.md`, Cut for a buck, web |',
                    '| B | `docs/claude/a.md`, Tournament history; `docs/claude/a.md`, Bid clock "the tune" |',
                    '| C | `docs/claude/a.md`, Summary \\| Scorecard |',
                    '| D | `docs/claude/a.md`, Lobby seats ("Play again") |',
                ].join('\n'),
                'docs/claude/a.md': [
                    '# A', '', '## Family lobbies (up to 8)', '', '- Cut for a buck, web (the page): text', '',
                    '- **Tournament history**: text', '', '## Bid clock:', '', 'It plays the tune.', '',
                    '## Summary | Scorecard', '', '## Lobby seats', '', '- Play again: text',
                ].join('\n'),
            });
            expect(runChecks(tree).map(formatProblem)).toEqual([]);
            const bad = memoryTree({ ...Object.fromEntries(tree.files.map((f) => [f, tree.read(f)])), 'docs/claude/a.md': '# A\n\n## Family lobbies extra\n\n- Cut for a buckle\n' });
            expect(runChecks(bad).map((p) => p.found)).toEqual(expect.arrayContaining([
                '`docs/claude/a.md`, Family lobbies: "Family lobbies" is not a heading or bullet label in docs/claude/a.md',
                '`docs/claude/a.md`, Cut for a buck, web: "Cut for a buck, web" is not a heading or bullet label in docs/claude/a.md',
            ]));
        });
    });

    describe('coverage', () => {
        test('a new ## section in an iOS or Mac doc needs a row in iOSClient/CLAUDE.md', () => {
            const text = append('docs/claude/mac-table.md', '## Brand new section\n\nText.');
            const found = problems({ 'docs/claude/mac-table.md': text });
            expect(found.map((p) => [p.id, p.file, p.line])).toEqual([['coverage', 'docs/claude/mac-table.md', lineOf(text, '## Brand new section')]]);
            expect(found[0].found).toMatch(/iOSClient\/CLAUDE\.md's "Where to read" table/);
        });

        test('a new ## section in a server detail doc needs a row in server/CLAUDE.md', () => {
            expect(broken({ 'docs/claude/server-gyb.md': append('docs/claude/server-gyb.md', '## Brand new section\n\nText.') })).toEqual(['coverage']);
        });

        test('a ### heading needs no row', () => {
            expect(broken({ 'docs/claude/ios-table.md': append('docs/claude/ios-table.md', '### A sub-section\n\nText.') })).toEqual([]);
        });
    });

    describe('iOS and Mac names', () => {
        const doc = 'docs/claude/ios-screens.md';
        test('an XCTest class that does not exist fails', () => {
            expect(broken({ [doc]: append(doc, 'Tests: `NoSuchThingTests`.') })).toEqual(['test-name']);
        });
        test('a test func that does not exist fails; a prefix of one passes', () => {
            expect(broken({ [doc]: append(doc, 'Test `testNoSuchBehaviourAnywhere`.') })).toEqual(['test-func']);
            const func = /func (test[A-Z]\w{6,})/.exec(read('iOSClient/BABOnlineTests/TableZoomTests.swift'))[1];
            expect(broken({ [doc]: append(doc, `Test \`${func.slice(0, -2)}\`.`) })).toEqual([]);
        });
        test('a -ui launch flag the app never reads fails', () => {
            expect(broken({ [doc]: append(doc, 'Launch with `-uiNoSuchFlagAnywhere`.') })).toEqual(['ui-flag']);
        });
        test('a Type.member whose type no code uses fails; system and file names pass', () => {
            expect(broken({ [doc]: append(doc, 'See `NoSuchTypeAnywhere.member`.') })).toEqual(['type-name']);
            expect(broken({ [doc]: append(doc, 'See `NSApp.terminate`, `PrivacyInfo.xcprivacy`, `ScoreModal.setScoreModalCut`, `BABOnlineTests`.') })).toEqual([]);
        });
    });

    test('a heading that plans a next build or a roadmap item fails', () => {
        expect(broken({ 'docs/ios-releases.md': append('docs/ios-releases.md', '## Toasts (next build)\n\nText.') })).toEqual(['history-heading']);
        expect(broken({ 'docs/claude/voice.md': append('docs/claude/voice.md', '### Rooms (roadmap item 30)\n\nText.') })).toEqual(['history-heading']);
    });
});
