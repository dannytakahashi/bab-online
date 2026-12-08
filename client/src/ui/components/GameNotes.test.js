// @vitest-environment jsdom
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { createGameNotes, NOTES_EMPTY } from './GameNotes.js';
import { showFinalScoreOverlay, removeFinalScoreOverlay, setScoreModalNotes } from './ScoreModal.js';
import { noteHues } from '../../state/gameNotes.js';

const NAMES = ['ann', 'bob', 'cat', 'dan'];
const NOTES = [{ position: 2, text: 'nice 4B', at: 1 }, { position: 1, text: '<b>thanks</b>', at: 2 }];
const hueOf = (node) => Number(node.style.getPropertyValue('--name-hue'));

beforeEach(() => {
  document.body.replaceChildren();
});

describe('the notes panel', () => {
  it('draws each note in its writer\'s colour, as text, with the name for a screen reader', () => {
    const { element } = createGameNotes({ names: NAMES, notes: NOTES });
    const hues = noteHues(NAMES);
    const rows = [...element.querySelectorAll('.game-notes__note')];
    expect(rows.map((r) => r.querySelector('.game-notes__text').textContent)).toEqual(['nice 4B', '<b>thanks</b>']);
    expect(element.querySelector('b')).toBeNull();
    expect(rows.map((r) => hueOf(r.querySelector('.game-notes__text')))).toEqual([hues[1], hues[0]]);
    expect(rows.map((r) => r.querySelector('.visually-hidden').textContent)).toEqual(['bob: ', 'ann: ']);
  });

  it('has a legend of the four players in their colours, below the field', () => {
    const { element } = createGameNotes({ names: NAMES, notes: [], onAdd: () => true });
    const keys = [...element.querySelectorAll('.game-notes__key')];
    expect(keys.map((k) => k.querySelector('.game-notes__name').textContent)).toEqual(NAMES);
    expect(keys.map((k) => hueOf(k.querySelector('.game-notes__swatch')))).toEqual(noteHues(NAMES));
    const form = element.querySelector('.game-notes__form');
    const legend = element.querySelector('.game-notes__legend');
    expect(form.compareDocumentPosition(legend) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(element.querySelector('.game-notes__empty').textContent).toBe(NOTES_EMPTY);
  });

  it('read-only without onAdd (Game History): no field', () => {
    const { element } = createGameNotes({ names: NAMES, notes: NOTES });
    expect(element.querySelector('form')).toBeNull();
    expect(element.querySelector('input')).toBeNull();
  });

  it('sends a trimmed note once, clears the field when stored, and updates as notes arrive', () => {
    const onAdd = vi.fn(() => true);
    const panel = createGameNotes({ names: NAMES, notes: [], onAdd });
    document.body.appendChild(panel.element);
    const input = panel.element.querySelector('input');
    const form = panel.element.querySelector('form');
    const add = panel.element.querySelector('.game-notes__add');
    expect(input.maxLength).toBe(200);

    input.value = '   ';
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    expect(onAdd).not.toHaveBeenCalled();

    input.value = '  gg all  ';
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    expect(onAdd.mock.calls).toEqual([['gg all']]);
    expect(add.disabled).toBe(true);

    panel.sent();
    expect(input.value).toBe('');
    expect(add.disabled).toBe(false);

    // another player's note arrives
    panel.setNotes([{ position: 3, text: 'from cat', at: 3 }]);
    expect([...panel.element.querySelectorAll('.game-notes__text')].map((n) => n.textContent)).toEqual(['from cat']);
    expect(panel.element.querySelector('.game-notes__empty')).toBeNull();
  });

  it('a refused note keeps its text and says why; a note that could not be sent says so', () => {
    let ok = true;
    const panel = createGameNotes({ names: NAMES, notes: [], onAdd: () => ok });
    const input = panel.element.querySelector('input');
    const form = panel.element.querySelector('form');
    const status = panel.element.querySelector('.game-notes__status');
    input.value = 'late';
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    panel.failed('Notes are closed for this game');
    expect(input.value).toBe('late');
    expect(status.hidden).toBe(false);
    expect(status.textContent).toBe('Notes are closed for this game');
    expect(panel.element.querySelector('.game-notes__add').disabled).toBe(false);

    ok = false;
    form.dispatchEvent(new Event('submit', { cancelable: true }));
    expect(status.textContent).toBe('Could not send the note. Try again.');
    expect(input.value).toBe('late');
  });
});

describe('the results screen', () => {
  const open = () => showFinalScoreOverlay({ teamScore: 10, oppScore: 0, playerStats: null, teamName: 'ann & cat', oppName: 'bob & dan' });

  it('has a hidden place for the notes that setScoreModalNotes fills, below the score and above Return', () => {
    open();
    const slot = document.getElementById('resultNotes');
    expect(slot.hidden).toBe(true);
    const panel = createGameNotes({ names: NAMES, notes: NOTES, onAdd: () => true });
    expect(setScoreModalNotes(panel.element)).toBe(true);
    expect(slot.hidden).toBe(false);
    expect(slot.querySelector('.game-notes')).toBe(panel.element);
    const score = document.querySelector('.result-score');
    expect(score.compareDocumentPosition(slot) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    // the same panel again keeps the field (and what is typed in it)
    panel.element.querySelector('input').value = 'draft';
    expect(setScoreModalNotes(panel.element)).toBe(true);
    expect(slot.querySelector('input').value).toBe('draft');
    expect(setScoreModalNotes(null)).toBe(true);
    expect(slot.hidden).toBe(true);
    removeFinalScoreOverlay();
  });

  it('no score modal: nothing to fill', () => {
    open();
    removeFinalScoreOverlay();
    expect(setScoreModalNotes(document.createElement('div'))).toBe(false);
  });
});
