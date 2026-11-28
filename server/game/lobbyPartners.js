/**
 * Rotate partners (owner 2026-11-28): a regular lobby's host option, off by
 * default, that gives each game in the lobby the pairing played least
 * recently there. Pure: no I/O, no emits; the tie-break's randomness is
 * injectable (`rng`, default Math.random).
 *
 * A lobby keeps the pairings of the games played in it (`history`, oldest
 * first), even while the option is off. Players are identity keys (`keyOf`:
 * `user:<username>` for a human, the lobby bot's stable key for a bot).
 * One history entry is one game's teams, two pairs of keys.
 *
 * With four players there are exactly three pairings. With the option on, a
 * game's partners are the pairing whose last game in the history is the
 * oldest (one never played counts as older than any), ties at random. So
 * turning it on after game 1 gives game 2 new partners and game 3 the
 * remaining pairing, then it cycles. With no history (the first game, or
 * the option on from the start) there is nothing to rotate from: a normal
 * draw (null). When the set of four players changes (someone left or
 * joined; a bot counts by its key), the history before the change is
 * forgotten (`run`), so the next game is a normal draw again.
 *
 * The plan only sets the teams. The draw still runs, honestly, and decides
 * the seats and who deals first (rules.seatPlannedTeams, as at a tournament
 * table: GameState.drawTeams). server/CLAUDE.md, Lobby seats ("Rotate
 * partners").
 */

'use strict';

/** The history kept per lobby: three pairings cycle, so a few games is plenty. */
const MAX_HISTORY = 6;

/** A human's key; a bot's is its lobby key (GameManager.lobbyBotKey). */
function userKey(username) {
    return `user:${username}`;
}

const setKey = (keys) => [...keys].sort().join('\n');

/** Is `teams` two pairs of four distinct non-empty string keys? */
function validTeams(teams) {
    if (!Array.isArray(teams) || teams.length !== 2) return false;
    if (!teams.every((t) => Array.isArray(t) && t.length === 2 && t.every((k) => typeof k === 'string' && k))) return false;
    return new Set(teams.flat()).size === 4;
}

/** A pairing's canonical form: each pair sorted, then the pairs sorted. */
function pairingKey(teams) {
    return teams.map((t) => [...t].sort().join('&')).sort().join('|');
}

/**
 * The three pairings of four keys, in a fixed order (the keys sorted:
 * a with b, a with c, a with d).
 * @param {string[]} keys - four distinct keys
 * @returns {Array<Array<string[]>>}
 */
function pairingsOf(keys) {
    const [a, b, c, d] = [...keys].sort();
    return [
        [[a, b], [c, d]],
        [[a, c], [b, d]],
        [[a, d], [b, c]],
    ];
}

/** A history list that can be read: the valid entries, oldest first. */
function normalizeHistory(history) {
    return (Array.isArray(history) ? history : [])
        .filter(validTeams)
        .map((t) => t.map((p) => [...p]))
        .slice(-MAX_HISTORY);
}

/**
 * The games since the player set last changed, if the latest one had
 * exactly `keys`' players; [] otherwise (the set changed since: a reset).
 * @param {Array} history
 * @param {string[]} keys
 */
function run(history, keys) {
    const list = normalizeHistory(history);
    if (!Array.isArray(keys) || keys.length !== 4 || new Set(keys).size !== 4) return [];
    const want = setKey(keys);
    let i = list.length;
    while (i > 0 && setKey(list[i - 1].flat()) === want) i--;
    return list.slice(i);
}

/**
 * The teams for the next game, or null for a normal draw.
 * @param {Object} opts
 * @param {boolean} opts.on - the lobby's option
 * @param {Array} opts.history - the lobby's games, oldest first
 * @param {string[]} opts.keys - the four players of the next game
 * @param {() => number} [opts.rng=Math.random] - the tie-break
 * @returns {Array<string[]>|null} two pairs of keys
 */
function planTeams({ on, history, keys, rng = Math.random } = {}) {
    if (!on) return null;
    const games = run(history, keys);
    if (games.length === 0) return null;
    // the index of each pairing's last game (-1: never played)
    const last = new Map();
    games.forEach((t, i) => last.set(pairingKey(t), i));
    const options = pairingsOf(keys).map((teams) => ({ teams, at: last.has(pairingKey(teams)) ? last.get(pairingKey(teams)) : -1 }));
    const oldest = Math.min(...options.map((o) => o.at));
    const ties = options.filter((o) => o.at === oldest);
    const r = Number(rng());
    const pick = ties[Math.min(ties.length - 1, Math.max(0, Math.floor((Number.isFinite(r) ? r : 0) * ties.length)))];
    return pick.teams.map((t) => [...t]);
}

/**
 * The history after a game with `teams`: a game with another set of
 * players forgets the games before it (the reset), and at most
 * MAX_HISTORY games are kept.
 * @returns {Array} a new list
 */
function record(history, teams) {
    if (!validTeams(teams)) return normalizeHistory(history);
    const keys = teams.flat();
    return [...run(history, keys), teams.map((t) => [...t])].slice(-MAX_HISTORY);
}

module.exports = {
    MAX_HISTORY,
    userKey,
    validTeams,
    pairingKey,
    pairingsOf,
    normalizeHistory,
    run,
    planTeams,
    record,
};
