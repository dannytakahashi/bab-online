/**
 * Badges (server/game/badges.js): the catalog against the art files, the
 * over-trump rule against the shared case table, the per-game tracker and
 * the rules that turn a finished game into each seat's badges.
 */

const fs = require('fs');
const path = require('path');
const badges = require('../badges');
const table = require('../../../contract/rules/legality-cases.json');

const SUITS = { s: 'spades', h: 'hearts', d: 'diamonds', c: 'clubs', j: 'joker' };
/** "10h" / "HIj" -> {suit, rank}, as the case table writes cards. */
const card = (code) => ({ rank: code.slice(0, -1), suit: SUITS[code.slice(-1)] });

/** Mark each of `positions`' bid of this hand made by a human (GameState.applyBid). */
const humanBids = (track, positions = [1, 2, 3, 4]) => { for (const p of positions) badges.noteBid(track, p, true); };
/** Mark each of `positions`' card of this trick played by a human (GameState.applyPlay). */
const humanPlays = (track, positions = [1, 2, 3, 4]) => { for (const p of positions) badges.notePlay(track, p, true); };

/** A finished game as gameBadges reads it. */
function game({ score = [0, 0], sets = [0, 0], tricks = [10, 10, 10, 10], track = badges.newTrack() } = {}) {
    return {
        score: { team1: score[0], team2: score[1] },
        handStats: { totalHands: 13, team1Sets: sets[0], team2Sets: sets[1] },
        playerStats: Object.fromEntries(tricks.map((t, i) => [i + 1, { totalTricks: t }])),
        badgeTrack: track
    };
}

describe('the catalog', () => {
    test('26 badges, each id once, each with a name and a sentence', () => {
        expect(badges.BADGES).toHaveLength(26);
        expect(new Set(badges.BADGE_IDS).size).toBe(26);
        for (const b of badges.BADGES) {
            expect(b.id).toMatch(/^[a-z0-9]+(-[a-z0-9]+)*$/);
            expect(b.name.length).toBeGreaterThan(0);
            expect(b.description).toMatch(/\.$/);
        }
    });

    test('every badge has its art file and no art is left over (scripts/build-badges.py)', () => {
        const dir = path.join(__dirname, '../../../client/assets/badges');
        const files = fs.readdirSync(dir).filter((f) => f.endsWith('.svg')).map((f) => f.replace(/\.svg$/, '')).sort();
        expect(files).toEqual([...badges.BADGE_IDS].sort());
        for (const id of files) expect(fs.readFileSync(path.join(dir, `${id}.svg`), 'utf8')).toMatch(/^<svg xmlns="http:\/\/www.w3.org\/2000\/svg" viewBox="0 0 96 96"/);
    });

    test('the iOS app has the same art, vector data kept (Misc.xcassets/Badges; scripts/build-badges.py)', () => {
        const web = path.join(__dirname, '../../../client/assets/badges');
        const ios = path.join(__dirname, '../../../iOSClient/BABOnline/Resources/Misc.xcassets/Badges');
        expect(JSON.parse(fs.readFileSync(path.join(ios, 'Contents.json'), 'utf8')).properties).toEqual({ 'provides-namespace': true });
        const sets = fs.readdirSync(ios).filter((f) => f.endsWith('.imageset')).map((f) => f.replace(/\.imageset$/, '')).sort();
        expect(sets).toEqual([...badges.BADGE_IDS].sort());
        for (const id of sets) {
            const dir = path.join(ios, `${id}.imageset`);
            expect(fs.readdirSync(dir).sort()).toEqual(['Contents.json', `${id}.svg`]);
            expect(fs.readFileSync(path.join(dir, `${id}.svg`), 'utf8')).toBe(fs.readFileSync(path.join(web, `${id}.svg`), 'utf8'));
            const contents = JSON.parse(fs.readFileSync(path.join(dir, 'Contents.json'), 'utf8'));
            expect(contents.images).toEqual([{ filename: `${id}.svg`, idiom: 'universal' }]);
            expect(contents.properties).toEqual({ 'preserves-vector-representation': true });
        }
    });

    test('the Android app has a 192 px WebP for every badge and none left over (assets/badges; scripts/build-badges.py)', () => {
        const dir = path.join(__dirname, '../../../androidClient/app/src/main/assets/badges');
        const files = fs.readdirSync(dir).filter((f) => !f.startsWith('.'));
        expect(files.map((f) => f.replace(/\.webp$/, '')).sort()).toEqual([...badges.BADGE_IDS].sort());
        for (const f of files) {
            const b = fs.readFileSync(path.join(dir, f));
            expect(b.toString('ascii', 0, 4)).toBe('RIFF');
            expect(b.toString('ascii', 8, 12)).toBe('WEBP');
            // VP8X: canvas width - 1 and height - 1, 24 bits each
            expect(b.toString('ascii', 12, 16)).toBe('VP8X');
            expect(b.readUIntLE(24, 3) + 1).toBe(192);
            expect(b.readUIntLE(27, 3) + 1).toBe(192);
        }
    });

    test('publicBadges: earned only, oldest first, each once, unknown ids dropped', () => {
        const out = badges.publicBadges([
            { id: 'felted', at: new Date('2026-11-20T10:00:00Z') },
            { id: 'five-hundred', at: new Date('2026-11-01T10:00:00Z') },
            { id: 'felted', at: new Date('2026-11-21T10:00:00Z') },
            { id: 'not-a-badge', at: new Date() },
            null
        ]);
        expect(out.map((b) => b.id)).toEqual(['five-hundred', 'felted']);
        expect(out[0]).toEqual({ id: 'five-hundred', name: '500', description: 'Scored 500 points in a game.', at: '2026-11-01T10:00:00.000Z' });
        expect(badges.publicBadges(undefined)).toEqual([]);
        expect(badges.publicBadge('nope')).toBeNull();
    });
});

