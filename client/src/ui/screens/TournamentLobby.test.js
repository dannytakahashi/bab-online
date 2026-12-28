/**
 * Host handoff in the tournament lobby: when the creator leaves, the
 * promoted member gets Begin / End in place (only the host's socket may
 * begin or cancel, so without them the tournament was stuck until a reload).
 */
import { describe, it, expect, afterEach, vi } from 'vitest';
import { showTournamentLobby, updateTournamentPlayers, setTournamentPhase, removeTournamentLobby, addTournamentChatMessage, setReadyDeadlinePassed, updateTournamentPairings, setTournamentTotalRounds, updateTournamentRoundIndicator, updateTournamentScoreboardUI, getTournamentTotalRounds, setTournamentVoiceFull, updateTournamentActiveGames } from './TournamentLobby.js';
import { updateLobbyCards, lobbyCardsRefused } from './lobbyRows.js';

function fakeSocket() {
  const sent = [];
  return { emit: vi.fn((event, data) => sent.push([event, data])), emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d) };
}

const lobby = ({ phase = 'lobby', currentRound = 0, isSpectator = false } = {}) => ({
  tournamentId: 't1', name: 'T', creatorUsername: 'bob', phase, currentRound, totalRounds: 4, isSpectator,
  players: [
    { username: 'bob', ready: false, isCreator: true, connected: true },
    { username: 'me', ready: false, isCreator: false, connected: true },
    { username: 'cat', ready: false, isCreator: false, connected: true },
  ],
  messages: [], scoreboard: [], activeGames: [],
});

// tournamentPlayerLeft's players after bob left and the role passed to `host`
const afterBobLeft = (host, ready = {}) => ['me', 'cat'].map((username) => ({
  username, ready: !!ready[username], isCreator: username === host, connected: true,
}));

const main = () => document.getElementById('tournamentMainBtn');
const action = () => main()?.dataset.action;
const caption = () => document.getElementById('tournamentCaption').textContent;
const myMark = () => document.getElementById('tournamentMyReady');
const row = (u) => document.querySelector(`#tournamentPlayersList .player-row[data-username="${u}"]`);
const cancel = () => document.getElementById('tournamentCancelBtn');
const buttonLabels = () => [...document.querySelectorAll('#tournamentButtonRow button')].map((b) => b.textContent);
// (the tournament's own buttons: the pages nav and the host's rename pencil have their own tests, lobbyNav.test.js)
const headerLabels = () => [...document.querySelectorAll('#tournamentLobbyContainer header button')].filter((b) => !b.hidden && !b.closest('#lobbyNav') && b.id !== 'tournamentRenameBtn').map((b) => b.textContent);

afterEach(() => {
  removeTournamentLobby();
  document.body.replaceChildren();
});

describe('late arrivals', () => {
  const table = (humanPlayers, botCount, status = 'active') => ({ gameId: humanPlayers.join('-') || 'g', humanPlayers, botCount, status });
  const open = (extra) => {
    const socket = fakeSocket();
    showTournamentLobby({ ...lobby({ phase: 'round_active', currentRound: 2 }), ...extra }, socket, 'me');
    return socket;
  };

  it('a spectator joins; the caption says what happens; one press at a time', () => {
    const socket = open({ isSpectator: true, activeGames: [table(['bob', 'cat'], 1)] });
    expect(main().textContent).toBe('Join Tournament');
    expect(caption()).toBe("You take over a bot's seat right away.");
    main().click();
    main().click();
    expect(socket.emitted('joinTournament')).toEqual([{ tournamentId: 't1', seat: true }]);
    updateTournamentActiveGames([table(['bob', 'cat', 'dee'], 0)], socket);
    expect(caption()).toBe('Every seat is taken. You play from the next round.');
    updateTournamentRoundIndicator(4, 4);
    updateTournamentActiveGames([table(['bob', 'cat', 'dee'], 0)], socket);
    expect(caption()).toBe('Every seat is taken, and this is the last round.');
    setTournamentPhase('between_rounds');
    expect(caption()).toBe("A round you missed gets a random middle score from that round.");
    setTournamentPhase('complete');
    expect(document.getElementById('tournamentButtonRow').hidden).toBe(true);
  });

  it('a member at no table may take a bot\'s seat, once the tables are known; nobody at one does', () => {
    const socket = open({ activeGames: [] });
    const foot = () => document.getElementById('tournamentButtonRow');
    expect(foot().hidden).toBe(true);
    updateTournamentActiveGames([table(['bob', 'cat'], 2)], socket);
    expect(foot().hidden).toBe(false);
    expect(main().textContent).toBe("Take a Bot's Seat");
    expect(caption()).toBe('You are sitting this round out.');
    expect(myMark()).toBeNull();
    main().click();
    expect(socket.emitted('joinTournament')).toEqual([{ tournamentId: 't1', seat: true }]);
    // full, over, or mine (I left it): nothing to take
    for (const games of [[table(['bob', 'cat'], 0)], [table(['bob'], 3, 'completed')], [table(['me', 'cat'], 2)]]) {
      updateTournamentActiveGames(games, socket);
      expect(foot().hidden).toBe(true);
    }
  });
});

