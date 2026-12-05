/**
 * Badges backfill (owner 2026-11-25: "assign 500 and 400 to players Records
 * confirm have scored that high. Also Felted"): the badges the stored data
 * proves a player already earned before badges existed.
 *
 *   five-hundred / four-hundred / felted   from the game records, for
 *       each player whose seat went to the human bucket (teamNScore and
 *       teamNPlayers, or statsDeltas.names for a team with one such seat;
 *       500 also earns 400), dated by the first game that earned each;
 *   chemistry   20 game records with the same partner on one team where
 *       BOTH partners' seats went to the human bucket, dated by the 20th
 *       (the live rule, badgeAwards.gamesTogether);
 *   century     users.stats.gamesPlayed >= 100 (the human bucket), dated
 *       when the backfill runs (the 100th game is not recorded as such);
 *   life-raft   (owner 2026-12-04) a record with both the scorecard and
 *       the play history (`scorecard` and `plays`, games since 2026-11-28)
 *       holds each hand's bids and tricks and which bids and cards a bot
 *       made, so a seat in the human bucket that was carried 3 times in
 *       one game (badges.carriedSeats, the live rule) with its own bid and
 *       every card of those hands the human's earns it, dated by that
 *       game. A hand missing from the history, or a record without one,
 *       counts nothing (it under-awards, never wrongly).
 *   table-for-one   (owner 2026-12-05) the bot-game records (withBots,
 *       since 2026-11-13) with exactly one human in teamNPlayers and three
 *       bot personas in teamNBots (badges.soloRecordName, the live rule
 *       badges.soloBotSeat on a record) are the player's solo games: the
 *       plan raises users.badgeProgress.soloGames to that count where it is
 *       lower ($max: never down, so running it twice, or after games the
 *       live path already counted, counts nothing twice; a game ending
 *       while it runs can at worst be missed by one), and a player with 100
 *       of them earns the badge, dated by the 100th. A record still pending
 *       for the player that carries its own count (statsDeltas.soloGames)
 *       is left to the live path, which adds it when it applies.
 *
 * Nothing else can be backfilled: the other badges need what happened
 * inside a game, which no record holds. A seat counts by the stats'
 * bucket (badges.recordSeatCounts: statsDeltas.bucket / bucketByPosition,
 * a record from before statsDeltas by withBots), so a bot game or a seat
 * /help moved never counts and an opponent's /help win does not take the
 * game from the other team; '[deleted]' and names with no live account are
 * skipped, and a badge a player already has is left as it is (its date
 * too). plan() only reads; apply() writes each award with the guarded
 * $push the game end uses (`badges.id: {$ne: id}`), so running it twice,
 * or while games end, awards nothing twice. Used by
 * scripts/backfill-badges.js.
 */

'use strict';

const { LIMITS, isBadgeId, recordSeatCounts, carriedSeats, soloRecordName } = require('../game/badges');
const { decodePlays } = require('../game/playHistory');
const { DELETED_NAME } = require('./nameHold');

const RECORD_PROJECTION = {
    _id: 0, gameId: 1, completedAt: 1, withBots: 1, team1Score: 1, team2Score: 1, team1Players: 1, team2Players: 1,
    'statsDeltas.bucket': 1, 'statsDeltas.bucketByPosition': 1, 'statsDeltas.names': 1, scorecard: 1, plays: 1
};
const SOLO_PROJECTION = {
    _id: 0, gameId: 1, completedAt: 1, withBots: 1, team1Players: 1, team2Players: 1, team1Bots: 1, team2Bots: 1,
    'statsDeltas.soloGames': 1, statsPending: 1
};
const TEAM_SEATS = Object.freeze({ 1: [1, 3], 2: [2, 4] });
const isName = (v) => typeof v === 'string' && v.length > 0 && v !== DELETED_NAME;
const timeOf = (r) => (r.completedAt instanceof Date ? r.completedAt.getTime() : 0);

/** The badges one team's final score proves. */
function scoreBadges(score) {
    if (typeof score !== 'number' || !Number.isFinite(score)) return [];
    const ids = [];
    if (score >= LIMITS.fiveHundred) ids.push('five-hundred');
    if (score >= LIMITS.fourHundred) ids.push('four-hundred');
    if (score < 0) ids.push('felted');
    return ids;
}