describe('overTrumps against contract/rules/legality-cases.json', () => {
    test.each(table.tricks.map((r) => [r.name, r]))('%s', (_name, row) => {
        const plays = row.trick.split(' ').map((t) => t.split(':'));
        const lead = Number(plays[0][0]);
        const found = badges.overTrumps(lead, plays.map(([, c]) => card(c)), card(row.trump));
        const last = found.find((o) => o.index === plays.length - 1);
        expect(Boolean(last)).toBe(row.overTrump);
        if (last) {
            expect(last.by).toBe(Number(plays[plays.length - 1][0]));
            // the victim is an opponent who held the trick with a trump
            expect(last.victim % 2).not.toBe(last.by % 2);
        }
    });

    test('an over-trump of an over-trump counts both victims', () => {
        const track = badges.newTrack();
        humanPlays(track);
        badges.noteTrick(track, { lead: 1, cards: ['Kh', '5s', '9s', 'Js'].map(card), trump: card('7s') });
        expect([1, 2, 3, 4].map((p) => track.byPos[p].ot)).toEqual([0, 1, 1, 0]);
    });

    test('a beaten card a bot played (lazy, AFK or resign) counts for nobody (owner 2026-11-25)', () => {
        const track = badges.newTrack();
        humanPlays(track);
        badges.notePlay(track, 2, false);
        badges.noteTrick(track, { lead: 1, cards: ['Kh', '5s', '9s', 'Js'].map(card), trump: card('7s') });
        expect([1, 2, 3, 4].map((p) => track.byPos[p].ot)).toEqual([0, 0, 1, 0]);
        // a tracker from before the marks (none set) counts nothing
        const old = badges.normalizeTrack({ byPos: { 1: { ot: 2 } } });
        badges.noteTrick(old, { lead: 1, cards: ['Kh', '5s', '9s', 'Js'].map(card), trump: card('7s') });
        expect([1, 2, 3, 4].map((p) => old.byPos[p].ot)).toEqual([2, 0, 0, 0]);
    });
});