describe('tournament host handoff', () => {
  it('promoted in the lobby: End in the header at once, the one main button becomes Begin Tournament once all are ready', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby(), socket, 'me');
    expect(action()).toBe('ready');
    expect(cancel()).toBeNull();
    const button = main();

    updateTournamentPlayers(afterBobLeft('me'), 'me', 'me');
    expect(buttonLabels()).toEqual(['Ready']);
    expect(headerLabels()).toEqual(['Leave', 'End Tournament']);
    expect(action()).toBe('ready');
    expect(document.getElementById('tournamentLobbyContainer').dataset.isCreator).toBe('true');
    expect(row('me').querySelector('.player-row__text').textContent).toBe('me(you)Host');
    expect(row('cat').querySelector('.player-row__host')).toBeNull();

    // the ready gate keeps working, on the same button
    updateTournamentPlayers(afterBobLeft('me', { me: true }), 'me');
    expect(action()).toBe('unready');
    expect(caption()).toBe('Waiting for 1 player to ready up, then you can begin');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me');
    expect(action()).toBe('begin');
    expect(main()).toBe(button);
    expect(main().textContent).toBe('Begin Tournament');
    expect(main().disabled).toBe(false);
    expect(main().classList.contains('kit-btn--primary')).toBe(true);
    expect(main().classList.contains('is-begin')).toBe(true);

    main().click();
    expect(socket.emitted('beginTournament')).toHaveLength(1);
    expect(socket.emitted('beginNextRound')).toHaveLength(0);
    expect(main().disabled).toBe(true);
    cancel().click();
    // End Tournament asks first (owner 2026-11-26)
    expect(socket.emitted('cancelTournament')).toHaveLength(0);
    document.getElementById('tournamentConfirmOk').click();
    expect(socket.emitted('cancelTournament')).toHaveLength(1);
  });

  it('promoted from players[].isCreator alone (no newCreator), enabled at once when everyone is ready', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me');
    expect(action()).toBe('begin');
    expect(main().disabled).toBe(false);
    expect(cancel()).not.toBeNull();
  });

  it('promoted between rounds: Begin Next Round, which sends beginNextRound', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby({ phase: 'between_rounds', currentRound: 1 }), socket, 'me');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me', 'me');
    expect(main().textContent).toBe('Begin Next Round');
    expect(action()).toBe('begin');
    main().click();
    expect(socket.emitted('beginNextRound')).toHaveLength(1);
    expect(socket.emitted('beginTournament')).toHaveLength(0);
  });

  it('promoted mid-round: Cancel now, Begin Next Round once the round ends', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby({ phase: 'round_active', currentRound: 1 }), socket, 'me');
    updateTournamentPlayers(afterBobLeft('me'), 'me', 'me');
    expect(document.getElementById('tournamentButtonRow').hidden).toBe(true);
    expect(cancel().hidden).toBe(false);
    setTournamentPhase('between_rounds');
    expect(document.getElementById('tournamentButtonRow').hidden).toBe(false);
    expect(action()).toBe('ready');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me');
    expect(main().textContent).toBe('Begin Next Round');
    main().click();
    expect(socket.emitted('beginNextRound')).toHaveLength(1);
  });

  it('a member who was not promoted still has no host controls', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    updateTournamentPlayers(afterBobLeft('cat', { me: true, cat: true }), 'me', 'cat');
    expect(action()).toBe('unready');
    expect(caption()).toBe('Waiting for cat to begin');
    expect(cancel()).toBeNull();
    expect(buttonLabels()).toEqual(['Unready']);
    expect(headerLabels()).toEqual(['Leave']);
    expect(document.getElementById('tournamentLobbyContainer').dataset.isCreator).toBe('false');
  });

  it('a spectator of the same name gets no host controls', () => {
    showTournamentLobby(lobby({ isSpectator: true }), fakeSocket(), 'me');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me', 'me');
    expect(action()).toBe('join');
    expect(myMark()).toBeNull();
    expect(headerLabels()).toEqual(['Stop Watching']);
    expect(cancel()).toBeNull();
  });

  it('repeated updates never duplicate the controls', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby(), socket, 'me');
    updateTournamentPlayers(afterBobLeft('me'), 'me', 'me');
    updateTournamentPlayers(afterBobLeft('me', { me: true }), 'me');
    updateTournamentPlayers(afterBobLeft('me', { me: true, cat: true }), 'me', 'me');
    expect(document.querySelectorAll('#tournamentMainBtn')).toHaveLength(1);
    expect(document.querySelectorAll('#tournamentCancelBtn')).toHaveLength(1);
    main().click();
    expect(socket.emitted('beginTournament')).toHaveLength(1);
  });

  it('the first render gates Begin on the ready flags it arrives with', () => {
    const data = lobby();
    data.creatorUsername = 'me';
    data.players = afterBobLeft('me', { me: true, cat: true });
    showTournamentLobby(data, fakeSocket(), 'me');
    expect(action()).toBe('begin');
    expect(main().disabled).toBe(false);
    expect(document.querySelectorAll('#tournamentMainBtn')).toHaveLength(1);
  });
});