/**
 * The seats one stored game carried at least LIMITS.carriedHands times
 * (Life Raft), from its scorecard rows and its play history: a hand counts
 * for a seat only when the history has it and marks neither the seat's bid
 * nor any of its cards as a bot's (or the bid clock's). Every seat, whatever
 * its bucket (the caller filters).
 * @param {{scorecard?: Array, plays?: Object}} record
 * @returns {number[]} positions
 */
function lifeRaftSeats(record) {
    const rows = Array.isArray(record?.scorecard) ? record.scorecard : [];
    const hands = rows.length > 0 ? decodePlays(record.plays) : null;
    if (!hands) return [];
    const byNo = new Map(hands.map((h) => [h.handNo, h]));
    const carried = { 1: 0, 2: 0, 3: 0, 4: 0 };
    for (const row of rows) {
        const hand = byNo.get(row?.handNo);
        if (!hand || !Array.isArray(row.bids) || row.bids.length !== 4 || !Array.isArray(row.took) || row.took.length !== 4) continue;
        const handTricks = { 1: row.took[0], 2: row.took[1], 3: row.took[2], 4: row.took[3] };
        const tricks = { team1: row.took[0] + row.took[2], team2: row.took[1] + row.took[3] };
        // the team bid as GameState.recordBid totals it: capped at the hand
        // (a bore team never counts, so its total does not matter here)
        const cap = (a, b) => Math.min((parseInt(a, 10) || 0) + (parseInt(b, 10) || 0), Number(row.handSize) || 13);
        const bids = { team1: cap(row.bids[0], row.bids[2]), team2: cap(row.bids[1], row.bids[3]) };
        for (const pos of carriedSeats({ playerBids: row.bids, bids, tricks, handTricks })) {
            const botMade = hand.botBids.includes(pos) || hand.timeoutBids.includes(pos) || hand.tricks.some((t) => t.auto.includes(pos));
            if (!botMade) carried[pos]++;
        }
    }
    return [1, 2, 3, 4].filter((pos) => carried[pos] >= LIMITS.carriedHands);
}

/**
 * Each player's solo games in the records (Table for One), oldest first.
 * A record still pending for the player that carries its own count is left
 * to the live path (applyPendingStats adds it).
 * @returns {Promise<{records: number, byName: Map<string, Array<{at: Date|null, gameId: string}>>}>}
 */
async function soloGames(gameRecords) {
    const records = await gameRecords.find({ withBots: true }, { projection: SOLO_PROJECTION }).toArray();
    records.sort((a, b) => timeOf(a) - timeOf(b));
    const byName = new Map();
    let solo = 0;
    for (const record of records) {
        const username = soloRecordName(record);
        if (!isName(username)) continue;
        solo++;
        const pending = Array.isArray(record.statsPending) && record.statsPending.some((e) => e?.username === username);
        if (pending && record.statsDeltas?.soloGames) continue;
        if (!byName.has(username)) byName.set(username, []);
        byName.get(username).push({ at: record.completedAt instanceof Date ? record.completedAt : null, gameId: record.gameId });
    }
    return { records: solo, byName };
}

/**
 * What the backfill would award. Reads only.
 * @param {{users: Collection, gameRecords: Collection}} db
 * @param {{now?: Date}} [opts]
 * @returns {Promise<{records: number, soloRecords: number, players: number,
 *   awards: Array<{username, id, at, gameId?}>, progress: Array<{username, soloGames, before}>, skipped: string[]}>}
 *   progress: the players whose users.badgeProgress.soloGames goes up
 */
