/**
 * The own profile's two views (ProfilePage createProfileViews): Profile |
 * Settings under the title, both panels in the document (the one not chosen
 * hidden); Settings' groups, the Blocked Players list with Unblock, the
 * About links and the "Sign out?" confirmation.
 */
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { showProfilePage, removeProfilePage, showPlayerProfilePage, removePlayerProfilePage, SOUND_HINT, NEW_TAB_NOTE } from './ProfilePage.js';
import { setBlockedUsers, blockedUsersSettled, getBlockedUsers, isUserBlocked } from '../../state/blockedUsers.js';
import { setIsAdmin } from '../../admin/adminApi.js';

function fakeSocket() {
  const sent = [];
  return { sent, emit: vi.fn((event, data) => sent.push([event, data])), emitted: (e) => sent.filter(([n]) => n === e).map(([, d]) => d) };
}

const $ = (id) => document.getElementById(id);
const tab = (key) => document.querySelector(`#profileViewTabs [data-tab="${key}"]`);
const EVIL = '<img src=x onerror=alert(1)>';

let socket;
let reload;
const realLocation = window.location;

beforeEach(() => {
  document.body.replaceChildren();
  setBlockedUsers([]);
  setIsAdmin(false);
  socket = fakeSocket();
  reload = vi.fn();
  Object.defineProperty(window, 'location', { configurable: true, value: { ...realLocation, reload } });
});

afterEach(() => {
  removeProfilePage();
  removePlayerProfilePage();
  setBlockedUsers([]);
  setIsAdmin(false);
  Object.defineProperty(window, 'location', { configurable: true, value: realLocation });
  sessionStorage.clear();
});

const open = () => showProfilePage({ username: 'me', profilePic: 3, stats: { gamesPlayed: 2, wins: 1 } }, socket, 'human');