describe('tournament chat: server notices by the system flag (2026-11-15)', () => {
  const lines = () => [...document.querySelectorAll('#tournamentChatArea .chat-line')];

  it('a notice (system: true) is the message alone, styled as a notice; a player named "System" is a player line', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    addTournamentChatMessage('System', 'cat is now spectating', false, true);
    addTournamentChatMessage('System', 'cat is now spectating', false);
    const [notice, impostor] = lines();
    expect(notice.classList.contains('is-system')).toBe(true);
    expect(notice.querySelector('.chat-line__name')).toBeNull();
    expect(notice.textContent).toBe('cat is now spectating');
    expect(impostor.classList.contains('is-system')).toBe(false);
    expect(impostor.querySelector('.chat-line__name').textContent).toBe('System: ');
  });

  it('the joiner\'s history renders by the same flag', () => {
    const data = lobby();
    data.messages = [
      { username: 'System', message: 'notice', isSpectator: false, timestamp: 1, system: true },
      { username: 'System', message: 'player', isSpectator: false, timestamp: 2 },
    ];
    showTournamentLobby(data, fakeSocket(), 'me');
    expect(lines().map((l) => l.classList.contains('is-system'))).toEqual([true, false]);
  });
});

describe('between rounds: the ready deadline and the idle-host hand-off (2026-11-15)', () => {
  // I am the host between rounds 1 and 2
  const hosting = (ready = {}, extra = {}) => ({
    ...lobby({ phase: 'between_rounds', currentRound: 1 }),
    creatorUsername: 'me',
    players: ['me', 'cat', 'dan'].map((username) => ({ username, ready: !!ready[username], isCreator: username === 'me', connected: true })),
    ...extra,
  });
  // a row's mark as read out, or past the deadline its status text
  const statuses = () => [...document.querySelectorAll('#tournamentPlayersList .player-row')].map((r) => {
    const mark = r.querySelector('.ready-mark');
    return r.querySelector('.player-row__status')?.textContent || mark.getAttribute('aria-label') || mark.textContent;
  });

  it('before the deadline Begin waits for everyone; after it, the ready host may start with the ready players', () => {
    const socket = fakeSocket();
    showTournamentLobby(hosting({ me: true, cat: true }), socket, 'me');
    expect(action()).toBe('unready');
    expect(caption()).toBe('Waiting for 1 player to ready up, then you can begin');
    expect(statuses()).toEqual(['Ready', 'Ready', 'Not ready']);

    setReadyDeadlinePassed(true);
    expect(action()).toBe('begin');
    expect(main().textContent).toBe('Start with ready players');
    expect(caption()).toBe("Players who aren't ready sit this round out.");
    expect(statuses()).toEqual(['Ready', 'Ready', 'Sitting out']);
    main().click();
    expect(socket.emitted('beginNextRound')).toHaveLength(1);
  });

  it('past the deadline the host may start without readying (Begin puts the host in) and is never listed sitting out; everyone ready is the plain Begin Next Round', () => {
    showTournamentLobby(hosting({ cat: true }, { readyDeadlinePassed: true }), fakeSocket(), 'me');
    expect(action()).toBe('begin');
    expect(main().textContent).toBe('Start with ready players');
    expect(statuses()).toEqual(['Not ready', 'Ready', 'Sitting out']);
    updateTournamentPlayers(hosting({ me: true, cat: true, dan: true }).players, 'me');
    expect(action()).toBe('begin');
    expect(main().textContent).toBe('Begin Next Round');
  });

  it('a new between-rounds wait starts without the deadline', () => {
    showTournamentLobby(hosting({ me: true }, { readyDeadlinePassed: true }), fakeSocket(), 'me');
    setTournamentPhase('round_active');
    setTournamentPhase('between_rounds');
    updateTournamentPlayers(hosting({ me: true }).players, 'me');
    expect(action()).toBe('unready');
  });

  it('the hand-off takes the controls from me while I am still here, and gives them back once', () => {
    showTournamentLobby(hosting({ cat: true, dan: true }), fakeSocket(), 'me');
    expect(cancel()).not.toBeNull();
    const players = hosting({ cat: true, dan: true }).players.map((p) => ({ ...p, isCreator: p.username === 'cat' }));
    updateTournamentPlayers(players, 'me', 'cat');
    expect(action()).toBe('ready');
    expect(cancel()).toBeNull();
    expect(buttonLabels()).toEqual(['Ready']);
    expect(headerLabels()).toEqual(['Leave']);
    expect(document.getElementById('tournamentLobbyContainer').dataset.isCreator).toBe('false');
    updateTournamentPlayers(players.map((p) => ({ ...p, isCreator: p.username === 'me' })), 'me', 'me');
    expect(document.querySelectorAll('#tournamentMainBtn')).toHaveLength(1);
    expect(document.querySelectorAll('#tournamentCancelBtn')).toHaveLength(1);
  });

  it('a ready update naming me as host never removes the controls', () => {
    showTournamentLobby(hosting(), fakeSocket(), 'me');
    updateTournamentPlayers(hosting({ cat: true }).players, 'me');
    expect(cancel()).not.toBeNull();
  });
});

