/**
 * Counts the iOS tests pin, held to the contract here so a change that only
 * Linux CI runs (no Xcode) fails at once instead of in the macOS workflow:
 * - TableSnapshotDecodingTests `names.count`: the fixtures listed in
 *   contract/fixtures/v2/index.json (FixtureLoader.v2Names reads that list).
 *   A feature's own fixtures stay out of fixtures/v2 (contract/CLAUDE.md,
 *   Socket contract); adding one there means updating both.
 * - TableSnapshotDecodingTests `ContractSeq.events.count`: SEQ_EVENTS
 *   (contract/src/s2c.js), which the generated ContractSeq lists.
 */

const fs = require('fs');
const path = require('path');
const { SEQ_EVENTS } = require('../src/s2c');

const ROOT = path.join(__dirname, '..', '..');
const SWIFT = 'iOSClient/BABOnlineTests/TableSnapshotDecodingTests.swift';
const INDEX = 'contract/fixtures/v2/index.json';

/** The integer an `XCTAssertEqual(<expr>, N)` line pins, with its line number. */
function pinned(swift, expr) {
    const lines = swift.split('\n');
    const re = new RegExp(`XCTAssertEqual\\(\\s*${expr.replace(/\./g, '\\.')}\\s*,\\s*(\\d+)\\s*\\)`);
    for (let i = 0; i < lines.length; i += 1) {
        if (/^\s*\/\//.test(lines[i])) continue;
        const m = re.exec(lines[i]);
        if (m) return { value: Number(m[1]), line: i + 1 };
    }
    return null;
}

/** Problems: each pin that disagrees with the contract, by file:line. */
function pinProblems(swift, fixtureNames, seqEvents) {
    const out = [];
    const names = pinned(swift, 'names.count');
    if (!names) out.push(`${SWIFT}: no XCTAssertEqual(names.count, N) found: update contract/__tests__/iosFixturePins.test.js`);
    else if (names.value !== fixtureNames.length) {
        out.push(`${SWIFT}:${names.line}: pins ${names.value} v2 fixtures but ${INDEX} lists ${fixtureNames.length}; ` +
            'the iOS decode test pins the fixtures/v2 count, so a new fixture there needs that number raised too, and a feature\'s own fixtures belong in their own folder (contract/CLAUDE.md, Socket contract)');
    }
    const seq = pinned(swift, 'ContractSeq.events.count');
    if (!seq) out.push(`${SWIFT}: no XCTAssertEqual(ContractSeq.events.count, N) found: update contract/__tests__/iosFixturePins.test.js`);
    else if (seq.value !== seqEvents.length) {
        out.push(`${SWIFT}:${seq.line}: pins ${seq.value} sequenced events but SEQ_EVENTS (contract/src/s2c.js) has ${seqEvents.length}; ` +
            'update the pin with the SEQ_EVENTS change (and the Kotlin copy: contract/CLAUDE.md, Socket contract)');
    }
    return out;
}

test('the iOS pins of the v2 fixture count and the sequenced events match the contract', () => {
    const swift = fs.readFileSync(path.join(ROOT, SWIFT), 'utf8');
    const index = JSON.parse(fs.readFileSync(path.join(ROOT, INDEX), 'utf8'));
    const names = index.fixtures.map((f) => f.name);
    // index.json lists exactly the fixture files in the folder
    const files = fs.readdirSync(path.join(ROOT, 'contract/fixtures/v2')).filter((f) => f.endsWith('.json') && f !== 'index.json').map((f) => f.replace(/\.json$/, ''));
    expect([...names].sort()).toEqual(files.sort());
    const out = pinProblems(swift, names, Object.keys(SEQ_EVENTS));
    if (out.length) throw new Error(out.join('\n'));
});

describe('fault injection', () => {
    const swift = [
        '    func testEveryV2FixtureDecodesStrictly() throws {',
        '        let names = try FixtureLoader.v2Names()',
        '        // XCTAssertEqual(names.count, 99)',
        '        XCTAssertEqual(names.count, 3)  // a comment',
        '        XCTAssertEqual(ContractSeq.events.count, 2)',
    ].join('\n');

    test('matching counts pass; a commented-out pin is ignored', () => {
        expect(pinProblems(swift, ['a', 'b', 'c'], ['x', 'y'])).toEqual([]);
    });

    test('a fixture added to fixtures/v2, or a SEQ_EVENTS change, without the iOS pin fails with file:line', () => {
        const out = pinProblems(swift, ['a', 'b', 'c', 'd'], ['x', 'y', 'z']);
        expect(out).toHaveLength(2);
        expect(out[0]).toMatch(new RegExp(`^${SWIFT.replace(/\./g, '\\.')}:4: pins 3 v2 fixtures but .* lists 4`));
        expect(out[1]).toMatch(/:5: pins 2 sequenced events but SEQ_EVENTS .* has 3/);
    });

    test('a pin the test cannot find fails rather than passing silently', () => {
        expect(pinProblems('nothing here', [], [])).toHaveLength(2);
    });
});