describe('the tracker', () => {
    test('normalizeTrack: a tracker round-trips, anything else is null', () => {
        const track = badges.newTrack();
        track.low.team1 = -120;
        track.byPos[3].ot = 4;
        badges.noteBid(track, 2, true);
        badges.notePlay(track, 4, true);
        expect(badges.normalizeTrack(JSON.parse(JSON.stringify(track)))).toEqual(track);
        expect(badges.normalizeTrack(null)).toBeNull();
        expect(badges.normalizeTrack({})).toBeNull();
        expect(badges.normalizeTrack([])).toBeNull();
    });

    test('a kept hand: big bids, a bore as the whole hand, zero runs, the HI joker', () => {
        const track = badges.newTrack();
        humanBids(track);
        badges.noteHandKept(track, { playerBids: ['6', '5', 'B', '0'], handSize: 8, hiJokerPosition: 2 });
        expect([1, 2, 3, 4].map((p) => track.byPos[p].bigBid)).toEqual([1, 0, 1, 0]);
        expect(track.byPos[2].hi).toBe(1);
        expect(track.byPos[4].zeros).toBe(1);
        // a bore on a short hand is not a big bid
        const short = badges.newTrack();
        humanBids(short);
        badges.noteHandKept(short, { playerBids: ['B', '0', '0', '0'], handSize: 4, hiJokerPosition: null });
        expect(short.byPos[1].bigBid).toBe(0);
    });

    test('five zero bids in a row, broken by any other bid', () => {
        const track = badges.newTrack();
        humanBids(track);
        const hand = (bid) => badges.noteHandKept(track, { playerBids: [bid, '1', '1', '1'], handSize: 5, hiJokerPosition: null });
        for (let i = 0; i < 4; i++) hand('0');
        hand('1');
        for (let i = 0; i < 4; i++) hand('0');
        expect(badges.gameBadges(game({ track }))[1]).not.toContain('spectator');
        hand('0');
        expect(track.byPos[1].zeroBest).toBe(5);
        expect(badges.gameBadges(game({ track }))[1]).toContain('spectator');
        expect(badges.gameBadges(game({ track }))[2]).not.toContain('spectator');
    });

    test('a bid a bot made (lazy, AFK or resign) earns nothing and ends the run of zeros (owner 2026-11-25)', () => {
        const track = badges.newTrack();
        const hand = (bid, human) => {
            humanBids(track, [2, 3, 4]);
            badges.noteBid(track, 1, human);
            badges.noteHandKept(track, { playerBids: [bid, '1', '1', '1'], handSize: 8, hiJokerPosition: 1 });
        };
        // a bot's 6 and its HI joker hands count for nothing
        for (let i = 0; i < 5; i++) hand('6', false);
        expect(track.byPos[1]).toMatchObject({ bigBid: 0, hi: 0 });
        // four human zeros, a bot's zero, four more human zeros: no run of five
        for (let i = 0; i < 4; i++) hand('0', true);
        hand('0', false);
        for (let i = 0; i < 4; i++) hand('0', true);
        expect(track.byPos[1].zeroBest).toBe(4);
        expect(track.byPos[1].hi).toBe(8);
        hand('0', true);
        expect(track.byPos[1].zeroBest).toBe(5);
        expect(badges.gameBadges(game({ track }))[1]).toEqual(expect.arrayContaining(['spectator', 'hammer-time']));
        expect(badges.gameBadges(game({ track }))[1]).not.toContain('go-big-or-go-home');
    });

    test('a scored hand: lows, leads, the hand\'s points, a 4B made or set, a double rainbow', () => {
        const track = badges.newTrack();
        humanBids(track);
        badges.noteHandScored(track, {
            score: { team1: -110, team2: 95 }, delta: { team1: -110, team2: 95 },
            playerBids: ['3B', '4B', '0', '0'], bids: { team1: 12, team2: 12 }, tricks: { team1: 0, team2: 12 }, rainbows: { team1: 0, team2: 2 }
        });
        expect(track.low).toEqual({ team1: -110, team2: 0 });
        expect(track.lead).toEqual({ team1: 0, team2: 205 });
        expect(track.bestHand).toEqual({ team1: 0, team2: 95 });
        expect(track.quadWon).toEqual({ team1: 0, team2: 1 });
        expect(track.quadLost).toEqual({ team1: 0, team2: 0 });
        expect([1, 2, 3, 4].map((p) => track.byPos[p].dbl)).toEqual([0, 1, 0, 1]);
        badges.noteHandScored(track, {
            score: { team1: -110, team2: -65 }, delta: { team1: 0, team2: -160 },
            playerBids: ['0', '4B', '0', '0'], bids: { team1: 0, team2: 10 }, tricks: { team1: 1, team2: 9 }, rainbows: { team1: 1, team2: 1 }
        });
        expect(track.quadLost).toEqual({ team1: 0, team2: 1 });
        // nothing throws without a tracker
        expect(() => badges.noteHandScored(null, {})).not.toThrow();
        expect(() => badges.noteHandKept(null, {})).not.toThrow();
        expect(() => badges.noteTrick(null, {})).not.toThrow();
        expect(() => badges.noteBid(null, 1, true)).not.toThrow();
        expect(() => badges.notePlay(null, 1, true)).not.toThrow();
    });

    test('a 4B or a rainbow hand a bot bid earns nothing; the team\'s result badges stay (owner 2026-11-25)', () => {
        const track = badges.newTrack();
        humanBids(track, [1, 3]);
        badges.noteBid(track, 2, false);
        badges.noteBid(track, 4, true);
        badges.noteHandScored(track, {
            score: { team1: -110, team2: 95 }, delta: { team1: -110, team2: 95 },
            playerBids: ['0', '4B', '0', '0'], bids: { team1: 0, team2: 12 }, tricks: { team1: 0, team2: 12 }, rainbows: { team1: 0, team2: 2 }
        });
        // seat 2's bot bid the 4B: no Bet Big Win Big for the team
        expect(track.quadWon).toEqual({ team1: 0, team2: 0 });
        // Double Rainbow only for seat 4, whose hand was its human's
        expect([1, 2, 3, 4].map((p) => track.byPos[p].dbl)).toEqual([0, 0, 0, 1]);
        // the scores still move (the result badges are the team's)
        expect(track.low).toEqual({ team1: -110, team2: 0 });
        expect(track.bestHand).toEqual({ team1: 0, team2: 95 });
    });
});

