/** Scores of missed tournament rounds (missedRoundScore.js, TournamentState.scoreMissedRound). */
'use strict';

const TournamentState = require('../TournamentState');
const { serialize, hydrate } = require('../persist/tournamentCodec');
const { teamScores, middle, drawScore, lowestScore } = require('../missedRoundScore');

/** A tournament after one round; `tables`: [[team 1's score, team 2's], ...], four people each. */
function played(tables) {
    const t = new TournamentState('tid-missed-0000', 'T', 's0', 'p0');
    const names = tables.flatMap((_, i) => [0, 1, 2, 3].map((k) => `p${i * 4 + k}`));
    names.forEach((u, i) => t.addPlayer(`s${i}`, u, null));
    playRound(t, 1, tables);
    return t;
}

function playRound(t, roundNumber, tables, skip = []) {
    t.startRound(roundNumber);
    tables.forEach(([a, b], i) => {
        const gameId = `r${roundNumber}g${i}`;
        const four = [0, 1, 2, 3].map((k) => `p${i * 4 + k}`);
        t.addGameToRound(gameId, four.filter((u) => !skip.includes(u)), 0);
        four.forEach((u, k) => {
            if (skip.includes(u)) return;
            t.recordPlayerRoundScore(u, { roundNumber, gameId, position: k + 1, teamScore: k % 2 ? b : a });
        });
        t.markGameComplete(gameId);
    });
    t.completeRound();
}

function arrive(t, username) {
    t.addPlayer(`late:${username}`, username, null);
    t.scoreRoundsBefore(username);
    return t.scoreboard[username].roundScores;
}

/** Every score a draw can give. */
const possible = (t, round) => {
    const n = middle(teamScores(t.scoreboard, round)).length;
    return Array.from({ length: n }, (_, i) => drawScore(t.scoreboard, round, () => i));
};

describe('the draw', () => {
    test('one score per team, not per player: both partners\' best goes', () => {
        const t = played([[10, 20], [30, 40], [50, 60], [70, 80]]);
        expect(teamScores(t.scoreboard, 1)).toEqual([10, 20, 30, 40, 50, 60, 70, 80]);
        // 20% of 8 teams, rounded: two at each end
        expect(possible(t, 1)).toEqual([30, 40, 50, 60]);
    });

    test.each([
        [0, 0], [1, 0], [2, 0], [3, 1], [4, 1], [6, 1], [8, 2], [10, 2], [12, 2], [14, 3], [20, 4],
    ])('%i teams: %i left out at each end', (n, cut) => {
        const sorted = Array.from({ length: n }, (_, i) => i);
        expect(middle(sorted)).toEqual(sorted.slice(cut, n - cut));
    });

    test('nobody has a score: 0', () => {
        expect(drawScore({}, 1)).toBe(0);
        expect(lowestScore({}, 1)).toBe(0);
    });

    test('scores given for a missed round and those of leavers do not count', () => {
        const t = played([[10, 20], [30, 40]]);
        t.scoreboard.p0.roundDetails[0].left = true;
        t.scoreboard.p2.roundDetails[0].left = true;
        t.scoreboard.p1.roundDetails[0].missed = true;
        expect(teamScores(t.scoreboard, 1)).toEqual([20, 30, 40]);
    });

    test('an aborted table one partner left: the score of the one who stayed', () => {
        for (const leaver of ['p0', 'p2']) {
            const t = played([[90, 20]]);
            Object.assign(t.scoreboard[leaver].roundDetails[0], { left: true, aborted: true, teamScore: 0 });
            expect(teamScores(t.scoreboard, 1)).toEqual([20, 90]);
            expect(lowestScore(t.scoreboard, 1)).toBe(0);
        }
    });

    test('a real draw reaches every middle score and no other', () => {
        const t = played([[10, 20], [30, 40], [50, 60], [70, 80]]);
        const seen = new Set(Array.from({ length: 400 }, () => drawScore(t.scoreboard, 1)));
        expect([...seen].sort()).toEqual([30, 40, 50, 60]);
    });
});

describe('who gets which', () => {
    const TABLES = [[-300, 200], [50, 80], [90, 400]]; // middle: 50, 80, 90, 200

    test('a late arrival: a middle score, drawn once', () => {
        const t = played(TABLES);
        const [score] = arrive(t, 'mona');
        expect([50, 80, 90, 200]).toContain(score);
        expect(t.scoreboard.mona).toMatchObject({ totalScore: score, roundDetails: [{ roundNumber: 1, missed: true }] });
        // Leaving and joining again draws no other
        for (let i = 0; i < 20; i++) {
            t.removePlayer('late:mona');
            expect(arrive(t, 'mona')).toEqual([score]);
        }
    });

    test('somebody who sits a round out: its lowest', () => {
        const t = played(TABLES);
        playRound(t, 2, TABLES, ['p11']);
        expect(t.scoreboard.p11.roundScores).toEqual([400, -300]);
    });

    test('somebody who played, left and is back: the lowest', () => {
        const t = played(TABLES);
        t.removePlayer('s11');
        playRound(t, 2, TABLES, ['p11']);
        expect(arrive(t, 'p11')).toEqual([400, -300]);
    });

    test('arriving between rounds covers the rounds before only: sitting out the next is the lowest', () => {
        const t = played(TABLES);
        arrive(t, 'mona');
        playRound(t, 2, TABLES);
        expect(t.scoreboard.mona.roundScores[1]).toBe(-300);
    });

    test('arriving during a round with no seat in it covers that round too, also across a restore', () => {
        const t = played(TABLES);
        t.startRound(2);
        TABLES.forEach((_, i) => t.addGameToRound(`r2g${i}`, [0, 1, 2, 3].map((k) => `p${i * 4 + k}`), 0));
        arrive(t, 'mona');
        const { tournament } = hydrate(JSON.parse(JSON.stringify(serialize(t, { getGame: () => null }))));
        for (const x of [t, tournament]) {
            expect(x.getPlayerByUsername('mona').lateThrough).toBe(2);
            TABLES.forEach(([a, b], i) => [0, 1, 2, 3].forEach((k) => x.recordPlayerRoundScore(`p${i * 4 + k}`, { roundNumber: 2, gameId: `r2g${i}`, position: k + 1, teamScore: k % 2 ? b : a })));
            x.completeRound();
            expect([50, 80, 90, 200]).toContain(x.scoreboard.mona.roundScores[1]);
        }
    });
});