describe('Profile | Settings', () => {
  it('a radio group under the title; Profile first, Settings hidden but in the document', () => {
    open();
    const group = $('profileViewTabs');
    expect([group.getAttribute('role'), group.getAttribute('aria-label')]).toEqual(['radiogroup', 'Profile page']);
    expect([...group.querySelectorAll('[role="radio"]')].map((b) => [b.textContent, b.getAttribute('aria-checked'), b.getAttribute('aria-controls')])).toEqual([
      ['Profile', 'true', 'profileViewProfile'],
      ['Settings', 'false', 'profileViewSettings'],
    ]);
    // right under the title, before both panels
    const body = document.querySelector('#profilePageModal .kit-modal__body');
    expect([...body.children].map((n) => n.id)).toEqual(['profileViewTabs', 'profileViewProfile', 'profileViewSettings']);
    expect([$('profileViewProfile').hidden, $('profileViewSettings').hidden]).toEqual([false, true]);
  });

  it('choosing Settings swaps the panels (click and arrow keys); nothing is asked of the server', () => {
    open();
    socket.sent.length = 0;
    tab('settings').click();
    expect([$('profileViewProfile').hidden, $('profileViewSettings').hidden]).toEqual([true, false]);
    expect(tab('settings').getAttribute('aria-checked')).toBe('true');
    $('profileViewTabs').dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true }));
    expect([$('profileViewProfile').hidden, $('profileViewSettings').hidden]).toEqual([false, true]);
    expect(document.activeElement).toBe(tab('profile'));
    expect(socket.sent).toEqual([]);
  });

  it('every open starts on Profile', () => {
    open();
    tab('settings').click();
    open();
    expect([$('profileViewProfile').hidden, $('profileViewSettings').hidden]).toEqual([false, true]);
    expect(document.querySelectorAll('#profileViewTabs')).toHaveLength(1);
  });

  it('every id of the page before the views is still there, each in its view', () => {
    setIsAdmin(true);
    open();
    const inView = (id) => ($('profileViewProfile').contains($(id)) ? 'profile' : $('profileViewSettings').contains($(id)) ? 'settings' : 'none');
    expect(Object.fromEntries([
      'profilePicImage', 'profilePicContainer', 'profilePicFileInput', 'profileGameHistory', 'profileGameHistoryButton',
      'profileStatsRegion', 'profileBadgesRegion',
      'profileSoundSwitch', 'profileAccountTitle', 'changePasswordToggle', 'changePasswordForm', 'changePasswordCurrent', 'changePasswordNew',
      'changePasswordAgain', 'changePasswordSubmit', 'changePasswordStatus', 'profileAdminButton', 'profileSignOutButton',
      'deleteAccountConfirm', 'deleteAccountWarning', 'deleteAccountError',
    ].map((id) => [id, $(id) ? inView(id) : 'missing']))).toEqual({
      profilePicImage: 'profile', profilePicContainer: 'profile', profilePicFileInput: 'profile', profileGameHistory: 'profile', profileGameHistoryButton: 'profile',
      profileStatsRegion: 'profile', profileBadgesRegion: 'profile',
      profileSoundSwitch: 'settings', profileAccountTitle: 'settings', changePasswordToggle: 'settings', changePasswordForm: 'settings',
      changePasswordCurrent: 'settings', changePasswordNew: 'settings', changePasswordAgain: 'settings', changePasswordSubmit: 'settings',
      changePasswordStatus: 'settings', profileAdminButton: 'settings', profileSignOutButton: 'settings',
      deleteAccountConfirm: 'settings', deleteAccountWarning: 'settings', deleteAccountError: 'settings',
    });
  });

  it('Profile: Game History is its one link, right under the picture and above the statistics', () => {
    open();
    const kids = [...$('profileViewProfile').children];
    expect(kids[0].classList.contains('profile-hero')).toBe(true);
    expect(kids[1].id).toBe('profileGameHistory');
    expect(kids[2].textContent).toBe('Statistics');
    expect([...$('profileViewProfile').querySelectorAll('.action-row')].map((r) => r.textContent)).toEqual(['Game History']);
  });

  it('Settings: This browser (Table sounds + hint), Account, About, then Sign Out and Delete Account apart', () => {
    setIsAdmin(true);
    open();
    const groups = [...$('profileViewSettings').querySelectorAll('.settings-group')];
    expect(groups.map((g) => [document.getElementById(g.getAttribute('aria-labelledby')).textContent, [...g.querySelectorAll('.action-row')].map((r) => r.textContent)])).toEqual([
      ['This browser', ['Table soundsOn']],
      ['Account', ['Change Password', 'Blocked Players0', 'Admin']],
      ['About', [`Privacy Policy${NEW_TAB_NOTE}`, `Terms of Use${NEW_TAB_NOTE}`]],
    ]);
    expect(groups[0].querySelector('.settings-hint').textContent).toBe(SOUND_HINT);
    expect($('profileSoundSwitch').getAttribute('aria-label')).toBe('Table sounds');
    // the hint is the switch's description: a screen reader reads it after the name
    expect(document.getElementById($('profileSoundSwitch').getAttribute('aria-describedby'))).toBe(groups[0].querySelector('.settings-hint'));
    const after = [...$('profileViewSettings').children].slice(3);
    expect(after.map((n) => n.className)).toEqual(['action-list settings-signout', 'danger-zone']);
    expect(after[0].textContent).toBe('Sign Out');
    expect(after[1].querySelector('.action-row').textContent).toBe('Delete Account');
  });

  it('Admin shows only for an admin, and losing the flag moves focus to the row before it', () => {
    open();
    expect($('profileAdminButton').hidden).toBe(true);
    setIsAdmin(true);
    expect($('profileAdminButton').hidden).toBe(false);
    tab('settings').click();
    $('profileAdminButton').focus();
    setIsAdmin(false);
    expect(document.activeElement).toBe($('blockedPlayersToggle'));
  });
});

describe('About links', () => {
  it('Privacy Policy and Terms of Use are real links that open in a new tab, and say so', () => {
    open();
    expect(NEW_TAB_NOTE).toBe(' (opens in a new tab)');
    expect(['profilePrivacyLink', 'profileTermsLink'].map((id) => {
      const a = $(id);
      return [a.tagName, a.textContent, a.getAttribute('href'), a.target, a.rel];
    })).toEqual([
      ['A', `Privacy Policy${NEW_TAB_NOTE}`, '/privacy', '_blank', 'noopener'],
      ['A', `Terms of Use${NEW_TAB_NOTE}`, '/terms', '_blank', 'noopener'],
    ]);
    for (const id of ['profilePrivacyLink', 'profileTermsLink']) {
      const a = $(id);
      // the arrow out, not the in-app chevron; the note is for a screen reader only
      expect([a.classList.contains('action-row--external'), a.classList.contains('action-row--link')]).toEqual([true, false]);
      expect(a.lastElementChild.className).toBe('visually-hidden');
      expect(a.getAttribute('aria-label')).toBeNull();
    }
  });
});