async function plan(db, { now = new Date() } = {}) {
    // A whole bot game never counts (both filters are what recordSeatCounts
    // says for every seat of it); the rest are decided seat by seat
    const records = await db.gameRecords.find(
        { 'statsDeltas.bucket': { $ne: 'botStats' }, $or: [{ statsDeltas: { $exists: true } }, { withBots: { $ne: true } }] },
        { projection: RECORD_PROJECTION }
    ).toArray();
    records.sort((a, b) => timeOf(a) - timeOf(b));

    // username -> badge id -> {at, gameId}: the first game that earned it
    const earned = new Map();
    const skipped = [];
    const note = (username, id, record) => {
        if (!earned.has(username)) earned.set(username, new Map());
        const mine = earned.get(username);
        if (!mine.has(id)) mine.set(id, { at: record.completedAt instanceof Date ? record.completedAt : now, gameId: record.gameId });
    };
    const together = new Map();
    for (const record of records) {
        for (const n of [1, 2]) {
            const counting = TEAM_SEATS[n].filter((pos) => recordSeatCounts(record, pos));
            if (counting.length === 0) continue;
            const team = Array.isArray(record[`team${n}Players`]) ? record[`team${n}Players`] : [];
            // One seat of the two: its own name (statsDeltas.names), never
            // the partner whose seat /help moved
            const names = counting.length === 2 ? team : [record.statsDeltas?.names?.[counting[0]]];
            const players = [...new Set(names.filter(isName))];
            for (const id of scoreBadges(record[`team${n}Score`])) for (const username of players) note(username, id, record);
            if (counting.length === 2 && players.length === 2) {
                const key = JSON.stringify([...players].sort());
                const games = (together.get(key) || 0) + 1;
                together.set(key, games);
                if (games === LIMITS.chemistryGames) for (const username of players) note(username, 'chemistry', record);
            }
        }
        for (const pos of lifeRaftSeats(record)) {
            const username = record.statsDeltas?.names?.[pos];
            if (recordSeatCounts(record, pos) && isName(username)) note(username, 'life-raft', record);
        }
    }

    // Table for One: each player's solo games, the 100th dates the badge
    const solo = await soloGames(db.gameRecords);
    for (const [username, games] of solo.byName) {
        if (games.length >= LIMITS.soloGames) {
            const hundredth = games[LIMITS.soloGames - 1];
            note(username, 'table-for-one', { completedAt: hundredth.at || now, gameId: hundredth.gameId });
        }
    }

    const users = await db.users.find(
        { mergedInto: { $exists: false } },
        { projection: { username: 1, badges: 1, 'stats.gamesPlayed': 1, 'badgeProgress.soloGames': 1 } }
    ).toArray();
    const byName = new Map(users.filter((u) => isName(u.username)).map((u) => [u.username, u]));
    for (const u of byName.values()) {
        if ((u.stats?.gamesPlayed || 0) >= LIMITS.centuryGames) note(u.username, 'century', { completedAt: now });
    }
    const progress = [];
    for (const [username, games] of solo.byName) {
        const user = byName.get(username);
        const before = Number.isSafeInteger(user?.badgeProgress?.soloGames) ? user.badgeProgress.soloGames : 0;
        if (user && games.length > before) progress.push({ username, soloGames: games.length, before });
        else if (!user && !earned.has(username)) skipped.push(username);
    }
    progress.sort((a, b) => a.username.localeCompare(b.username));

    const awards = [];
    for (const [username, mine] of earned) {
        const user = byName.get(username);
        if (!user) {
            skipped.push(username);
            continue;
        }
        const has = new Set((Array.isArray(user.badges) ? user.badges : []).map((b) => b?.id));
        for (const [id, { at, gameId }] of mine) {
            if (!isBadgeId(id) || has.has(id)) continue;
            const award = { username, id, at };
            if (typeof gameId === 'string') award.gameId = gameId;
            awards.push(award);
        }
    }
    awards.sort((a, b) => a.username.localeCompare(b.username) || a.id.localeCompare(b.id));
    return { records: records.length, soloRecords: solo.records, players: byName.size, awards, progress, skipped: [...new Set(skipped)].sort() };
}

/**
 * Write a plan's awards and its solo-game counts (each a $max, so a count
 * the live path has meanwhile passed is left as it is).
 * @returns {Promise<{awarded: number, already: number, counted: number}>}
 */
async function apply(db, awards, progress = []) {
    const out = { awarded: 0, already: 0, counted: 0 };
    for (const { username, soloGames: n } of progress) {
        const res = await db.users.updateOne(
            { username, mergedInto: { $exists: false } },
            { $max: { 'badgeProgress.soloGames': n } }
        );
        if (res?.modifiedCount > 0) out.counted++;
    }
    for (const { username, id, at, gameId } of awards) {
        const entry = { id, at, backfilled: true };
        if (gameId) entry.gameId = gameId;
        const res = await db.users.updateOne(
            { username, mergedInto: { $exists: false }, 'badges.id': { $ne: id } },
            { $push: { badges: entry } }
        );
        if (res?.modifiedCount > 0) out.awarded++;
        else out.already++;
    }
    return out;
}

module.exports = { plan, apply, scoreBadges, lifeRaftSeats, soloGames };