describe('gameBadges', () => {
    const of = (g, pos = 1) => badges.gameBadges(g)[pos];

    test('500 also earns 400; 400 alone; neither at 399', () => {
        expect(of(game({ score: [500, 100] }))).toEqual(expect.arrayContaining(['five-hundred', 'four-hundred']));
        expect(of(game({ score: [400, 100] }))).toContain('four-hundred');
        expect(of(game({ score: [400, 100] }))).not.toContain('five-hundred');
        expect(of(game({ score: [399, 100] }))).toEqual([]);
        // the other team's score is not yours
        expect(of(game({ score: [500, 100] }), 2)).toEqual([]);
    });

    test('Felted is a negative final score; Exact Tie goes to all four', () => {
        expect(of(game({ score: [-10, 200] }))).toEqual(['felted']);
        expect(of(game({ score: [0, 200] }))).toEqual([]);
        const tie = badges.gameBadges(game({ score: [150, 150] }));
        for (const pos of [1, 2, 3, 4]) expect(tie[pos]).toEqual(['exact-tie']);
    });

    test('Hurt People Mode: the OPPONENTS were set five times', () => {
        const g = game({ score: [200, 100], sets: [1, 5] });
        expect(of(g, 1)).toContain('hurt-people-mode');
        expect(of(g, 3)).toContain('hurt-people-mode');
        expect(of(g, 2)).not.toContain('hurt-people-mode');
        expect(of(game({ score: [200, 100], sets: [0, 4] }))).not.toContain('hurt-people-mode');
    });

    test('Backpack and Ball and Chain: winners only, more than twice / fewer than half', () => {
        const g = game({ score: [300, 100], tricks: [30, 20, 14, 20] });
        expect(of(g, 1)).toContain('backpack');
        expect(of(g, 3)).toContain('ball-and-chain');
        // exactly twice is neither
        const twice = game({ score: [300, 100], tricks: [28, 20, 14, 20] });
        expect(of(twice, 1)).not.toContain('backpack');
        expect(of(twice, 3)).not.toContain('ball-and-chain');
        // the losers get neither, whatever their split
        const lost = game({ score: [100, 300], tricks: [30, 20, 1, 20] });
        expect(of(lost, 1)).toEqual([]);
        expect(of(lost, 3)).toEqual([]);
    });

    test('Comeback Kid: trailed by MORE than 100 and won; Choke Artist: led by 100 and lost', () => {
        const track = badges.newTrack();
        track.lead.team2 = 101;
        const g = game({ score: [250, 200], track });
        expect(of(g, 1)).toContain('comeback-kid');
        expect(of(g, 2)).toContain('choke-artist');
        expect(of(g, 2)).not.toContain('comeback-kid');
        const exact = badges.newTrack();
        exact.lead.team2 = 100;
        const e = game({ score: [250, 200], track: exact });
        expect(of(e, 1)).not.toContain('comeback-kid');
        expect(of(e, 2)).toContain('choke-artist');
        // a tie is neither a win nor a loss
        expect(of(game({ score: [200, 200], track }), 2)).toEqual(['exact-tie']);
    });

    test('In the Red is below -99; Heavy Hitter is 90 in one hand; the 4B badges', () => {
        const track = badges.newTrack();
        track.low.team1 = -100;
        track.low.team2 = -99;
        track.bestHand.team1 = 90;
        track.bestHand.team2 = 89;
        track.quadWon.team1 = 1;
        track.quadLost.team2 = 1;
        const g = game({ score: [100, 50], track });
        expect(of(g, 1)).toEqual(expect.arrayContaining(['in-the-red', 'heavy-hitter', 'bet-big-win-big']));
        expect(of(g, 2)).toEqual(['lost-the-farm']);
    });

    test('the per-seat ones: Go Big, Hammer Time, Double Rainbow', () => {
        const track = badges.newTrack();
        track.byPos[4].bigBid = 1;
        track.byPos[4].hi = 5;
        track.byPos[4].dbl = 1;
        track.byPos[2].hi = 4;
        const g = game({ score: [100, 50], track });
        expect(of(g, 4)).toEqual(['double-rainbow', 'go-big-or-go-home', 'hammer-time']);
        expect(of(g, 2)).toEqual([]);
    });

    test('a game without a tracker still earns what its final state shows, and never throws', () => {
        const g = game({ score: [520, -20], sets: [0, 6], track: null });
        expect(of(g, 1)).toEqual(['five-hundred', 'four-hundred', 'hurt-people-mode']);
        expect(of(g, 2)).toEqual(['felted']);
        expect(badges.lifetimeCounts(g)).toEqual({ overtrumped: {}, helpTaken: {}, helpIgnored: {}, faultless: {}, soloGames: {} });
        expect(badges.gameBadges(null)[1]).toEqual(['exact-tie']);
    });

    test('the lifetime badges are never a game\'s own', () => {
        const all = Object.values(badges.gameBadges(game({ score: [600, -50], sets: [9, 9] }))).flat();
        for (const id of ['century', 'chemistry', 'child-labor']) expect(all).not.toContain(id);
    });
});

