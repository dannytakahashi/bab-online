/**
 * Does the skill rating measure skill? Two owner-run checks on bot games,
 * where the true strength can be measured by playing.
 *
 *   node server/game/rating/sim/ratingCheck.js spread [--games 2000] [--workers 8]
 *     fits grade.js WIN_SPREAD: games between four Marys, and for each hand
 *     the spread that best tells who went on to win from the lead after it
 *
 *   node server/game/rating/sim/ratingCheck.js player --player legacy
 *        [--partner mary] [--games 300] [--graded 100] [--workers 8]
 *     one seat plays as --player, Marys in the other three. Prints how much
 *     more often that seat's team really wins than with a fourth Mary on the
 *     same cards (--games), and what the grader says of the first --graded
 *     of them. They should agree. Players: mary, sharon, danny, mike, legacy
 *     (sim/legacyStrategy.js), sloppy:<p> (a random legal card with chance
 *     p), overbid / underbid (one more / less than Mary on half the hands;
 *     overbid:<p> with chance p), wary (one less than Mary when the partner
 *     has already bid). --partner gives the seat across from it one of these
 *     too, in both games: does a weak partner move a rating?
 *
 * Results so far: server/game/bot/sim/README.md "Skill rating".
 */

'use strict';

const { Worker, isMainThread, parentPort } = require('worker_threads');
const rules = require('../../rules');
const cardMemory = require('../../bot/cardMemory');
const { mulberry32 } = require('../../bot/playSearch');
const { encodeCard } = require('../../playHistory');
const strategy = require('../../bot/BotStrategy');
const legacy = require('../../bot/sim/legacyStrategy');
const { startHand, applyMove, maryMove, teamOf, RULES_ONLY } = require('../replay');
const { DECK } = require('../worlds');
const { gradeRecord, WIN_SPREAD } = require('../grade');

const REST = (hand) => rules.HAND_PROGRESSION.slice(rules.HAND_PROGRESSION.indexOf(hand) + 1);

function legalCards(s) {
    const trick = { leadCard: s.leadCard, isLeading: s.tableCount === 0, trump: s.trump, trumpBroken: s.trumpBroken, position: s.turn, leadPosition: s.lead };
    return s.hands[s.turn].filter((c) => rules.isLegalPlay(c, s.hands[s.turn], trick));
}

/** The move of `player` for the seat on turn. */
function playerMove(s, player, random) {
    const [kind, arg] = player.split(':');
    if (kind === 'sloppy') {
        if (s.stage === 'bid' || random() >= Number(arg)) return maryMove(s);
        const legal = legalCards(s);
        return legal[Math.floor(random() * legal.length)];
    }
    if (kind === 'overbid' || kind === 'underbid' || kind === 'wary') {
        const mary = maryMove(s);
        if (s.stage !== 'bid' || String(mary).includes('B')) return mary;
        if (kind === 'wary' ? s.bids[(s.turn + 1) % 4] === undefined : random() < 1 - Number(arg || 0.5)) return mary;
        const bid = String(Number(mary) + (kind === 'overbid' ? 1 : -1));
        return Number(bid) >= 0 && rules.isValidBid(bid, s.bids, s.handSize) ? bid : mary;
    }
    if (kind === 'mary') return maryMove(s);
    const from = kind === 'legacy' ? legacy : strategy;
    const persona = kind === 'legacy' ? 'mary' : kind;
    const memory = cardMemory.getMemorySnapshot(s.memory);
    const own = teamOf(s.turn) - 1;
    if (s.stage === 'bid') {
        const bid = String(from.calculateOptimalBid(s.hands[s.turn].slice(), s.trump, s.turn, s.bids.slice(), s.handSize, memory,
            { teamScore: s.score[own], oppScore: s.score[1 - own], currentHandSize: s.handSize }, persona, [])).toUpperCase();
        return rules.isValidBid(bid, s.bids, s.handSize) ? bid : rules.safeBid(s.bids);
    }
    const leading = s.tableCount === 0;
    const card = from.selectOptimalCard(s.hands[s.turn].slice(), s.table.slice(), leading ? null : s.leadCard, leading ? null : s.lead,
        s.trump, s.trumpBroken, s.turn, memory, s.handSize,
        { playerBids: s.bids, bids: s.teamBids, tricks: { ...s.tricks }, team1Mult: s.mult[0], team2Mult: s.mult[1] }, persona);
    return legalCards(s).find((c) => card && c.suit === card.suit && c.rank === card.rank) || legalCards(s)[0];
}

