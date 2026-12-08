/**
 * Game notes (owner 2026-12-06; server/socket/gameNotes.js): the players of
 * a finished game add notes from its results screen, the others see them
 * at once, and Game History's game detail carries them.
 */

const { createMemoryDb } = require('../../testUtils/memoryDb');

const mockDb = { current: null };
jest.mock('../../database', () => ({
    getUsersCollection: () => mockDb.current.users,
    getGameRecordsCollection: () => mockDb.current.gameRecords,
    getReportsCollection: () => mockDb.current.reports,
    whenReady: () => Promise.resolve(true),
}));

const gameManager = require('../../game/GameManager');
const gameNotes = require('../gameNotes');
const historyHandlers = require('../historyHandlers');
const { validate } = require('../validators');
const { filterProfanity } = require('../../utils/profanityFilter');
const { makeIo, makeSocket } = require('../../testUtils/gameDriver');
const { authLogger } = require('../../utils/logger');

const C = (rank, suit) => ({ rank, suit });
const NAMES = ['ann', 'bob', 'cat', 'dan'];
const PLAYS = { v: 1, hands: [{ n: 1, t: '11AS2S3S4S0' }] };
const ROW = { handNo: 1, handSize: 1, trump: C('3', 'hearts'), dealer: 4, bids: ['1', '0', '0', '0'], took: [1, 0, 0, 0], points: [10, 0], scores: [10, 0], faults: [], set: [false, false] };

let log;
let io;
let sockets;

/** A record of ann & cat vs bob & dan (seats 1..4 in NAMES' order). */
function record(extra = {}) {
    return {
        gameId: 'g1', completedAt: new Date(), team1Score: 10, team2Score: 0,
        team1Players: ['ann', 'cat'], team2Players: ['bob', 'dan'],
        scorecard: [ROW], plays: PLAYS, ...extra,
    };
}

function signIn(name, { cap = true } = {}) {
    const socket = makeSocket(`s-${name}`, log, io);
    gameManager.registerUser(socket.id, name);
    if (cap) socket.data.client = { client: 'web', version: '1', build: null, caps: ['gameNotes'] };
    return socket;
}

const sent = (socket, event) => log.filter((l) => l.to === `self:${socket.id}` && l.event === event).map((l) => l.data);

beforeEach(() => {
    mockDb.current = createMemoryDb({ users: [] });
    log = [];
    io = makeIo(log);
    sockets = Object.fromEntries(NAMES.map((n) => [n, signIn(n, { cap: n !== 'dan' })]));
    for (const m of ['info', 'debug', 'warn', 'error']) jest.spyOn(authLogger, m).mockImplementation(() => {});
});

afterEach(() => {
    gameManager.currentUsers = [];
    jest.restoreAllMocks();
});

describe('the announcement', () => {
    test('a game kept in Game History tells its online players with the cap, with an empty list', () => {
        gameNotes.setIo(io);
        gameNotes.announce(record());
        for (const n of ['ann', 'bob', 'cat']) expect(sent(sockets[n], 'gameNotes')).toEqual([{ gameId: 'g1', notes: [] }]);
        // dan's app has no cap: never sent
        expect(sent(sockets.dan, 'gameNotes')).toEqual([]);
    });

    test('a record without plays (a bot game, an older one) announces nothing', () => {
        gameNotes.setIo(io);
        gameNotes.announce(record({ plays: undefined }));
        gameNotes.announce(null);
        expect(log.filter((l) => l.event === 'gameNotes')).toEqual([]);
    });
});