describe('the tutorial, /help and Faultless (owner 2026-11-28)', () => {
    const HUMAN = (n) => ({ controller: 'human', presence: 'connected', ownerUsername: n });
    /** A finished game with seats, /help-and-tutorial records and fault counts. */
    function full({ track = badges.newTrack(), faults = [0, 0, 0, 0], tutorial = [], seats = {}, mode } = {}) {
        const g = game({ track });
        g.mode = mode;
        g.seats = {};
        g.assist = {};
        for (const pos of [1, 2, 3, 4]) {
            g.seats[pos] = { ...HUMAN(`u${pos}`), ...(seats[pos] || {}) };
            g.assist[pos] = { user: `u${pos}`, help: 0, tutorial: tutorial.includes(pos) };
            g.playerStats[pos].setsCaused = faults[pos - 1];
        }
        return g;
    }
    /** One move per seat (a bid, then a card), each human and with the tutorial as given. */
    function moves(track, { tutorial = [], bots = [] } = {}) {
        for (const pos of [1, 2, 3, 4]) {
            const human = !bots.includes(pos);
            badges.noteBid(track, pos, human, { key: `b${pos}`, tutorial: tutorial.includes(pos), bid: '1' });
            badges.notePlay(track, pos, human, { key: `p${pos}`, tutorial: tutorial.includes(pos), card: card('2h') });
        }
    }
    const of = (g, pos) => badges.gameBadges(g)[pos];

    test('the catalog: names and sentences, and only Graduate in any bucket', () => {
        expect(badges.BADGE_IDS.slice(-6, -2)).toEqual(['graduate', 'teachers-pet', 'contrarian', 'faultless']);
        expect(badges.publicBadge('teachers-pet')).toEqual({ id: 'teachers-pet', name: "Teacher's Pet", description: 'Asked for /help and took the advice 5 times.' });
        expect(badges.publicBadge('contrarian').description).toBe('Asked for /help and did something else 5 times.');
        expect(badges.publicBadge('graduate').description).toBe('Finished a game with the tutorial on.');
        expect(badges.publicBadge('faultless').description).toBe('Finished 5 games without a single fault.');
        expect(badges.ANY_BUCKET_BADGES).toEqual(['graduate']);
        expect(badges.BADGE_IDS.filter(badges.anyBucket)).toEqual(['graduate']);
    });

    test('Teacher\'s Pet / Contrarian: the human\'s next move for that decision against the suggestion', () => {
        const t = badges.newTrack();
        badges.noteHelpSuggestion(t, 1, 'k1', { bid: 3 });
        expect(t.byPos[1].sg).toEqual({ key: 'k1', bid: '3' });
        badges.noteBid(t, 1, true, { key: 'k1', bid: '3' });
        expect(t.byPos[1]).toMatchObject({ pet: 1, contra: 0, sg: null });
        // a bore suggestion, any case
        badges.noteHelpSuggestion(t, 2, 'k2', { bid: 'b' });
        badges.noteBid(t, 2, true, { key: 'k2', bid: 'B' });
        expect(t.byPos[2]).toMatchObject({ pet: 1, contra: 0 });
        // a card, not followed
        badges.noteHelpSuggestion(t, 3, 'k3', { card: card('Qs') });
        badges.notePlay(t, 3, true, { key: 'k3', card: card('2s') });
        expect(t.byPos[3]).toMatchObject({ pet: 0, contra: 1, sg: null });
        // a card, followed: a player can hold both
        badges.noteHelpSuggestion(t, 3, 'k4', { card: card('Kh') });
        badges.notePlay(t, 3, true, { key: 'k4', card: card('Kh') });
        expect(t.byPos[3]).toMatchObject({ pet: 1, contra: 1 });
        const g = full({ track: t });
        expect(badges.lifetimeCounts(g)).toMatchObject({ helpTaken: { 1: 1, 2: 1, 3: 1 }, helpIgnored: { 3: 1 } });
        // lifetime badges (5 in all): never the game's own
        for (const pos of [1, 2, 3, 4]) for (const id of ['teachers-pet', 'contrarian', 'faultless']) expect(of(g, pos)).not.toContain(id);
        expect(badges.lifetimeCounts({ ...g, mode: 'gyb' })).toEqual({ overtrumped: {}, helpTaken: {}, helpIgnored: {}, faultless: {}, soloGames: {} });
    });

    test('several in one game each count, taken and ignored apart, up to the cap', () => {
        const t = badges.newTrack();
        for (let i = 0; i < 8; i++) {
            badges.noteHelpSuggestion(t, 1, `k${i}`, { card: card('Qs') });
            badges.notePlay(t, 1, true, { key: `k${i}`, card: card(i < 5 ? 'Qs' : '2s') });
        }
        expect(t.byPos[1]).toMatchObject({ pet: 5, contra: 3 });
        const g = full({ track: t });
        expect(badges.lifetimeCounts(g)).toMatchObject({ helpTaken: { 1: 5 }, helpIgnored: { 1: 3 } });
        t.byPos[1].pet = 104;
        badges.noteHelpSuggestion(t, 1, 'z', { bid: '1' });
        badges.noteBid(t, 1, true, { key: 'z', bid: '1' });
        expect(t.byPos[1].pet).toBe(104);
        expect(badges.normalizeTrack({ byPos: { 1: { pet: 9999, contra: -2 }, 2: { pet: 1, contra: 'x' } } }).byPos).toMatchObject({ 1: { pet: 104, contra: 0 }, 2: { pet: 1, contra: 0 } });
    });

    test('a second /help on the same decision: compared with the latest suggestion', () => {
        const t = badges.newTrack();
        badges.noteHelpSuggestion(t, 1, 'k', { card: card('Qs') });
        badges.noteHelpSuggestion(t, 1, 'k', { card: card('3s') });
        badges.notePlay(t, 1, true, { key: 'k', card: card('3s') });
        expect(t.byPos[1]).toMatchObject({ pet: 1, contra: 0 });
        badges.noteHelpSuggestion(t, 2, 'k', { bid: '2' });
        badges.noteHelpSuggestion(t, 2, 'k', { bid: '1' });
        badges.noteBid(t, 2, true, { key: 'k', bid: '2' });
        expect(t.byPos[2]).toMatchObject({ pet: 0, contra: 1 });
    });

    test('neither: a bot\'s move (lazy, AFK, resign), the timeout bid, another decision\'s move, a card for a bid suggestion', () => {
        const t = badges.newTrack();
        badges.noteHelpSuggestion(t, 1, 'k', { bid: '0' });
        badges.noteBid(t, 1, false, { key: 'k', bid: '0' });
        badges.noteHelpSuggestion(t, 2, 'k', { bid: '0' });
        badges.noteBid(t, 2, true, { key: 'k', bid: '0', auto: true });
        badges.noteHelpSuggestion(t, 3, 'old', { card: card('2h') });
        badges.notePlay(t, 3, true, { key: 'new', card: card('2h') });
        badges.noteHelpSuggestion(t, 4, 'k', { bid: '2' });
        badges.notePlay(t, 4, true, { key: 'k', card: card('2h') });
        for (const pos of [1, 2, 3, 4]) expect(t.byPos[pos]).toMatchObject({ pet: 0, contra: 0, sg: null });
        // nothing to note: no suggestion, a malformed one
        expect(badges.noteHelpSuggestion(t, 1, 'k', null)).toBe(false);
        expect(badges.noteHelpSuggestion(t, 1, 'k', { card: { suit: 3 } })).toBe(false);
        expect(t.byPos[1].sg).toBeNull();
        expect(badges.noteHelpSuggestion(null, 1, 'k', { bid: '1' })).toBe(false);
    });

    test('Faultless: no fault and every bid and card the human\'s; a fault, one bot turn or a tracker without the marks loses it', () => {
        const t = badges.newTrack();
        moves(t, { bots: [3] });
        const g = full({ track: t, faults: [0, 1, 0, 0] });
        const faultless = (game) => badges.lifetimeCounts(game).faultless;
        expect(faultless(g)).toEqual({ 1: 1, 4: 1 });
        // a seat with no moves noted, a count that is not a number
        expect(faultless(full({ track: badges.newTrack() }))).toEqual({});
        const h = full({ track: t });
        h.playerStats[1].setsCaused = undefined;
        expect(faultless(h)).not.toHaveProperty('1');
        // a doc from a process without the marks: none
        const old = JSON.parse(JSON.stringify(t));
        delete old.marks;
        expect(faultless(full({ track: badges.normalizeTrack(old) }))).toEqual({});
    });

    test('Graduate: on at every bid and card and at the end; off once, off at the end, resigned or left: none', () => {
        const t = badges.newTrack();
        moves(t, { tutorial: [1, 2, 3, 4] });
        // seat 2 turned it off for one card
        badges.notePlay(t, 2, true, { key: 'x', tutorial: false, card: card('3h') });
        const g = full({
            track: t,
            tutorial: [1, 2, 4],
            seats: { 4: { controller: 'resignBot', presence: 'away' } }
        });
        expect(of(g, 1)).toContain('graduate');
        expect(of(g, 2)).not.toContain('graduate');
        expect(of(g, 3)).not.toContain('graduate'); // off at the end
        expect(of(g, 4)).not.toContain('graduate'); // resigned
        // a /leave (gone) and a record that is another player's
        const gone = full({ track: t, tutorial: [1], seats: { 1: { controller: 'lazyBot', presence: 'gone' } } });
        expect(of(gone, 1)).not.toContain('graduate');
        const other = full({ track: t, tutorial: [1] });
        other.assist[1].user = 'someone_else';
        expect(of(other, 1)).not.toContain('graduate');
        // a lazy owner still at the table keeps it (the record was on throughout)
        const lazy = full({ track: t, tutorial: [1], seats: { 1: { controller: 'lazyBot', presence: 'connected' } } });
        expect(of(lazy, 1)).toContain('graduate');
        // no moves noted, no marks
        expect(of(full({ track: badges.newTrack(), tutorial: [1] }), 1)).not.toContain('graduate');
        const old = JSON.parse(JSON.stringify(t));
        delete old.marks;
        expect(of(full({ track: badges.normalizeTrack(old), tutorial: [1] }), 1)).not.toContain('graduate');
    });

    test('Graduate: a /tutorial off between the seat\'s own moves loses it, even when it goes back on before the next one', () => {
        const t = badges.newTrack();
        moves(t, { tutorial: [1, 2] });
        // seat 2: off and on again while other seats moved (no move of its own in between)
        badges.noteTutorialOff(t, 2);
        expect(t.byPos[2].untut).toBe(1);
        expect(t.byPos[1].untut).toBe(0);
        const g = full({ track: t, tutorial: [1, 2] });
        expect(of(g, 1)).toContain('graduate');
        expect(of(g, 2)).not.toContain('graduate');
        // no tracker or seat: a no-op
        expect(() => badges.noteTutorialOff(null, 1)).not.toThrow();
        expect(() => badges.noteTutorialOff(badges.newTrack(), 9)).not.toThrow();
    });

    test('Get Your Bid earns none of them (nor anything else)', () => {
        const t = badges.newTrack();
        moves(t, { tutorial: [1] });
        badges.noteHelpSuggestion(t, 2, 'k', { bid: '1' });
        badges.noteBid(t, 2, true, { key: 'k', bid: '1' });
        const g = full({ track: t, tutorial: [1], mode: 'gyb' });
        g.score = { team1: 500, team2: 0 };
        expect(badges.gameBadges(g)).toEqual({ 1: [], 2: [], 3: [], 4: [] });
    });

    test('the new fields round-trip; anything malformed is dropped (a doc without them: no marks)', () => {
        const t = badges.newTrack();
        moves(t, { tutorial: [1], bots: [2] });
        badges.noteHelpSuggestion(t, 3, 'k|1', { card: card('10d') });
        t.byPos[4].pet = 3;
        t.byPos[4].contra = 2;
        const back = badges.normalizeTrack(JSON.parse(JSON.stringify(t)));
        expect(back).toEqual(t);
        expect(back.byPos[3].sg).toEqual({ key: 'k|1', card: { suit: 'diamonds', rank: '10' } });
        const bad = JSON.parse(JSON.stringify(t));
        bad.byPos[3].sg = { key: 'k', card: { suit: {}, rank: '2' } };
        bad.byPos[1].bot = 'no';
        expect(badges.normalizeTrack(bad).byPos[3].sg).toBeNull();
        expect(badges.normalizeTrack(bad).byPos[1].bot).toBe(1);
        expect(badges.normalizeTrack({ byPos: {} })).toMatchObject({ marks: 0, byPos: { 1: { mv: 0, bot: 1, untut: 1, pet: 0, contra: 0, sg: null } } });
    });
});

