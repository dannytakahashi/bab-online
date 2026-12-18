/**
 * Game-notification devices (pushDevices, server/push/devices.js) follow
 * the account: a deletion removes them (the old name of an unfinished
 * rename too), an admin rename and a merge move them to the new / kept name.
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
