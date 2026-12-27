/**
 * Game-notification devices (pushDevices, server/push/devices.js) follow
 * the account: a deletion removes them (the old name of an unfinished
 * rename too), an admin rename and a merge move them to the new / kept name.
 * So do the widgets' push addresses (widgetDevices, push/widgetDevices.js),
 * whose updatedAt (their TTL) only the widget itself refreshes.
 */

'use strict';

const { createMemoryDb } = require('../../testUtils/memoryDb');
const { eraseAccount } = require('../accountDelete');
const { renameEverywhere } = require('../accountRename');
const { planMerge, applyMerge } = require('../accountMerge');

const tok = (c) => c.repeat(64);
const device = (username, c) => ({ username, platform: 'ios', token: tok(c), environment: 'production', caps: [], createdAt: new Date(), updatedAt: new Date() });
const owners = async (db) => (await db.pushDevices.find({}).toArray()).map((r) => [r.username, r.token]).sort();

test('deleting an account deletes its devices and nobody else\'s', async () => {
    const db = createMemoryDb({
        users: [{ username: 'Alan' }, { username: 'Bea' }],
        pushDevices: [device('Alan', '1'), device('Alan', '2'), device('Bea', '3')]
    });
    const alan = await db.users.findOne({ username: 'Alan' });
    const out = await eraseAccount(db, alan);
    expect(out.pushDevices).toBe(2);
    expect(await owners(db)).toEqual([['Bea', tok('3')]]);
});

test('deleting an account with an unfinished rename also deletes the old name\'s devices', async () => {
    const db = createMemoryDb({
        users: [{ username: 'Alan', renamePending: { from: 'alan_old', at: new Date() } }],
        pushDevices: [device('alan_old', '1'), device('Alan', '2')]
    });
    const alan = await db.users.findOne({ username: 'Alan' });
    const out = await eraseAccount(db, alan);
    expect(out.pushDevices).toBe(2);
    expect(await owners(db)).toEqual([]);
});

test('an admin rename moves the devices to the new name', async () => {
    const db = createMemoryDb({
        users: [{ username: 'Alan' }],
        pushDevices: [device('alan_old', '1'), device('Bea', '2')]
    });
    const alan = await db.users.findOne({ username: 'Alan' });
    const out = await renameEverywhere(db, 'alan_old', 'Alan', { selfId: alan._id });
    expect(out.pushDevices).toBe(1);
    expect(await owners(db)).toEqual([['Alan', tok('1')], ['Bea', tok('2')]]);
});

test('a merge moves a retired source\'s devices to the kept account', async () => {
    const db = createMemoryDb({
        users: [{ username: 'Alan', stats: {} }, { username: 'alan2', stats: {} }],
        pushDevices: [device('alan2', '1'), device('Alan', '2')]
    });
    const plan = await planMerge(db, { target: 'Alan', sources: ['alan2'] });
    expect(plan.errors).toEqual([]);
    const result = await applyMerge(db, plan);
    expect(result.retired).toEqual(['alan2']);
    expect(result.pushDevices).toBe(1);
    expect(await owners(db)).toEqual([['Alan', tok('1')], ['Alan', tok('2')]]);
});

describe('widgetDevices', () => {
    const seen = new Date('2026-12-20T00:00:00Z');
    const widget = (username, c) => ({ username, platform: 'ios', token: tok(c), environment: 'production', createdAt: seen, updatedAt: seen });
    const widgets = (db) => db.widgetDevices.all().map((r) => [r.username, r.token, r.updatedAt]).sort();

    test('deleting an account deletes them, under the old name of an unfinished rename too', async () => {
        const db = createMemoryDb({
            users: [{ username: 'Alan', renamePending: { from: 'alan_old', at: new Date() } }, { username: 'Bea' }],
            widgetDevices: [widget('alan_old', '1'), widget('Alan', '2'), widget('Bea', '3')]
        });
        const out = await eraseAccount(db, await db.users.findOne({ username: 'Alan' }));
        expect(out.widgetDevices).toBe(2);
        expect(widgets(db)).toEqual([['Bea', tok('3'), seen]]);
    });

    test('an admin rename moves them', async () => {
        const db = createMemoryDb({ users: [{ username: 'Alan' }], widgetDevices: [widget('alan_old', '1'), widget('Bea', '2')] });
        const alan = await db.users.findOne({ username: 'Alan' });
        const out = await renameEverywhere(db, 'alan_old', 'Alan', { selfId: alan._id });
        expect(out.widgetDevices).toBe(1);
        expect(widgets(db)).toEqual([['Alan', tok('1'), seen], ['Bea', tok('2'), seen]]);
    });

    test('a merge moves a retired source\'s', async () => {
        const db = createMemoryDb({
            users: [{ username: 'Alan', stats: {} }, { username: 'alan2', stats: {} }],
            widgetDevices: [widget('alan2', '1'), widget('Alan', '2')]
        });
        const result = await applyMerge(db, await planMerge(db, { target: 'Alan', sources: ['alan2'] }));
        expect(result).toMatchObject({ retired: ['alan2'], widgetDevices: 1 });
        expect(widgets(db)).toEqual([['Alan', tok('1'), seen], ['Alan', tok('2'), seen]]);
    });
});
