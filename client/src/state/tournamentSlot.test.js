import { describe, it, expect } from 'vitest';
import { tournamentSlot, myMark, rowStatus, SLOT } from './tournamentSlot.js';

const P = (username, ready = false, extra = {}) => ({ username, ready, connected: true, isCreator: username === 'ivy', ...extra });
const slot = (o) => tournamentSlot({ phase: 'lobby', me: 'kim', host: 'ivy', players: [P('ivy'), P('kim')], ...o });

describe('the tournament lobby slot (as iOS TournamentLobbySlot)', () => {
  it('no slot: a round, the cut, the results, an unknown phase', () => {
    for (const phase of ['round_active', 'cut', 'complete', 'later', undefined]) expect(slot({ phase: phase ?? null })).toBeNull();
    for (const phase of ['cut', 'complete', 'later']) expect(slot({ phase, isSpectator: true })).toBeNull();
    expect(myMark(null, true)).toBeNull();
  });

  it('a spectator may join until the rounds are over', () => {
    const table = (botCount, status = 'active') => ({ gameId: 'g', humanPlayers: ['kim'], botCount, status });
    const join = (o) => slot({ isSpectator: true, ...o });
    expect(join({})).toEqual({ action: SLOT.JOIN, label: 'Join Tournament', caption: null });
    expect(join({ phase: 'between_rounds' }).caption).toBe("A round you missed gets a random middle score from that round.");
    const round = { phase: 'round_active', currentRound: 2, totalRounds: 4 };
    expect(join(round)).toEqual({ action: SLOT.JOIN, label: 'Join Tournament', caption: null });
    expect(join({ ...round, activeGames: [table(1)] }).caption).toBe("You take over a bot's seat right away.");
    expect(join({ ...round, activeGames: [table(0), table(1, 'complete')] }).caption).toBe('Every seat is taken. You play from the next round.');
    expect(join({ ...round, currentRound: 4, activeGames: [table(0)] }).caption).toBe('Every seat is taken, and this is the last round.');
    expect(myMark(join({}), false)).toBeNull();
  });

  it("a member at no table of the round may take a bot's seat", () => {
    const table = (humanPlayers, botCount, status = 'active') => ({ gameId: 'g', humanPlayers, botCount, status });
    const round = (activeGames) => slot({ phase: 'round_active', activeGames });
    expect(round([table(['max'], 1)])).toEqual({ action: SLOT.SEAT, label: "Take a Bot's Seat", caption: 'You are sitting this round out.' });
    expect(myMark(round([table(['max'], 1)]), false)).toBeNull();
    expect(round([table(['ann', 'hal', 'jon', 'max'], 0)])).toBeNull();
    expect(round([table(['max'], 1, 'complete')])).toBeNull();
  });

  it('Ready, then Unready with what it waits for', () => {
    expect(slot({})).toEqual({ action: SLOT.READY, label: 'Ready', caption: null });
    expect(slot({ isReady: true })).toEqual({ action: SLOT.UNREADY, label: 'Unready', caption: 'Waiting for 1 player to ready up' });
    expect(slot({ isReady: true, players: [P('ivy'), P('kim'), P('hal')] }).caption).toBe('Waiting for 2 players to ready up');
    expect(slot({ isReady: true, players: [P('ivy', true), P('kim', true)] }).caption).toBe('Waiting for ivy to begin');
    expect(slot({ isReady: true, players: [P('ivy', true)], host: null }).caption).toBe('Waiting for the host to begin');
    // a disconnected member is not waited for
    expect(slot({ isReady: true, players: [P('ivy', true), P('kim', true), P('hal', false, { connected: false })] }).caption).toBe('Waiting for ivy to begin');
  });

  it('the host: Begin once every connected member is ready, my own flag read locally', () => {
    const host = { me: 'ivy', isHost: true };
    expect(slot({ ...host, isReady: true })).toEqual({ action: SLOT.UNREADY, label: 'Unready', caption: 'Waiting for 1 player to ready up, then you can begin' });
    const players = [P('ivy', false), P('kim', true), P('hal', false, { connected: false })];
    expect(slot({ ...host, isReady: true, players })).toEqual({ action: SLOT.BEGIN, label: 'Begin Tournament', caption: null });
    // my unready takes Begin away before the server's row does
    expect(slot({ ...host, isReady: false, players: [P('ivy', true), P('kim', true)] }).action).toBe(SLOT.READY);
    expect(slot({ ...host, isReady: true, players: [] }).caption).toBe('Waiting for everyone to be ready');
    // a member never begins
    expect(slot({ isReady: true, players: [P('ivy', true), P('kim', true)] }).action).toBe(SLOT.UNREADY);
  });

  it('between rounds: Begin Next Round; past the deadline Start with ready players, the host ready or not', () => {
    const host = { phase: 'between_rounds', me: 'ivy', isHost: true };
    const ready = [P('ivy', true), P('kim', true)];
    const some = [P('ivy'), P('kim', true), P('hal')];
    expect(slot({ ...host, isReady: true, players: ready }).label).toBe('Begin Next Round');
    expect(slot({ ...host, players: some }).action).toBe(SLOT.READY);
    expect(slot({ ...host, players: some, deadlinePassed: true })).toEqual({ action: SLOT.BEGIN, label: 'Start with ready players', caption: "Players who aren't ready sit this round out." });
    expect(slot({ ...host, isReady: true, players: ready, deadlinePassed: true })).toMatchObject({ label: 'Begin Next Round', caption: null });
    // the deadline is between rounds only
    expect(slot({ ...host, phase: 'lobby', players: some, deadlinePassed: true }).action).toBe(SLOT.READY);
  });

  it('my mark, and the rows\' status text', () => {
    expect(myMark(slot({}), false)).toEqual({ label: 'Not ready', pressed: false, hint: 'Marks you ready for the round' });
    expect(myMark(slot({}), true)).toEqual({ label: 'Ready', pressed: true, hint: 'Marks you not ready' });
    const late = { phase: 'between_rounds', deadlinePassed: true };
    expect(rowStatus(P('hal'), late)).toBe('Sitting out');
    expect(rowStatus(P('hal', true), late)).toBeNull();
    expect(rowStatus(P('ivy'), late)).toBeNull();
    expect(rowStatus(P('hal'), { phase: 'lobby', deadlinePassed: false })).toBeNull();
    expect(rowStatus(P('hal', false, { connected: false }), late)).toBe('Disconnected');
  });
});