describe('tournament voice: the over-cap notice (2026-11-25, s2c tournamentVoiceStatus)', () => {
  const note = () => document.getElementById('tournamentVoiceFull');

  it('"Voice is full (N people)" beside the voice slot while waiting in line, cleared when let in', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    expect(note()).toBeNull();
    setTournamentVoiceFull(12);
    expect(note().textContent).toBe('Voice is full (12 people)');
    expect(note().getAttribute('role')).toBe('status');
    // in the header, just before the voice slot
    expect(note().nextElementSibling.id).toBe('lobbyVoiceSlot');
    setTournamentVoiceFull(20);
    expect(document.querySelectorAll('#tournamentVoiceFull')).toHaveLength(1);
    expect(note().textContent).toBe('Voice is full (20 people)');
    setTournamentVoiceFull(null);
    expect(note()).toBeNull();
  });

  it('kept across a redraw of the lobby (every tournamentJoined), gone with the screen', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    setTournamentVoiceFull(8);
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    expect(note().textContent).toBe('Voice is full (8 people)');
    removeTournamentLobby();
    expect(note()).toBeNull();
    // no lobby on screen: nothing drawn
    setTournamentVoiceFull(8);
    expect(note()).toBeNull();
  });

  it('a cap that is not a whole number still says the room is full', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'me');
    setTournamentVoiceFull('x');
    expect(note().textContent).toBe('Voice is full');
  });
});