describe('Life Raft (owner 2026-12-04): short of your own bid, the team not set, the partner over theirs', () => {
    /** One scored hand: bids and tricks by position - 1, the team bids capped at the hand. */
    const hand = (bids, took, handSize = 13) => {
        const cap = (a, b) => Math.min(handSize, (parseInt(a, 10) || 0) + (parseInt(b, 10) || 0));
        return {
            playerBids: bids,
            bids: { team1: /B/.test(bids[0] + bids[2]) ? handSize : cap(bids[0], bids[2]), team2: /B/.test(bids[1] + bids[3]) ? handSize : cap(bids[1], bids[3]) },
            tricks: { team1: took[0] + took[2], team2: took[1] + took[3] },
            handTricks: { 1: took[0], 2: took[1], 3: took[2], 4: took[3] },
            score: { team1: 0, team2: 0 }, delta: { team1: 0, team2: 0 }, rainbows: { team1: 0, team2: 0 }
        };
    };
    /** Every seat's bid and every card of the hand made by its human (or not, for `bots`). */
    const moves = (t, { bots = [], botCard = [] } = {}) => {
        for (const p of [1, 2, 3, 4]) badges.noteBid(t, p, !bots.includes(p), { key: `b${p}`, bid: '1' });
        for (const p of [1, 2, 3, 4]) badges.notePlay(t, p, !botCard.includes(p), { key: `c${p}`, card: card('2c') });
    };
    // seat 3 bid 4 and took 2; its partner (1) bid 3 and took 6: team 1 made 7 of 7, seat 3 carried
    const CARRIED = () => hand(['3', '3', '4', '2'], [6, 3, 2, 2], 13);
    const of = (track, pos) => badges.gameBadges({ score: { team1: 100, team2: 50 }, badgeTrack: track })[pos];

    test('the catalog entry, after Faultless in the toast\'s order (Table for One follows it)', () => {
        expect(badges.BADGE_IDS.at(-2)).toBe('life-raft');
        expect(badges.publicBadge('life-raft')).toEqual({ id: 'life-raft', name: 'Life Raft', description: 'Fell short of your bid 3 times in a game, but your partner kept the team afloat.' });
        expect(badges.LIMITS.carriedHands).toBe(3);
        expect(badges.anyBucket('life-raft')).toBe(false);
    });

    test('carriedSeats: which seats a hand carried', () => {
        expect(badges.carriedSeats(CARRIED())).toEqual([3]);
        // both teams: seat 2 short (bid 4, took 1) with 4 over (bid 1, took 5)
        expect(badges.carriedSeats(hand(['3', '4', '4', '1'], [5, 1, 2, 5]))).toEqual([2, 3]);
        // a SET team is the fault lines' case, never this one
        expect(badges.carriedSeats(hand(['3', '3', '5', '2'], [5, 3, 2, 3]))).toEqual([]);
        // the partner exactly on their bid: made only by the cap (7 + 7 on 13), nobody took extra
        expect(badges.carriedSeats(hand(['7', '0', '7', '0'], [7, 0, 6, 0]))).toEqual([]);
        // a 0 bid can never be short; its partner over a 0 bid is not carried either
        expect(badges.carriedSeats(hand(['0', '0', '3', '0'], [4, 3, 3, 3]))).toEqual([]);
        // a team with a bore (either seat) never counts: its contract was the whole hand
        expect(badges.carriedSeats(hand(['B', '0', '2', '0'], [4, 0, 0, 0], 4))).toEqual([]);
        expect(badges.carriedSeats(hand(['2', '0', 'B', '0'], [4, 0, 0, 0], 4))).toEqual([]);
        // nothing to read: none
        expect(badges.carriedSeats({})).toEqual([]);
        expect(badges.carriedSeats(undefined)).toEqual([]);
    });

    test('3 carried hands in one game earn it; 2 are not enough', () => {
        const t = badges.newTrack();
        for (let i = 0; i < 2; i++) { moves(t); badges.noteHandScored(t, CARRIED()); }
        expect(t.byPos[3].cr).toBe(2);
        expect(of(t, 3)).not.toContain('life-raft');
        moves(t);
        badges.noteHandScored(t, CARRIED());
        expect(t.byPos[3].cr).toBe(3);
        expect(of(t, 3)).toContain('life-raft');
        // only the carried seat: never its partner, never the other team
        for (const pos of [1, 2, 4]) expect(of(t, pos)).not.toContain('life-raft');
    });

    test('a set team does not count, however short', () => {
        const t = badges.newTrack();
        for (let i = 0; i < 5; i++) { moves(t); badges.noteHandScored(t, hand(['3', '3', '5', '2'], [5, 3, 2, 3])); }
        expect(t.byPos[3].cr).toBe(0);
        expect(of(t, 3)).not.toContain('life-raft');
    });

    test('a bid or a card a bot made (lazy, AFK, resign) counts nothing for that hand (owner 2026-11-25)', () => {
        const t = badges.newTrack();
        moves(t, { bots: [3] });                // a bot's bid
        badges.noteHandScored(t, CARRIED());
        moves(t, { botCard: [3] });             // the human's bid, a bot's card
        badges.noteHandScored(t, CARRIED());
        expect(t.byPos[3].cr).toBe(0);
        moves(t);                               // the next hand is all the human's again
        badges.noteHandScored(t, CARRIED());
        expect(t.byPos[3].cr).toBe(1);
        expect(of(t, 3)).not.toContain('life-raft');
        // the partner's bot does not take it from the carried seat
        moves(t, { bots: [1], botCard: [1] });
        badges.noteHandScored(t, CARRIED());
        expect(t.byPos[3].cr).toBe(2);
    });

    test('the tracker fields round-trip; a doc without them reads 0 (under-awards, never wrongly); Get Your Bid earns none', () => {
        const t = badges.newTrack();
        for (let i = 0; i < 3; i++) { moves(t); badges.noteHandScored(t, CARRIED()); }
        const back = badges.normalizeTrack(JSON.parse(JSON.stringify(t)));
        expect(back).toEqual(t);
        expect(back.byPos[3]).toMatchObject({ hh: 1, cr: 3 });
        const old = JSON.parse(JSON.stringify(t));
        for (const p of [1, 2, 3, 4]) { delete old.byPos[p].hh; delete old.byPos[p].cr; }
        expect(badges.normalizeTrack(old).byPos[3]).toMatchObject({ hh: 0, cr: 0 });
        const bad = JSON.parse(JSON.stringify(t));
        bad.byPos[3].cr = 'lots';
        bad.byPos[3].hh = true;
        expect(badges.normalizeTrack(bad).byPos[3]).toMatchObject({ hh: 0, cr: 0 });
        expect(badges.gameBadges({ mode: 'gyb', badgeTrack: t })[3]).toEqual([]);
    });
});

