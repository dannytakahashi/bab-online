import { describe, it, expect } from 'vitest';
import { noteHues, notesModel, validNotes } from './gameNotes.js';

const NAMES = ['ann', 'bob', 'cat', 'dan'];
const apart = (a, b) => Math.min(Math.abs(a - b), 360 - Math.abs(a - b));

describe('game notes model', () => {
  it('gives each of the four players a hue of their own, the same every time', () => {
    const hues = noteHues(NAMES);
    expect(hues).toHaveLength(4);
    for (let i = 0; i < 4; i++) for (let j = i + 1; j < 4; j++) expect(apart(hues[i], hues[j])).toBeGreaterThanOrEqual(50);
    expect(noteHues(NAMES)).toEqual(hues);
  });

  it('keeps four hues apart even for four equal or missing names', () => {
    const hues = noteHues(['sam', 'sam', '', undefined]);
    for (let i = 0; i < 4; i++) for (let j = i + 1; j < 4; j++) expect(apart(hues[i], hues[j])).toBeGreaterThanOrEqual(50);
  });

  it('names each note by its seat and lists the four players for the legend', () => {
    const m = notesModel({ names: NAMES, notes: [{ position: 2, text: 'nice 4B', at: 1 }, { position: 1, text: 'thanks', at: 2 }] });
    expect(m.players.map((p) => [p.position, p.name])).toEqual([[1, 'ann'], [2, 'bob'], [3, 'cat'], [4, 'dan']]);
    expect(m.notes.map((n) => [n.name, n.text])).toEqual([['bob', 'nice 4B'], ['ann', 'thanks']]);
    expect(m.notes[0].hue).toBe(m.players[1].hue);
  });

  it('drops what it cannot draw', () => {
    expect(validNotes([{ position: 5, text: 'x' }, { position: 1, text: '' }, null, { position: 3, text: 'ok' }])).toEqual([{ position: 3, text: 'ok' }]);
    expect(validNotes(undefined)).toEqual([]);
    expect(notesModel({ names: [], notes: [{ position: 4, text: 'hi' }] }).notes[0].name).toBe('Player 4');
  });
});