describe('the round pairings and Partners so far (2026-11-25)', () => {
  const PAIRINGS = [
    { roundNumber: 1, tables: [{ gameId: 'g1', teams: [['me', 'cat'], ['bob', null]] }] },
  ];
  const section = () => document.getElementById('tournamentPairings');

  it('hidden in the lobby phase (no pairings key), shown from tournamentJoined and updated by the events', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby(), socket, 'me');
    expect(section().hidden).toBe(true);
    updateTournamentPairings([{ roundNumber: 1, tables: [{ gameId: null, teams: [['me', 'cat'], ['bob', null]] }] }]);
    expect(section().hidden).toBe(false);
    expect(section().querySelector('h3').textContent).toBe('Round 1 pairings');
    expect(section().querySelector('.tournament-pairings__row').textContent).toBe('You & cat vs bob & a bot');
    // a payload without pairings changes nothing
    updateTournamentPairings(undefined);
    expect(section().hidden).toBe(false);
  });

  it('a returning member: the state\'s pairings with Partners so far', () => {
    showTournamentLobby({ ...lobby({ phase: 'between_rounds', currentRound: 1 }), pairings: PAIRINGS }, fakeSocket(), 'me');
    expect([...section().querySelectorAll('.tournament-pairings__partner')].map((r) => r.textContent)).toEqual(['Round 1 · cat']);
  });

  it('the left column: the tables, the players, the pairings, then the main button; the scoreboard over the chat on the right', () => {
    showTournamentLobby({ ...lobby({ phase: 'between_rounds', currentRound: 1 }), pairings: PAIRINGS, activeGames: [{ gameId: 'g1', status: 'completed', humanPlayers: ['me', 'cat'], botCount: 1 }] }, fakeSocket(), 'me');
    const roster = document.querySelector('.tournament-roster');
    expect([...roster.children].map((c) => c.id)).toEqual(['tournamentActiveGames', 'tournamentPlayersList', 'tournamentPairings']);
    const column = document.querySelector('#tournamentLobbyContainer > .screen-main');
    expect([...column.children].map((c) => c.id)).toEqual(['tournamentRoster', 'tournamentButtonRow']);
    // nothing below the button
    expect([...document.getElementById('tournamentButtonRow').children].map((c) => c.id)).toEqual(['tournamentCaption', 'tournamentMainBtn']);
    const right = document.querySelector('#tournamentLobbyContainer > .screen-chat');
    expect(right.firstElementChild.id).toBe('tournamentScores');
    expect(right.firstElementChild.contains(document.getElementById('tournamentScoreboardContainer'))).toBe(true);
    expect(right.querySelector('.room-chat__title').textContent).toBe('Chat');
    // a round's finished tables leave no empty "Active Games" column
    expect(document.getElementById('tournamentActiveGames').hidden).toBe(true);
    expect(section().hidden).toBe(false);
  });

  it('a spectator: the tables, no Partners so far', () => {
    showTournamentLobby({ ...lobby({ phase: 'round_active', currentRound: 1, isSpectator: true }), pairings: PAIRINGS }, fakeSocket(), 'zed');
    expect(section().querySelector('.tournament-pairings__row').textContent).toBe('me & cat vs bob & a bot');
    expect(section().querySelector('.tournament-pairings__partners')).toBeNull();
  });
});

