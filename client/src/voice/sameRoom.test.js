/**
 * Same room's page state (voice/sameRoom.js): the server's group, my own
 * marks until their ack (or 3 s), the old group kept and marked again
 * after a server restart (a new bootId), no answer, the hints and the
 * words of each note (names only).
 */
import { describe, it, expect } from 'vitest';
import { createSameRoomState, changeText, listNames, sameRoomStrings, SAME_ROOM_ACK_MS, SAME_ROOM_RESTORE_MS } from './sameRoom.js';

function clock() {
  let t = 1000;
  return { now: () => t, pass: (ms) => { t += ms; } };
}

describe('the group', () => {
  it('nothing applies until the first answer; an answer sets group, capable and available', () => {
    const st = createSameRoomState();
    expect(st.available).toBe(false);
    expect(st.isSameRoom('dad')).toBe(false);
    const r = st.apply({ bootId: 'b1', group: ['dad'], peers: [{ username: 'dad', capable: true }, { username: 'gma', capable: false }] });
    expect(r).toEqual({ restore: [], note: null, refused: null });
    expect(st.available).toBe(true);
    expect(st.isSameRoom('dad')).toBe(true);
    expect(st.capableOf('gma')).toBe(false);
    expect(st.capableOf('nobody')).toBeUndefined();
    expect([...st.members()]).toEqual(['dad']);
  });

  it('a malformed payload changes nothing', () => {
    const st = createSameRoomState();
    for (const bad of [null, 'x', {}, { bootId: 'b' }, { bootId: '', group: [] }, { bootId: 'b', group: 'dad' }]) expect(st.apply(bad)).toBeNull();
    expect(st.available).toBe(false);
  });

  it('a mark applies at once and holds until its ack; after 3 s without one it lapses', () => {
    const c = clock();
    const st = createSameRoomState({ now: c.now });
    st.apply({ bootId: 'b1', group: [] });
    expect(st.mark('dad', true)).toEqual({ username: 'dad', on: true });
    expect(st.isSameRoom('dad')).toBe(true);
    // another answer (a sync) before the ack keeps it
    st.apply({ bootId: 'b1', group: [] });
    expect(st.isSameRoom('dad')).toBe(true);
    st.apply({ bootId: 'b1', group: ['dad'], ack: { username: 'dad', on: true } });
    expect(st.isSameRoom('dad')).toBe(true);
    // the off mark, never acked
    expect(st.mark('dad', false)).toEqual({ username: 'dad', on: false });
    expect(st.isSameRoom('dad')).toBe(false);
    c.pass(SAME_ROOM_ACK_MS);
    expect(st.isSameRoom('dad')).toBe(true);
    // a note's Undo (one link): dad may stay in my group through someone
    // else, so nothing changes until the answer
    expect(st.mark('dad', false, { link: true })).toEqual({ username: 'dad', on: false, link: true });
    expect(st.isSameRoom('dad')).toBe(true);
    st.apply({ bootId: 'b1', group: [], ack: { username: 'dad', on: false } });
    expect(st.isSameRoom('dad')).toBe(false);
  });

  it('a refused mark: pending dropped at once, the name given back for the toast', () => {
    const st = createSameRoomState();
    st.apply({ bootId: 'b1', group: [] });
    st.mark('gma', true);
    const r = st.apply({ bootId: 'b1', group: [], ack: { username: 'gma', on: true }, refused: true });
    expect(r.refused).toBe('gma');
    expect(st.isSameRoom('gma')).toBe(false);
  });

  it('a change note comes back with its with list', () => {
    const st = createSameRoomState();
    expect(st.apply({ bootId: 'b1', group: ['mom'], change: { by: 'mom', on: true } }).note).toEqual({ by: 'mom', on: true, with: null });
    expect(st.apply({ bootId: 'b1', group: ['mom', 'dad'], change: { by: 'dad', on: true, with: ['dad'] } }).note).toEqual({ by: 'dad', on: true, with: ['dad'] });
  });
});

describe('a server restart (a new bootId)', () => {
  it('keeps the old group applied, asks to restore it, and lets each go once named or after the grace', () => {
    const c = clock();
    const st = createSameRoomState({ now: c.now });
    st.apply({ bootId: 'b1', group: ['dad', 'gpa'] });
    const r = st.apply({ bootId: 'b2', group: [] });
    expect(r.restore.sort()).toEqual(['dad', 'gpa']);
    expect(st.isSameRoom('dad')).toBe(true);
    expect(st.isSameRoom('gpa')).toBe(true);
    // the server re-made dad's edge (named); gpa's restore was let go (blocked or full)
    st.apply({ bootId: 'b2', group: ['dad'], ack: { username: 'dad', on: true } });
    st.apply({ bootId: 'b2', group: ['dad'], ack: { username: 'gpa', on: true } });
    expect(st.isSameRoom('gpa')).toBe(false);
    expect(st.isSameRoom('dad')).toBe(true);
    // a third restart where nothing answers for a while: the grace lets go
    st.apply({ bootId: 'b3', group: [] });
    expect(st.isSameRoom('dad')).toBe(true);
    c.pass(SAME_ROOM_RESTORE_MS);
    expect(st.isSameRoom('dad')).toBe(false);
  });

  it('the first answer of a page (no bootId yet) restores nothing; an empty old group neither', () => {
    const st = createSameRoomState();
    expect(st.apply({ bootId: 'b1', group: ['dad'] }).restore).toEqual([]);
    st.apply({ bootId: 'b1', group: [] });
    expect(st.apply({ bootId: 'b2', group: [] }).restore).toEqual([]);
  });
});