describe('Table for One (owner 2026-12-05): 100 solo games with three bots', () => {
    /** A finished game's seats as soloBotSeat reads them: 'h' human, 'l' lazy, 'r' resign bot, 'b' native bot. */
    const table = (kinds, extra = {}) => {
        const seats = [...kinds].map((k, i) => ({
            position: i + 1,
            controller: { h: 'human', l: 'lazyBot', r: 'resignBot', b: 'bot' }[k],
            ownerUsername: k === 'b' ? null : `P${i + 1}`
        }));
        return { seat: (pos) => seats[pos - 1], ...extra };
    };

    test('the catalog entry, last, and its lifetime count in any stats bucket', () => {
        expect(badges.BADGE_IDS[badges.BADGE_IDS.length - 1]).toBe('table-for-one');
        expect(badges.publicBadge('table-for-one')).toEqual({ id: 'table-for-one', name: 'Table for One', description: 'Played 100 solo games against three bots.' });
        expect(badges.LIFETIME_COUNTS.find((c) => c.key === 'soloGames')).toEqual({ key: 'soloGames', badge: 'table-for-one', need: 100, anyBucket: true });
        const keys = (bucket, human) => badges.seatLifetimeCounts(bucket, human).map((c) => c.key);
        expect(keys('botStats', false)).toEqual(['soloGames']);
        expect(keys('stats', false)).toEqual(['helpTaken', 'helpIgnored', 'soloGames']);
        expect(keys('stats', true)).toEqual(['overtrumped', 'helpTaken', 'helpIgnored', 'faultless', 'soloGames']);
        // Graduate stays the one any-bucket badge of a single game
        expect(badges.ANY_BUCKET_BADGES).toEqual(['graduate']);
    });

    test('soloBotSeat: one owner and three native bots, at any seat', () => {
        expect(badges.soloBotSeat(table('hbbb'))).toBe(1);
        expect(badges.soloBotSeat(table('bbhb'))).toBe(3);
        // the player's own seat lazy (AFK, /lazy, idle-replaced) is still their solo game
        expect(badges.soloBotSeat(table('bblb'))).toBe(3);
        // a second human, whatever played their seat at the end
        expect(badges.soloBotSeat(table('hbhb'))).toBeNull();
        expect(badges.soloBotSeat(table('hbrb'))).toBeNull();
        expect(badges.soloBotSeat(table('hblb'))).toBeNull();
        expect(badges.soloBotSeat(table('hhhh'))).toBeNull();
        // no human at all (the ambient game), Get Your Bid, no seats
        expect(badges.soloBotSeat(table('bbbb'))).toBeNull();
        expect(badges.soloBotSeat(table('hbbb', { mode: 'gyb' }))).toBeNull();
        expect(badges.soloBotSeat({ seat: () => null })).toBeNull();
        expect(badges.soloBotSeat(null)).toBeNull();
    });

    test('lifetimeCounts gives the solo player 1, with or without a tracker; nobody in any other game', () => {
        expect(badges.lifetimeCounts(table('bhbb', { badgeTrack: badges.newTrack() })).soloGames).toEqual({ 2: 1 });
        expect(badges.lifetimeCounts(table('bhbb', { badgeTrack: null })).soloGames).toEqual({ 2: 1 });
        expect(badges.lifetimeCounts(table('hbhb', { badgeTrack: badges.newTrack() })).soloGames).toEqual({});
        expect(badges.lifetimeCounts(table('hhhh', { badgeTrack: badges.newTrack() })).soloGames).toEqual({});
        // never a badge of the game itself: it is a lifetime count
        expect(Object.values(badges.gameBadges({ ...game(), ...table('hbbb') })).flat()).not.toContain('table-for-one');
    });

    test('soloRecordName: the one human of a bot-game record with three bot personas', () => {
        const rec = (t1, t2, b1, b2, extra = {}) => ({ withBots: true, team1Players: t1, team2Players: t2, team1Bots: b1, team2Bots: b2, ...extra });
        expect(badges.soloRecordName(rec(['Ann'], [], ['🤖 Mary'], ['🤖 Mike', '🤖 Zach']))).toBe('Ann');
        expect(badges.soloRecordName(rec([], ['Ben'], ['🤖 Mary', '🤖 Mike'], ['🤖 Zach']))).toBe('Ben');
        expect(badges.soloRecordName(rec(['Ann'], ['Ben'], ['🤖 Mary'], ['🤖 Mike']))).toBeNull();
        expect(badges.soloRecordName(rec(['Ann', 'Cat'], [], [], ['🤖 Mike', '🤖 Zach']))).toBeNull();
        expect(badges.soloRecordName(rec(['Ann'], [], ['🤖 Mary'], ['🤖 Mike', '🤖 Zach'], { withBots: false }))).toBeNull();
        expect(badges.soloRecordName({ team1Players: ['Ann'], team2Players: [] })).toBeNull();
        expect(badges.soloRecordName(rec(['[deleted]'], [], ['🤖 Mary'], ['🤖 Mike', '🤖 Zach']))).toBe('[deleted]');
    });
});