describe('Blocked Players', () => {
  const names = () => [...document.querySelectorAll('#blockedPlayersList .blocked-list__name')].map((n) => n.textContent);
  const unblockButtons = () => [...document.querySelectorAll('#blockedPlayersList button')];

  it('a collapsed row with the count; nobody blocked says so', () => {
    open();
    const toggle = $('blockedPlayersToggle');
    expect([toggle.getAttribute('aria-expanded'), toggle.getAttribute('aria-controls'), toggle.getAttribute('aria-label')]).toEqual(['false', 'blockedPlayersList', 'Blocked Players, 0']);
    expect($('blockedPlayersList').hidden).toBe(true);
    toggle.click();
    expect([toggle.getAttribute('aria-expanded'), $('blockedPlayersList').hidden]).toEqual(['true', false]);
    expect($('blockedPlayersList').textContent).toBe('No blocked players.');
    expect(unblockButtons()).toEqual([]);
    toggle.click();
    expect($('blockedPlayersList').hidden).toBe(true);
  });

  it('lists the names the server sent, as text, each with its own Unblock', () => {
    setBlockedUsers(['Cyrus', EVIL]);
    open();
    expect($('blockedPlayersCount').textContent).toBe('2');
    expect(names()).toEqual(['Cyrus', EVIL]);
    expect($('blockedPlayersList').querySelector('img')).toBeNull();
    expect(unblockButtons().map((b) => [b.textContent, b.getAttribute('aria-label')])).toEqual([['Unblock', 'Unblock Cyrus'], ['Unblock', `Unblock ${EVIL}`]]);
  });

  it('Unblock sends unblockUser once and waits; the server\'s new list redraws the rows', () => {
    setBlockedUsers(['Cyrus', 'Zed']);
    open();
    tab('settings').click();
    $('blockedPlayersToggle').click();
    const [first] = unblockButtons();
    first.focus();
    first.click();
    first.click();
    expect(socket.emitted('unblockUser')).toEqual([{ username: 'Cyrus' }]);
    // waiting, but never `disabled`: a browser takes the focus off a disabled
    // button (jsdom does not), and then nothing could put it back
    expect([first.disabled, first.getAttribute('aria-disabled')]).toEqual([false, 'true']);
    expect(document.activeElement).toBe(first);
    // still listed until the server answers
    expect(names()).toEqual(['Cyrus', 'Zed']);
    setBlockedUsers(['Zed']); // main.js on blockListUpdated {success}
    expect(names()).toEqual(['Zed']);
    expect($('blockedPlayersCount').textContent).toBe('1');
    expect(isUserBlocked('Cyrus')).toBe(false);
    // the list stays open, and focus did not fall out of the page
    expect($('blockedPlayersList').hidden).toBe(false);
    expect(document.activeElement).toBe($('blockedPlayersToggle'));
  });

  it('a refused unblock makes the row usable again', () => {
    setBlockedUsers(['Cyrus']);
    open();
    tab('settings').click();
    $('blockedPlayersToggle').click();
    const pressed = unblockButtons()[0];
    pressed.focus();
    pressed.click();
    expect(pressed.getAttribute('aria-disabled')).toBe('true');
    blockedUsersSettled(); // main.js on blockListUpdated {success: false}
    expect(names()).toEqual(['Cyrus']);
    const [again] = unblockButtons();
    expect([again.disabled, again.getAttribute('aria-disabled')]).toEqual([false, null]);
    // the redraw made a new button: focus is on it, not on the heading row
    expect(again).not.toBe(pressed);
    expect(document.activeElement).toBe(again);
    again.click();
    expect(socket.emitted('unblockUser')).toEqual([{ username: 'Cyrus' }, { username: 'Cyrus' }]);
  });

  it('a redraw leaves focus alone when it is not in the list, and keeps it on another name\'s Unblock', () => {
    setBlockedUsers(['Cyrus', 'Zed']);
    open();
    tab('settings').click();
    $('blockedPlayersToggle').click();
    $('profileSignOutButton').focus();
    unblockButtons()[0].click();
    setBlockedUsers(['Zed']);
    expect(document.activeElement).toBe($('profileSignOutButton'));
    unblockButtons()[0].focus();
    setBlockedUsers(['Zed', 'Bea']); // a block from another device
    expect(document.activeElement).toBe(unblockButtons()[0]);
    expect(document.activeElement.getAttribute('aria-label')).toBe('Unblock Zed');
  });

  it('follows a block made while the profile is open, and stops once it is closed', () => {
    open();
    setBlockedUsers(['Bea']);
    expect(names()).toEqual(['Bea']);
    const list = $('blockedPlayersList');
    removeProfilePage();
    setBlockedUsers(['Bea', 'Cyrus']);
    expect(list.querySelectorAll('.blocked-list__name')).toHaveLength(1);
    expect(getBlockedUsers()).toEqual(['Bea', 'Cyrus']);
  });

  it('the store takes only a list of names', () => {
    setBlockedUsers(null);
    expect(getBlockedUsers()).toEqual([]);
    setBlockedUsers(['a', '', 7, 'a', 'b']);
    expect(getBlockedUsers()).toEqual(['a', 'b']);
  });

  it('the block confirmation says where to unblock', () => {
    showPlayerProfilePage({ username: 'Cyrus', profilePic: 1, stats: {} }, socket, { isBlocked: false });
    $('playerBlockButton').click();
    expect(document.querySelector('#blockUserDialog .dialog-copy').textContent).toBe('You will no longer see their chat messages. You can unblock them from their profile or from Settings on your own profile.');
  });
});