describe('the host picks the number of rounds (2026-11-25)', () => {
  const picker = () => document.getElementById('tournamentRoundsPicker');
  const checked = () => picker()?.querySelector('[aria-checked="true"]')?.textContent;
  const option = (n) => picker().querySelector(`[data-rounds="${n}"]`);
  const indicator = () => document.getElementById('tournamentRoundIndicator').textContent;
  const columns = () => [...document.querySelectorAll('#tournamentScoreboardContainer th')].map((th) => th.textContent);
  const SCORES = [{ username: 'bob', totalScore: 0, roundScores: [] }, { username: 'me', totalScore: 0, roundScores: [] }];

  it('the host: a Rounds radio group 1 to 5 on top of the left column, 4 by default; a pick is sent and shown at once', () => {
    const socket = fakeSocket();
    showTournamentLobby({ ...lobby(), scoreboard: SCORES }, socket, 'bob');
    expect(picker()).not.toBeNull();
    expect(picker().nextElementSibling.id).toBe('tournamentRoster');
    expect(picker().querySelector('[role="radiogroup"]').getAttribute('aria-labelledby')).toBe('tournamentRoundsLabel');
    expect([...picker().querySelectorAll('[role="radio"]')].map((b) => b.textContent)).toEqual(['1', '2', '3', '4', '5']);
    expect(checked()).toBe('4');
    expect(indicator()).toBe('Waiting to start · 4 rounds');
    expect(columns()).toEqual(['Player', 'R1', 'R2', 'R3', 'R4', 'Total']);

    option(2).click();
    expect(socket.emitted('setTournamentRounds')).toEqual([{ totalRounds: 2 }]);
    expect(checked()).toBe('2');
    expect(indicator()).toBe('Waiting to start · 2 rounds');
    expect(columns()).toEqual(['Player', 'R1', 'R2', 'Total']);
    expect(getTournamentTotalRounds()).toBe(2);
    // the same count again sends nothing
    option(2).click();
    expect(socket.emitted('setTournamentRounds')).toHaveLength(1);
  });

  it('keyboard: one tab stop, the arrows move and select, Home / End', () => {
    const socket = fakeSocket();
    showTournamentLobby(lobby(), socket, 'bob');
    expect([...picker().querySelectorAll('[role="radio"]')].map((b) => b.tabIndex)).toEqual([-1, -1, -1, 0, -1]);
    const group = picker().querySelector('[role="radiogroup"]');
    group.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    expect(checked()).toBe('5');
    group.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    expect(checked()).toBe('1');
    group.dispatchEvent(new KeyboardEvent('keydown', { key: 'End', bubbles: true }));
    expect(checked()).toBe('5');
    expect(document.activeElement).toBe(option(5));
    expect(socket.emitted('setTournamentRounds').map((d) => d.totalRounds)).toEqual([5, 1, 5]);
  });

  it('members and spectators: no picker; the round line, columns and a host\'s picker follow tournamentSettingsUpdated', () => {
    showTournamentLobby({ ...lobby(), scoreboard: SCORES }, fakeSocket(), 'me');
    expect(picker()).toBeNull();
    setTournamentTotalRounds(1);
    expect(indicator()).toBe('Waiting to start · 1 round');
    expect(columns()).toEqual(['Player', 'R1', 'Total']);
    setTournamentTotalRounds(6); // never a count the server refuses
    expect(indicator()).toBe('Waiting to start · 1 round');
    removeTournamentLobby();

    showTournamentLobby({ ...lobby({ isSpectator: true }), totalRounds: 3 }, fakeSocket(), 'zed');
    expect(picker()).toBeNull();
    expect(indicator()).toBe('Waiting to start · 3 rounds');
    removeTournamentLobby();

    showTournamentLobby(lobby(), fakeSocket(), 'bob');
    setTournamentTotalRounds(3);
    expect(checked()).toBe('3');
  });

  it('gone once the tournament begins: "Round x of N" and N columns from there on', () => {
    showTournamentLobby({ ...lobby(), totalRounds: 2, scoreboard: SCORES }, fakeSocket(), 'bob');
    expect(checked()).toBe('2');
    updateTournamentRoundIndicator(1, 2);
    setTournamentPhase('round_active');
    expect(picker()).toBeNull();
    expect(indicator()).toBe('Round 1 of 2');
    updateTournamentScoreboardUI([{ username: 'bob', totalScore: 120, roundScores: [120] }], 1, 2);
    expect(columns()).toEqual(['Player', 'R1', 'R2', 'Total']);
    setTournamentPhase('between_rounds');
    expect(picker()).toBeNull();
  });

  it('a returning host between rounds gets no picker; a hand-off in the lobby moves it', () => {
    showTournamentLobby({ ...lobby({ phase: 'between_rounds', currentRound: 1 }), totalRounds: 2 }, fakeSocket(), 'bob');
    expect(picker()).toBeNull();
    expect(indicator()).toBe('Round 1 of 2');
    removeTournamentLobby();

    const socket = fakeSocket();
    showTournamentLobby({ ...lobby(), totalRounds: 5 }, socket, 'me');
    expect(picker()).toBeNull();
    updateTournamentPlayers(afterBobLeft('me'), 'me', 'me');
    expect(checked()).toBe('5');
    option(3).click();
    expect(socket.emitted('setTournamentRounds')).toEqual([{ totalRounds: 3 }]);
    // the role moves on again: the picker goes with Begin and Cancel
    updateTournamentPlayers(afterBobLeft('cat'), 'me', 'cat');
    expect(picker()).toBeNull();
    expect(cancel()).toBeNull();
  });
});

