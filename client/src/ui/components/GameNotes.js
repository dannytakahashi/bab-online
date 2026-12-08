/**
 * Game notes (owner 2026-12-06; model state/gameNotes.js): the notes of a
 * finished game, each in its writer's colour, a field to add one (only
 * with `onAdd`: the results screen; Game History is read-only) and, below
 * it, the legend of who is which colour. Kit classes and screens.css
 * `.game-notes`; the one dynamic value is the chat's name hue
 * (common.js setNameHue). User text always goes in as text.
 */
import { el, createButton, createInput } from '../kit/index.js';
import { setNameHue } from '../screens/common.js';
import { MAX_NOTE_LENGTH, notesModel } from '../../state/gameNotes.js';

export const NOTES_EMPTY = 'No notes yet.';
export const NOTES_PLACEHOLDER = 'Add a note about this game';

const hueColor = (hue) => `hsl(${hue}, 70%, 60%)`;

/**
 * @param {Object} o
 * @param {string[]} o.names - the four seats' names by position - 1
 * @param {Array} [o.notes] - the server's notes, oldest first
 * @param {Function} [o.onAdd] - (text) => boolean: send it; false = not sent
 * @returns {{element: HTMLElement, setNotes: Function, sent: Function, failed: Function}}
 */
export function createGameNotes({ names, notes = [], onAdd = null }) {
  const list = el('div', { className: 'game-notes__list', attrs: { role: 'log', 'aria-live': 'polite', 'aria-label': 'Game notes' } });
  const legend = el('div', { className: 'game-notes__legend', attrs: { 'aria-label': 'Note colours' } });
  const status = el('p', { className: 'game-notes__status', attrs: { role: 'status' } });
  status.hidden = true;
  const element = el('section', { className: 'game-notes', children: [el('h3', { className: 'game-notes__title', text: 'Notes' }), list] });

  let input = null;
  let addBtn = null;
  let pending = '';

  const say = (text) => {
    status.textContent = text || '';
    status.hidden = !text;
  };

  const setNotes = (next) => {
    const model = notesModel({ names, notes: next });
    list.replaceChildren();
    if (model.notes.length === 0) list.appendChild(el('p', { className: 'game-notes__empty', text: NOTES_EMPTY }));
    for (const n of model.notes) {
      const text = el('span', { className: 'game-notes__text', text: n.text });
      setNameHue(text, hueColor(n.hue));
      // the colour says who wrote it; for a screen reader, the name does
      list.appendChild(el('p', { className: 'game-notes__note', dataset: { position: String(n.position) }, children: [el('span', { className: 'visually-hidden', text: `${n.name}: ` }), text] }));
    }
    list.scrollTop = list.scrollHeight;
    legend.replaceChildren();
    for (const p of model.players) {
      const swatch = el('span', { className: 'game-notes__swatch', attrs: { 'aria-hidden': 'true' } });
      const name = el('span', { className: 'game-notes__name', text: p.name });
      setNameHue(swatch, hueColor(p.hue));
      setNameHue(name, hueColor(p.hue));
      legend.appendChild(el('span', { className: 'game-notes__key', dataset: { position: String(p.position) }, children: [swatch, name] }));
    }
  };

  if (onAdd) {
    input = createInput({ placeholder: NOTES_PLACEHOLDER, label: 'Add a note', id: 'gameNoteInput', className: 'game-notes__input' });
    input.maxLength = MAX_NOTE_LENGTH;
    addBtn = createButton({ label: 'Add', variant: 'secondary', size: 'sm', className: 'game-notes__add' });
    addBtn.type = 'submit';
    const form = el('form', { className: 'game-notes__form', children: [input, addBtn] });
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      const text = input.value.trim();
      if (!text || pending) return;
      say('');
      if (onAdd(text) === false) {
        say('Could not send the note. Try again.');
        return;
      }
      pending = text;
      addBtn.disabled = true;
    });
    element.append(form, status);
  }
  element.appendChild(legend);
  setNotes(notes);

  return {
    element,
    setNotes,
    /** The server stored the note just sent: the field is free again. */
    sent() {
      if (!input) return;
      if (input.value.trim() === pending) input.value = '';
      pending = '';
      addBtn.disabled = false;
    },
    /** The note just sent was refused: its text stays in the field. */
    failed(message) {
      if (!input) return;
      pending = '';
      addBtn.disabled = false;
      say(message || 'Could not save the note. Try again.');
    },
  };
}