describe('Sign out?', () => {
  const seed = () => {
    sessionStorage.setItem('username', 'me');
    sessionStorage.setItem('sessionToken', 'tok');
  };

  it('Sign Out asks first: a dialog "Sign out?" with Cancel (focused) and a danger Sign Out; nothing is cleared yet', () => {
    seed();
    open();
    tab('settings').click();
    $('profileSignOutButton').click();
    const dialog = document.querySelector('#signOutDialog [role="dialog"]');
    expect(dialog.getAttribute('aria-modal')).toBe('true');
    expect(document.getElementById(dialog.getAttribute('aria-labelledby')).textContent).toBe('Sign out?');
    expect([...dialog.querySelectorAll('button')].map((b) => b.textContent)).toEqual(['Cancel', 'Sign Out']);
    expect($('signOutConfirm').classList.contains('kit-btn--danger')).toBe(true);
    expect(document.activeElement).toBe($('signOutCancel'));
    expect(reload).not.toHaveBeenCalled();
    expect(sessionStorage.getItem('sessionToken')).toBe('tok');
  });

  it('Cancel and Escape keep the player signed in, with the profile still open on Settings', () => {
    seed();
    open();
    tab('settings').click();
    $('profileSignOutButton').focus();
    $('profileSignOutButton').click();
    $('signOutCancel').click();
    expect($('signOutDialog')).toBeNull();
    $('profileSignOutButton').click();
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    expect($('signOutDialog')).toBeNull();
    expect(reload).not.toHaveBeenCalled();
    expect(sessionStorage.getItem('sessionToken')).toBe('tok');
    expect($('profilePageModal')).not.toBeNull();
    expect($('profileViewSettings').hidden).toBe(false);
    expect(document.activeElement).toBe($('profileSignOutButton'));
  });

  it('the dialog\'s Sign Out clears the saved session and reloads, once', () => {
    seed();
    open();
    tab('settings').click();
    $('profileSignOutButton').click();
    $('signOutConfirm').click();
    expect($('signOutDialog')).toBeNull();
    expect(reload).toHaveBeenCalledTimes(1);
    expect(sessionStorage.getItem('sessionToken')).toBeNull();
    expect(sessionStorage.getItem('username')).toBeNull();
  });

  it('a second click does not stack a second dialog; closing the profile closes it', () => {
    open();
    tab('settings').click();
    $('profileSignOutButton').click();
    $('profileSignOutButton').click();
    expect(document.querySelectorAll('#signOutDialog')).toHaveLength(1);
    removeProfilePage();
    expect($('signOutDialog')).toBeNull();
    expect(reload).not.toHaveBeenCalled();
  });
});
