/**
 * The over-the-shoulder view at a tournament table (docs/claude/spectators.md
 * "Over-the-shoulder view"): the same as at a casual one. events-tournament-
 * s15's recorded spectator (ios_tom, watching ios_tia's table) on the real
 * page, with the server's shoulder payloads built from seat 1's own log: the
 * default watch after its full state, the served hand, the next deal,
 * switching by an avatar, then /leave to the tournament lobby and back to
 * the table with nothing stale.
 */
import { describe, it, expect, beforeAll, afterAll, vi } from 'vitest';

vi.mock('../vendor.js', () => ({}));
vi.mock('../socket/createSocket.js', () => ({ createSocket: () => globalThis.__fakeSocket }));
vi.mock('../voice/VoiceChatManager.js', () => ({ getVoiceChatManager: () => globalThis.__fakeVoice }));

let page;
let replay;
let rec;
let gs;
let tournamentPayload;
let getShoulderWatch;
const copy = (v) => JSON.parse(JSON.stringify(v));

beforeAll(async () => {
  replay = await import('../testing/replay.js');
  ({ tournamentPayload } = await import('../testing/fakePage.js'));
  ({ getShoulderWatch } = await import('../state/shoulder.js'));
  rec = replay.loadRecording('events-tournament-s15');
  page = await replay.realTablePage({ username: 'ios_tom', socketId: 'ios-tspec' });
  gs = (await import('../state/GameState.js')).getGameState();
});

afterAll(() => vi.useRealTimers());

const log = () => rec.logs.spectator;
const joined = () => log()[0];
const seatDeal = (t) => rec.logs.seat1.filter((e) => e.event === 'gameStart' && e.t <= t).at(-1);
const handCount = () => page.scene.cardManager.getHandCount();
const pill = () => document.getElementById('spectating-indicator');
const inLobby = () => page.socket.fire('tournamentJoined', {
  ...tournamentPayload({ creator: 'ios_tia' }), tournamentId: joined().data.snapshot.tournament.tournamentId,
});
const watchSent = () => page.socket.emitted('watchHand');

/** Seat 1's cards at the join: its deal without the cards it played since. */
function handAtJoin() {
  const deal = seatDeal(joined().t);
  const from = rec.logs.seat1.indexOf(deal);
  const played = rec.logs.seat1.slice(from).filter((e) => e.event === 'cardPlayed' && e.data.position === 1 && e.t <= joined().t)
    .map((e) => `${e.data.card.suit}${e.data.card.rank}`);
  return deal.data.hand.filter((c) => !played.includes(`${c.suit}${c.rank}`));
}

function reply(position, hand, hsi = null) {
  const snap = copy(joined().data.snapshot);
  snap.viewer = { ...snap.viewer, shoulder: { position, hand: copy(hand), hsi } };
  snap.partial = ['log'];
  return { snapshot: snap, reason: 'watchHand' };
}

describe('a tournament table\'s spectator looks over a player\'s shoulder', () => {
  it('from the tournament lobby, after its full state, watches the first human seat (seat 1, ios_tia)', () => {
    expect(joined().data.snapshot.tournament).toBeTruthy();
    inLobby();
    page.socket.fire('spectatorJoined', copy(joined().data));
    replay.advance(100);
    expect(page.session.role).toBe('spectator');
    expect(watchSent()).toEqual([{ gameId: rec.gameId, position: 1 }]);
    page.socket.fire('stateSnapshot', reply(1, handAtJoin(), 150));
    replay.advance(200);
    expect(gs.shoulder).toEqual({ position: 1, paused: false });
    expect(handCount()).toBe(handAtJoin().length);
    expect(page.scene.getLayout().isSpectator).toBe(false);
    expect(pill().textContent).toContain("Watching ios_tia's hand");
    expect(pill().querySelector('button').textContent).toBe('Table view');
  });

  it('the next deal brings seat 1\'s new hand', () => {
    const i = log().findIndex((e, n) => n > 0 && e.event === 'gameStart');
    replay.replayLog(page, log(), { from: 1, to: i });
    replay.advance(100);
    page.socket.clearEmits();
    const own = seatDeal(log()[i].t);
    page.socket.fire('gameStart', { ...copy(log()[i].data), shoulder: { position: 1, hand: copy(own.data.hand), hsi: own.data.hsiValues[1] } });
    replay.advance(4000);
    expect(gs.myCards).toEqual(own.data.hand);
    expect(handCount()).toBe(own.data.hand.length);
    expect(watchSent()).toEqual([]);
  });

  it('an avatar click watches that player', () => {
    page.socket.clearEmits();
    document.querySelector('#opponent-avatar-partner').click();
    expect(watchSent()).toEqual([{ gameId: rec.gameId, position: 3 }]);
    expect(page.socket.emitted('getPlayerProfile')).toEqual([]);
  });

  it('/leave goes to the tournament lobby with nothing kept; the table again asks for the seat picked', () => {
    page.socket.clearEmits();
    page.socket.fire('leftGame');
    expect(page.socket.emitted('returnToTournament')).toHaveLength(1);
    inLobby();
    replay.advance(500);
    expect(gs.shoulder).toBeNull();
    expect(getShoulderWatch().selected).toBeNull();
    expect(pill()).toBeNull();
    expect(document.querySelector('.hud-watch-chip')).toBeNull();
    expect(watchSent()).toEqual([]);

    page.socket.fire('spectatorJoined', copy(joined().data));
    replay.advance(100);
    expect(gs.shoulder).toBeNull();
    expect(handCount()).toBe(0);
    expect(watchSent()).toEqual([{ gameId: rec.gameId, position: 3 }]);
  });
});
