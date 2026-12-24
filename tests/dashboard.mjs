// node tests/dashboard.mjs: plays three made-up days (play.luau) against the dashboard's real code, and checks that
// it ends up with the same numbers. Needs the dashboard's repo next to this one, or its path in DASHBOARD.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const root = path.resolve(import.meta.dirname, '..');
const collector = path.join(process.env.DASHBOARD || path.join(root, '..', 'Game-Stats-Dashboard'), 'collector', 'src');
const load = (file) => import(path.join(collector, file));
const [{ openDatabase }, { openMinutes }, { createPushed }, { createSetup }, { createAuth }, { createServer }, { buildViews }] =
  await Promise.all(['db.js', 'minutes.js', 'pushed.js', 'setup.js', 'auth.js', 'server.js', 'views.js'].map(load));

const START = 1_790_035_200; // midnight UTC
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'game-stats-'));
const db = openDatabase(path.join(dir, 'stats.db')), minutes = openMinutes(path.join(dir, 'minutes.db'));
let clock = START;
const now = () => clock;
db.putMember({ id: '9', username: 'sam', displayName: 'Sam', role: 'member' }, clock);
const pushed = createPushed({ db, minutes, now });
const setup = createSetup({ db, pushed, roblox: {}, publicUrl: 'https://stats.example', now });
const auth = createAuth({ db, secret: 'a-long-enough-secret-for-tests-123', publicUrl: 'https://stats.example' });
const http = createServer({ auth, pushed, setup, allowedOrigins: [], getView: () => null, health: () => ({ ok: true }), log: () => {} });
let posts = 0;
http.prependListener('request', (request) => {
  posts++;
  clock = Math.max(clock, Number(request.headers['x-test-now']) || 0);
});
await new Promise((resolve) => http.listen(0, '127.0.0.1', resolve));

try {
  const game = pushed.add({ universeId: 500, placeId: 501, name: "Sam's Tower" }, '9');
  const code = pushed.newCode(game.id);
  const { stdout } = await promisify(execFile)('lune', ['run', 'tests/play'], {
    cwd: root, maxBuffer: 1 << 26, env: { ...process.env, START, CODE: code, BASE: `http://127.0.0.1:${http.address().port}` },
  });
  const played = JSON.parse(stdout.trim().split('\n').at(-1));
  assert.deepEqual([Object.values(played.refused), played.warnings], [[], ["[GameStats] the dashboard can't be reached: ConnectFail"]], 'said once while it was off');

  // Everything the game has, the dashboard has (the last minute may still be on its way)
  const got = {};
  for (let day = Math.floor(START / 86400); day <= Math.floor(clock / 86400); day++) {
    for (let shard = 0; shard < game.shards; shard++) {
      for (const [name, amount] of Object.entries(db.entry(game.id, `D${day}_${shard}`)?.value?.c || {})) got[name] = (got[name] || 0) + amount;
    }
  }
  for (const [name, amount] of Object.entries(played.totals)) {
    const slack = name === 'playtime' ? 240 : 0;
    assert.ok(Math.abs((got[name] || 0) - amount) <= slack, `${name}: the game has ${amount}, the dashboard ${got[name]}`);
  }
  assert.equal(game.shards, 3);
  assert.equal(db.feedback([game.id]).length, played.feedback);

  // And its pages show it
  const views = buildViews(pushed.games, db, clock);
  const read = (name) => JSON.parse(views.get(name).json);
  const overview = read('/v1/overview?range=7d');
  assert.equal(overview.kpis.online, 2);
  assert.equal(overview.kpis.robux, played.totals.robux);
  const funnels = JSON.stringify(read(`/v1/games/${game.id}/funnels?range=7d`));
  for (const words of ['First minutes', 'First click', 'Coming back', 'First Robux']) assert.ok(funnels.includes(words), words);
  const live = JSON.stringify(read(`/v1/games/${game.id}/live`));
  assert.ok(live.includes('player7') && live.includes('player2'));
  const money = JSON.stringify(read(`/v1/games/${game.id}/money?range=7d`));
  assert.ok(money.includes('100 Gems') && money.includes('VIP'));
  if (process.argv.includes('--show')) for (const page of ['overview?range=7d', 'funnels?range=7d', 'money?range=7d', 'live']) console.log(page, JSON.stringify(read(`/v1/games/${game.id}/${page}`), null, 1));
  console.log(`The dashboard has everything: ${Object.keys(played.totals).length} counters, ${played.feedback} messages, ${posts} posts.`);
} finally {
  http.close();
  db.close();
  minutes.close();
  fs.rmSync(dir, { recursive: true, force: true });
}