describe('the one main button and my own mark (owner 2026-11-28)', () => {
  const data = (ready = {}, extra = {}) => ({
    ...lobby(), players: lobby().players.map((p) => ({ ...p, ready: !!ready[p.username] })), ...extra,
  });

  it('a member: Ready, Unready with what it waits for, in the same element; the emits', () => {
    const socket = fakeSocket();
    showTournamentLobby(data({ bob: true }), socket, 'me');
    const button = main();
    expect([button.textContent, button.className.includes('kit-btn--primary'), caption()]).toEqual(['Ready', true, '']);
    button.focus();
    button.click();
    expect(socket.emitted('tournamentReady')).toHaveLength(1);
    expect(main()).toBe(button);
    expect(document.activeElement).toBe(button);
    expect([button.textContent, button.className.includes('kit-btn--secondary'), caption()]).toEqual(['Unready', true, 'Waiting for 1 player to ready up']);
    updateTournamentPlayers(data({ bob: true, me: true, cat: true }).players, 'me');
    expect(caption()).toBe('Waiting for bob to begin');
    button.click();
    expect(socket.emitted('tournamentUnready')).toHaveLength(1);
    expect(button.textContent).toBe('Ready');
  });

  it('my mark is a button, everyone else\'s status only; it toggles as the main button does and keeps its focus', () => {
    const socket = fakeSocket();
    showTournamentLobby(data({ cat: true }), socket, 'me');
    expect(document.querySelectorAll('#tournamentPlayersList button')).toHaveLength(1);
    expect(row('cat').querySelector('.ready-mark').textContent).toBe('Ready');
    expect(row('bob').querySelector('.ready-mark').textContent).toBe('Not ready');
    const mark = myMark();
    expect([mark.getAttribute('aria-label'), mark.getAttribute('aria-pressed'), mark.title]).toEqual(['Not ready', 'false', 'Marks you ready for the round']);
    mark.focus();
    mark.click();
    expect(socket.emitted('tournamentReady')).toHaveLength(1);
    expect(main().textContent).toBe('Unready');
    expect([mark.getAttribute('aria-label'), mark.getAttribute('aria-pressed'), mark.title]).toEqual(['Ready', 'true', 'Marks you not ready']);
    // an older update (my press not in it yet) and a later one: no flicker, no lost focus
    updateTournamentPlayers(data({ cat: true, bob: true }).players, 'me');
    expect(main().textContent).toBe('Unready');
    updateTournamentPlayers(data({ me: true }).players, 'me');
    expect(myMark()).toBe(mark);
    expect(document.activeElement).toBe(mark);
    // the server's word once it knows (a round rolled back)
    updateTournamentPlayers(data().players, 'me');
    expect(main().textContent).toBe('Ready');
  });

  it('the host unreadies by the mark while the button reads Begin, and Begin goes at once', () => {
    const socket = fakeSocket();
    showTournamentLobby(data({ bob: true, me: true, cat: true }), socket, 'bob');
    expect(main().textContent).toBe('Begin Tournament');
    myMark().click();
    expect(socket.emitted('tournamentUnready')).toHaveLength(1);
    expect(main().textContent).toBe('Ready');
  });

  it('the second click of a double-click on the last Ready never begins; a click of its own does, once', () => {
    const socket = fakeSocket();
    showTournamentLobby(data({ me: true, cat: true }), socket, 'bob');
    const click = (detail) => main().dispatchEvent(new MouseEvent('click', { bubbles: true, detail }));
    click(1);
    expect(main().textContent).toBe('Begin Tournament');
    click(2);
    expect(socket.emitted('beginTournament')).toHaveLength(0);
    click(1);
    click(1);
    expect(socket.emitted('beginTournament')).toHaveLength(1);
  });

  it('no slot in a round: no button, no marks; a refused emit (offline) changes nothing', () => {
    showTournamentLobby(data({ me: true }, { phase: 'round_active', currentRound: 1 }), fakeSocket(), 'me');
    expect(document.getElementById('tournamentButtonRow').hidden).toBe(true);
    expect(document.querySelectorAll('.ready-mark')).toHaveLength(0);
    removeTournamentLobby();
    showTournamentLobby(data(), { emit: () => false }, 'me');
    main().click();
    expect(main().textContent).toBe('Ready');
  });

  it('a disconnected member says so; a spectator row-free of buttons; the count in the heading', () => {
    const d = data();
    d.players[2].connected = false;
    showTournamentLobby({ ...d, isSpectator: true }, fakeSocket(), 'zed');
    expect(row('cat').querySelector('.player-row__status').textContent).toBe('Disconnected');
    expect(document.getElementById('tournamentPlayersTitle').textContent).toBe('Players · 3');
    expect(document.querySelectorAll('#tournamentPlayersList button')).toHaveLength(0);
    expect(document.querySelector('.player-row__you')).toBeNull();
  });
});