describe('no answer, sign-out, hints', () => {
  it('no answer: nothing applies and no button; reset forgets the hints too', () => {
    const st = createSameRoomState();
    st.apply({ bootId: 'b1', group: ['dad'] });
    st.mark('gma', true);
    st.declineHint('cat');
    st.noAnswer();
    expect(st.available).toBe(false);
    expect(st.isSameRoom('dad')).toBe(false);
    expect(st.isSameRoom('gma')).toBe(false);
    expect(st.takeHint('cat')).toBe(false);
    st.reset();
    expect(st.takeHint('cat')).toBe(true);
  });

  it('no answer keeps the bootId and the group aside: the same process\'s next answer is the truth, a new one restores it', () => {
    const st = createSameRoomState();
    st.apply({ bootId: 'b1', group: ['dad'] });
    st.noAnswer();
    expect(st.bootId).toBe('b1');
    expect(st.apply({ bootId: 'b1', group: [] }).restore).toEqual([]);
    expect(st.isSameRoom('dad')).toBe(false);
    st.apply({ bootId: 'b1', group: ['dad'] });
    st.noAnswer();
    const r = st.apply({ bootId: 'b2', group: [] });
    expect(r.restore).toEqual(['dad']);
    expect(st.isSameRoom('dad')).toBe(true);
    st.reset();
    expect(st.bootId).toBeNull();
  });

  it('a reload: snapshot then load applies the old group at once; the same process\'s answer clears it, a new one restores', () => {
    const a = createSameRoomState();
    a.apply({ bootId: 'b1', group: ['dad', 'gma'] });
    const saved = a.snapshot();
    expect(saved).toEqual({ bootId: 'b1', group: ['dad', 'gma'] });
    const b = createSameRoomState();
    expect(b.load(saved)).toBe(true);
    expect(b.isSameRoom('dad')).toBe(true);
    expect(b.apply({ bootId: 'b1', group: ['gma'] }).restore).toEqual([]);
    expect(b.isSameRoom('dad')).toBe(false);
    expect(b.isSameRoom('gma')).toBe(true);
    const c = createSameRoomState();
    c.load(saved);
    expect(c.apply({ bootId: 'b2', group: [] }).restore).toEqual(['dad', 'gma']);
    expect(c.isSameRoom('dad')).toBe(true);
    // never over an answer already applied, never a malformed copy
    expect(c.load(saved)).toBe(false);
    expect(createSameRoomState().load({ bootId: 3, group: [] })).toBe(false);
  });

  it('inRoom: the people of the last answer with peers', () => {
    const st = createSameRoomState();
    st.apply({ bootId: 'b1', group: [], peers: [{ username: 'dad', capable: true }] });
    expect(st.inRoom('dad')).toBe(true);
    st.apply({ bootId: 'b1', group: [] });
    expect(st.inRoom('dad')).toBe(true);
    st.apply({ bootId: 'b1', group: [], peers: [] });
    expect(st.inRoom('dad')).toBe(false);
  });

  it('a hint shows once per person, never for someone declined or already grouped', () => {
    const st = createSameRoomState();
    st.apply({ bootId: 'b1', group: ['dad'] });
    expect(st.takeHint('dad')).toBe(false);
    expect(st.takeHint('gma')).toBe(true);
    expect(st.takeHint('gma')).toBe(false);
    st.declineHint('cat');
    expect(st.takeHint('cat')).toBe(false);
    expect(st.takeOldClientWarning('gma')).toBe(true);
    expect(st.takeOldClientWarning('gma')).toBe(false);
  });
});

describe('the words (names only, never a pronoun)', () => {
  it('direct notes, indirect ones, and the strings', () => {
    expect(changeText({ by: 'Mom', on: true, with: null })).toBe('Mom marked you as in the same room.');
    expect(changeText({ by: 'Mom', on: false, with: null })).toBe('Mom turned off Same room with you.');
    expect(changeText({ by: 'Mom', on: true, with: ['Dad'] })).toBe('Mom marked Dad as in the same room as you.');
    expect(changeText({ by: 'Carol', on: true, with: ['Carol'] })).toBe('Carol is now in the same room as you.');
    expect(changeText({ by: 'Carol', on: true, with: ['Carol', 'Ed'] })).toBe('Carol and Ed are now in the same room as you.');
    expect(changeText({ by: 'Carol', on: false, with: ['Carol'] })).toBe('Carol turned off Same room.');
    expect(changeText({ by: 'Carol', on: false, with: ['Dad', 'Ed', 'Flo'] })).toBe('Carol turned off Same room for Dad, Ed and Flo.');
    expect(changeText({ by: 'Carol', on: false, with: [] })).toBeNull();
    expect(changeText(null)).toBeNull();
    expect(listNames(['A'])).toBe('A');
    expect(sameRoomStrings.hint('Dad')).toBe("You and Dad look like you're on the same Wi-Fi. Sitting together?");
    expect(sameRoomStrings.oldClient('Dad')).toBe("Ask Dad to mute you. Dad's app can't do this yet.");
    expect(sameRoomStrings.refused('Dad')).toBe("Same room isn't available for Dad right now.");
    expect(sameRoomStrings.label('Dad')).toBe('Same room as Dad');
    const all = [
      changeText({ by: 'Mom', on: true, with: null }), changeText({ by: 'Mom', on: false, with: null }),
      sameRoomStrings.hint('Dad'), sameRoomStrings.refused('Dad'),
    ].join(' ');
    expect(all).not.toMatch(/\b(he|she|him|her|his|hers)\b/i);
  });
});