/** One game on the cards of `seed`, as a gameRecords document (the grader's input), with `player` at `seat` and `partner` across. */
function playGame(seed, seat, player, quick = false, partner = 'mary') {
    const random = mulberry32((seed * 7919 + 17) | 0);
    const partnerRandom = mulberry32((seed * 6101 + 29) | 0);
    const across = ((seat + 1) % 4) + 1;
    let dealer = 1 + (seed % 4);
    let score = [0, 0];
    const rec = { gameId: `sim${seed}`, plays: { v: 1, help: 1, hands: [] }, scorecard: [], leads: [] };
    for (const handSize of rules.HAND_PROGRESSION) {
        for (let redeal = 0; ; redeal++) {
            const deal = mulberry32((seed * 1000003 + handSize * 101 + redeal) | 0);
            const deck = DECK.slice();
            for (let i = deck.length - 1; i > 0; i--) {
                const j = Math.floor(deal() * (i + 1));
                [deck[i], deck[j]] = [deck[j], deck[i]];
            }
            const hands = {};
            for (const p of [1, 2, 3, 4]) hands[p] = deck.slice((p - 1) * handSize, p * handSize);
            const s = startHand({ handSize, trump: deck[4 * handSize], dealer, hands, score });
            let tricks = '';
            let trick = [];
            while (!s.points) {
                const p = s.turn;
                const bidding = s.stage === 'bid';
                let move;
                if (p === seat) move = playerMove(s, player, random);
                else if (p === across && partner !== 'mary') move = playerMove(s, partner, partnerRandom);
                else move = maryMove(s, quick ? RULES_ONLY : undefined);
                const lead = s.lead;
                applyMove(s, move);
                if (bidding) continue;
                trick[p - 1] = encodeCard(move);
                if (trick.filter(Boolean).length < 4) continue;
                tricks += `${lead}${s.lead}${trick.join('')}0`; // the winner leads next
                trick = [];
            }
            if (!s.teamBids.team1 && !s.teamBids.team2) continue;
            score = [score[0] + s.points[0], score[1] + s.points[1]];
            // The grader grades every move the record calls a person's: here the seat's alone
            const others = [1, 2, 3, 4].filter((p) => p !== seat);
            const mask = others.reduce((m, p) => m | (1 << (p - 1)), 0).toString(16);
            rec.plays.hands.push({ n: handSize, t: tricks.replace(/(.{10})./g, `$1${mask}`), bm: Object.fromEntries(others.map((p) => [p, 'b'])) });
            rec.scorecard.push({ handNo: handSize, handSize, trump: s.trump, dealer, bids: s.bids.slice(), points: s.points, scores: score });
            rec.leads.push(score[0] - score[1]);
            break;
        }
        dealer = (dealer % 4) + 1;
    }
    return rec;
}

const won = (lead, seat) => (lead === 0 ? 0.5 : (lead > 0) === (seat % 2 === 1) ? 1 : 0);

function job({ mode, seed, player, partner, graded }) {
    if (mode === 'spread') return { leads: playGame(seed, 1, 'mary').leads };
    const seat = 1 + (Math.floor(seed / 4) % 4);
    const rec = playGame(seed, seat, player, false, partner);
    const base = playGame(seed, seat, 'mary', false, partner);
    const out = { real: won(rec.leads.at(-1), seat) - won(base.leads.at(-1), seat), base: won(base.leads.at(-1), seat) };
    if (graded) {
        const r = gradeRecord(rec);
        if (!r) throw new Error(`game ${seed} does not replay`);
        Object.assign(out, r.seats[seat]);
    }
    return out;
}

const mean = (a) => a.reduce((x, y) => x + y, 0) / a.length;
const spreadOf = (a) => Math.sqrt(mean(a.map((x) => (x - mean(a)) ** 2)));

function report(mode, { player, partner }, results) {
    if (mode === 'spread') {
        const normal = (x) => 0.5 * (1 + Math.sign(x) * Math.sqrt(1 - Math.exp((-2 * x * x) / Math.PI)));
        for (const [i, hand] of rules.HAND_PROGRESSION.slice(0, -1).entries()) {
            let best = null;
            for (let spread = 20; spread <= 200; spread += 2) {
                const fit = results.reduce((sum, { leads }) => {
                    const p = Math.min(1 - 1e-6, Math.max(1e-6, normal(leads[i] / spread)));
                    const end = leads.at(-1);
                    return sum + (end > 0 ? Math.log(p) : end < 0 ? Math.log(1 - p) : 0);
                }, 0);
                if (!best || fit > best.fit) best = { spread, fit };
            }
            console.log(`after the ${hand}: spread ${best.spread} (now ${WIN_SPREAD[hand]}), ${REST(hand).length} hands to come`);
        }
        return;
    }
    const pct = (a) => `${(100 * mean(a)).toFixed(1)} ±${((196 * spreadOf(a)) / Math.sqrt(a.length)).toFixed(1)}`;
    const graded = results.filter((r) => r.w !== undefined).map((r) => r.w);
    const beside = partner === 'mary' ? '' : ` beside ${partner} (where Mary wins ${pct(results.map((r) => r.base))})`;
    console.log(`${player}${beside}: really wins ${pct(results.map((r) => r.real))} of 100 games more than Mary (${results.length} games);`
        + ` graded ${graded.length ? pct(graded) : '-'} (${graded.length} games, spread of one game ${(100 * spreadOf(graded)).toFixed(1)})`);
}

function main() {
    const [mode, ...rest] = process.argv.slice(2);
    const opt = { player: 'legacy', partner: 'mary', games: mode === 'spread' ? 2000 : 300, graded: 100, workers: 8 };
    for (let i = 0; i < rest.length; i += 2) opt[rest[i].replace(/^--/, '')] = /^\d+$/.test(rest[i + 1]) ? Number(rest[i + 1]) : rest[i + 1];
    if (!['spread', 'player'].includes(mode)) throw new Error('spread or player');
    const results = [];
    let next = 0;
    for (let w = 0; w < opt.workers; w++) {
        const worker = new Worker(__filename);
        const feed = () => {
            if (next >= opt.games) return worker.terminate();
            worker.postMessage({ mode, seed: ++next, player: opt.player, partner: opt.partner, graded: next <= opt.graded });
            return undefined;
        };
        worker.on('message', (r) => {
            results.push(r);
            if (results.length === opt.games) report(mode, opt, results);
            feed();
        });
        worker.on('error', (error) => { console.error(error); process.exit(1); });
        feed();
    }
}

if (!isMainThread) parentPort.on('message', (m) => parentPort.postMessage(job(m)));
else if (require.main === module) main();

module.exports = { playGame, playerMove };