describe('the header, the pictures and live updates (2026-11-28)', () => {
  it('Leave, the gold name over the status line, voice, then the host\'s End', () => {
    showTournamentLobby(lobby(), fakeSocket(), 'bob');
    const header = document.querySelector('#tournamentLobbyContainer > header');
    expect([...header.children].map((c) => c.id || c.className)).toEqual(['tournamentLeaveBtn', 'tournament-heading', 'tournament-header-end']);
    expect(header.querySelector('h1').textContent).toBe('T');
    expect(header.querySelector('.tournament-heading #tournamentRoundIndicator').textContent).toBe('Waiting to start · 4 rounds');
    expect([...header.querySelector('.tournament-header-end').children].map((c) => c.id)).toEqual(['lobbyVoiceSlot', 'lobbyNav', 'tournamentCancelBtn']);
  });

  it('pictures: one playerCards for the members, initials until known, one retry after a refusal', () => {
    vi.useFakeTimers();
    const socket = fakeSocket();
    showTournamentLobby(lobby(), socket, 'me');
    updateTournamentPlayers(lobby().players, 'me');
    vi.advanceTimersByTime(1000);
    expect(socket.emitted('playerCards')).toEqual([{ usernames: ['bob', 'me', 'cat'] }]);
    expect(row('bob').querySelector('.player-row__avatar').textContent).toBe('B');
    updateLobbyCards([{ username: 'bob', profilePic: 11 }]);
    expect(row('bob').querySelector('img').getAttribute('src')).toBe('assets/avatars/v1/profile11.webp');
    lobbyCardsRefused();
    vi.advanceTimersByTime(10000);
    expect(socket.emitted('playerCards')[1]).toEqual({ usernames: ['me', 'cat'] });
    lobbyCardsRefused();
    vi.advanceTimersByTime(30000);
    expect(socket.emitted('playerCards')).toHaveLength(2);
    vi.useRealTimers();
  });

  it('an update keeps the rows, a Watch button\'s focus and the draft; my scoreboard row is marked', () => {
    const socket = fakeSocket();
    const games = [{ gameId: 'g1', status: 'active', humanPlayers: ['bob', 'cat'], botCount: 2 }];
    const d = { ...lobby({ phase: 'round_active', currentRound: 1 }), activeGames: games, scoreboard: [{ username: 'bob', totalScore: 9, roundScores: [9] }, { username: 'me', totalScore: 1, roundScores: [1] }] };
    showTournamentLobby(d, socket, 'me');
    expect([...document.querySelectorAll('#tournamentScoreboardContainer tr.is-me .tsb-name')].map((n) => n.textContent)).toEqual(['me']);
    const bob = row('bob');
    const watch = document.querySelector('#tournamentActiveGames button');
    watch.focus();
    updateTournamentActiveGames([...games, { gameId: 'g2', status: 'active', humanPlayers: ['me'], botCount: 3 }], socket);
    updateTournamentPlayers(d.players.filter((p) => p.username !== 'cat'), 'me');
    expect(document.activeElement).toBe(watch);
    expect(row('bob')).toBe(bob);
    expect(row('cat')).toBeNull();
    const input = document.getElementById('tournamentChatInput');
    input.value = 'half a thought';
    showTournamentLobby(d, socket, 'me');
    expect(document.getElementById('tournamentChatInput').value).toBe('half a thought');
  });

  it('the chat has the main room\'s dividers instead of a time on every line', () => {
    showTournamentLobby({ ...lobby(), messages: [{ username: 'bob', message: 'hi', timestamp: Date.now() - 60 * 60 * 1000 }, { username: 'bob', message: 'yo', timestamp: Date.now() - 59 * 60 * 1000 }] }, fakeSocket(), 'me');
    addTournamentChatMessage('cat', 'late', false, false, Date.now());
    expect([...document.getElementById('tournamentChatArea').children].map((c) => c.className.split(' ')[0])).toEqual(['chat-divider', 'chat-line', 'chat-line', 'chat-divider', 'chat-line']);
  });
});