describe('addGameNote', () => {
    test('a player adds a note: stored by position, answered, and every player with the cap gets the list', async () => {
        mockDb.current.gameRecords._insert(record());
        await gameNotes.addGameNote(sockets.bob, io, validate('addGameNote', { gameId: 'g1', text: '  nice 4B  ' }));
        await gameNotes.addGameNote(sockets.ann, io, validate('addGameNote', { gameId: 'g1', text: 'thanks' }));

        expect(sent(sockets.bob, 'addGameNoteResponse')).toEqual([{ success: true, gameId: 'g1' }]);
        const stored = (await mockDb.current.gameRecords.findOne({ gameId: 'g1' })).notes;
        expect(stored.map((n) => [n.p, n.t])).toEqual([[2, 'nice 4B'], [1, 'thanks']]);
        expect(stored[0].at).toBeInstanceOf(Date);

        for (const n of ['ann', 'bob', 'cat']) {
            const lists = sent(sockets[n], 'gameNotes');
            expect(lists).toHaveLength(2);
            expect(lists[0].notes.map((x) => [x.position, x.text])).toEqual([[2, 'nice 4B']]);
            expect(lists[1].notes.map((x) => [x.position, x.text])).toEqual([[2, 'nice 4B'], [1, 'thanks']]);
            expect(lists[1].notes.every((x) => Number.isInteger(x.at) && x.at > 0)).toBe(true);
        }
        expect(sent(sockets.dan, 'gameNotes')).toEqual([]);
    });

    test('the text is filtered like chat', async () => {
        mockDb.current.gameRecords._insert(record());
        const text = 'well shit that hurt';
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'g1', text });
        const [{ notes }] = sent(sockets.ann, 'gameNotes');
        expect(notes[0].text).toBe(filterProfanity(text));
    });

    test('refused: a stranger, a missing game, a game without plays, not signed in, blank text', async () => {
        mockDb.current.gameRecords._insert(record());
        mockDb.current.gameRecords._insert(record({ gameId: 'bots', plays: undefined }));
        const stranger = signIn('eve');
        const anon = makeSocket('s-anon', log, io);

        await gameNotes.addGameNote(stranger, io, { gameId: 'g1', text: 'hi' });
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'nope', text: 'hi' });
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'bots', text: 'hi' });
        await gameNotes.addGameNote(anon, io, { gameId: 'g1', text: 'hi' });
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'g1', text: '   ' });

        expect(sent(stranger, 'addGameNoteResponse')).toEqual([{ success: false, gameId: 'g1', message: 'Game not found' }]);
        expect(sent(sockets.ann, 'addGameNoteResponse')).toEqual([
            { success: false, gameId: 'nope', message: 'Game not found' },
            { success: false, gameId: 'bots', message: 'Game not found' },
            { success: false, gameId: 'g1', message: 'Write a note first' },
        ]);
        expect(sent(anon, 'addGameNoteResponse')).toEqual([{ success: false, gameId: 'g1', message: 'User not found' }]);
        expect(log.filter((l) => l.event === 'gameNotes')).toEqual([]);
        expect((await mockDb.current.gameRecords.findOne({ gameId: 'g1' })).notes).toBeUndefined();
    });

    test('refused a day after the game, and once the game holds 40 notes', async () => {
        mockDb.current.gameRecords._insert(record({ gameId: 'old', completedAt: new Date(Date.now() - gameNotes.NOTE_WINDOW_MS - 1000) }));
        mockDb.current.gameRecords._insert(record({ gameId: 'full', notes: Array.from({ length: gameNotes.MAX_NOTES }, (_, i) => ({ p: 1, t: `n${i}`, at: new Date() })) }));
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'old', text: 'late' });
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'full', text: 'one more' });
        expect(sent(sockets.ann, 'addGameNoteResponse')).toEqual([
            { success: false, gameId: 'old', message: 'Notes are closed for this game' },
            { success: false, gameId: 'full', message: 'This game has all the notes it can hold' },
        ]);
        expect((await mockDb.current.gameRecords.findOne({ gameId: 'full' })).notes).toHaveLength(gameNotes.MAX_NOTES);
    });

    test('a note from someone the receiver blocked is left out of that copy', async () => {
        mockDb.current.gameRecords._insert(record());
        sockets.cat.data.blockedUsers = new Set(['bob']);
        await gameNotes.addGameNote(sockets.bob, io, { gameId: 'g1', text: 'from bob' });
        await gameNotes.addGameNote(sockets.ann, io, { gameId: 'g1', text: 'from ann' });
        expect(sent(sockets.cat, 'gameNotes').pop().notes.map((n) => n.text)).toEqual(['from ann']);
        expect(sent(sockets.ann, 'gameNotes').pop().notes.map((n) => n.text)).toEqual(['from bob', 'from ann']);

        // and out of Game History's detail for that player
        await historyHandlers.getGameDetail(sockets.cat, io, { gameId: 'g1' });
        expect(sent(sockets.cat, 'gameDetailResponse')[0].game.notes.map((n) => n.text)).toEqual(['from ann']);
    });

    test('Joi: a game id and 1 to 200 characters', () => {
        expect(() => validate('addGameNote', { gameId: 'g1', text: 'x'.repeat(200) })).not.toThrow();
        for (const bad of [{}, { gameId: 'g1' }, { gameId: 'g1', text: '' }, { gameId: 'g1', text: 'x'.repeat(201) }, { gameId: '', text: 'x' }]) {
            expect(() => validate('addGameNote', bad)).toThrow();
        }
    });
});

describe('Game History', () => {
    test('getGameDetail carries the notes, and no `notes` key for a game without any', async () => {
        mockDb.current.gameRecords._insert(record());
        await historyHandlers.getGameDetail(sockets.ann, io, { gameId: 'g1' });
        expect(sent(sockets.ann, 'gameDetailResponse')[0].game).not.toHaveProperty('notes');

        await gameNotes.addGameNote(sockets.dan, io, { gameId: 'g1', text: 'gg' });
        await historyHandlers.getGameDetail(sockets.ann, io, { gameId: 'g1' });
        const { game } = sent(sockets.ann, 'gameDetailResponse')[1];
        expect(game.notes).toHaveLength(1);
        expect(game.notes[0]).toMatchObject({ position: 4, text: 'gg' });
    });
});
