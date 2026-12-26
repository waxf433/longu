import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { request } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { createBridge } from './agent_bridge.mjs';

const token = randomBytes(32).toString('hex');
const chat = '/v1/chat/completions';
const models = '/v1/models';
const question = '/quit @/tmp/file $skill --yolo; echo not-a-command \x1b[2J\u202e 你好';
const payload = {
  model: 'codex', stream: true,
  messages: [{ role: 'system', content: '纯文本' }, { role: 'assistant', content: '收到' },
    { role: 'user', content: question }],
};

// Executed only by a temporary test executable, never by either real CLI.
async function fakeCLI(kind, behavior) {
  const fs = await import('node:fs');
  const { dirname, join } = await import('node:path');
  const args = process.argv.slice(2);
  const log = join(dirname(process.argv[1]), 'calls');
  const record = data => fs.appendFileSync(log, JSON.stringify(data) + '\n');
  const codex = kind === 'codex';
  if (args.length === 1 && args[0] === '--version') {
    record({ version: true });
    console.log(behavior === 'version' ? '0.0.0' : codex ? 'codex-cli 0.177.4' : '0.74.1');
    return;
  }
  const input = fs.readFileSync(0, 'utf8');
  const policy = codex ? null : fs.readFileSync(args[args.indexOf('--policy') + 1], 'utf8');
  record({ args, input, cwd: process.cwd(), files: fs.readdirSync('.'), policy,
    pid: process.pid, env: Object.keys(process.env) });
  const send = value => console.log(JSON.stringify(value));
  console.error('do not expose this diagnostic');
  if (behavior === 'malformed') return console.log('do not expose this raw line');
  if (behavior === 'overflow') return console.log('x'.repeat(2 * 1024 * 1024));
  if (codex) {
    send({ type: 'thread.started', thread_id: 'hidden' });
    send({ type: 'turn.started' });
    send({ type: 'item.completed', item: { type: 'reasoning', text: 'hidden' } });
    if (behavior === 'tool') send({ type: 'item.started', item: { type: 'command_execution' } });
    if (behavior !== 'empty') {
      send({ type: 'item.completed', item: { type: 'agent_message', text: '龙🐲\n骨' } });
    }
  } else {
    send({ type: 'init', model: 'hidden' });
    send({ type: 'message', role: 'user', content: 'hidden' });
    if (behavior === 'tool') send({ type: 'tool_use', tool_name: 'read_file' });
    for (const content of ['龙🐲', '\n骨']) send({ type: 'message', role: 'assistant', delta: true, content });
  }
  if (behavior === 'hang') return void setInterval(() => {}, 60_000);
  if (behavior === 'truncated') return;
  if (behavior === 'error') send({ type: 'error', message: 'hidden' });
  send(codex ? { type: 'turn.completed' } : { type: 'result', status: behavior === 'failed' ? 'error' : 'success' });
  if (behavior === 'exit') process.exitCode = 2;
}

async function fixture(t, { approve, timeoutMs } = {}) {
  const bin = mkdtempSync(join(tmpdir(), 'dragonbone-bridge-test-'));
  const log = join(bin, 'calls');
  const approvals = [];
  const server = createBridge({ token, path: bin, timeoutMs, approve: approve ?? (info => {
    approvals.push(info);
    return true;
  }) });
  t.after(async () => {
    server.cancelTurn();
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    rmSync(bin, { recursive: true, force: true });
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');

  function install(kind, behavior = 'success', mode = 0o700) {
    assert.ok(['codex', 'gemini'].includes(kind));
    writeFileSync(join(bin, kind), `#!${process.execPath}\n(${fakeCLI})('${kind}', '${behavior}');\n`, { mode });
  }
  function calls() {
    return existsSync(log) ? readFileSync(log, 'utf8').trim().split('\n').map(s => JSON.parse(s)) : [];
  }
  function open({ path = chat, method = path === models ? 'GET' : 'POST', body = payload, headers = {} } = {}) {
    const req = request({ host: '127.0.0.1', port: server.address().port, path, method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json; charset=utf-8', ...headers },
      agent: false, timeout: 8000 }, () => {});
    const reply = once(req, 'response');
    req.once('timeout', () => req.destroy(new Error('test request timeout')));
    req.end(method === 'POST' ? (typeof body === 'string' ? body : JSON.stringify(body)) : undefined);
    return reply.then(([res]) => res);
  }
  async function send(options) {
    const res = await open(options);
    const chunks = [];
    for await (const chunk of res) chunks.push(chunk);
    return { status: res.statusCode, headers: res.headers, text: Buffer.concat(chunks).toString('utf8') };
  }
  return { install, calls, send, open, approvals };
}

test('rejects missing, short, repeated, non-ASCII and control-character secrets', () => {
  for (const value of [null, '', 'short', 'A'.repeat(48), token + '汉', token + '\n', token + ' ', token.repeat(5)]) {
    assert.throws(() => createBridge({ token: value }), /DRAGONBONE_BRIDGE_TOKEN/);
  }
});

test('rejects bad host, browser traffic, missing/wrong/duplicate bearer, and non-exact routes', async t => {
  const f = await fixture(t);
  f.install('codex');
  for (const [headers, status] of [
    [{ Host: 'localhost:3436' }, 403], [{ Origin: 'null' }, 403], [{ Referer: 'https://example.org/' }, 403],
    [{ 'Sec-Fetch-Site': 'cross-site' }, 403], [{ Authorization: '' }, 401],
    [{ Authorization: `Bearer ${token.split('').reverse().join('')}` }, 401],
    [{ Authorization: [`Bearer ${token}`, `Bearer ${token}`] }, 401],
  ]) {
    for (const path of [chat, models]) {
      const result = await f.send({ path, headers });
      assert.equal(result.status, status);
      assert.equal(result.headers['access-control-allow-origin'], undefined);
    }
  }
  for (const path of [chat + '/', chat + '?x=1', '/v1/../v1/chat/completions', '/v1/run', '/v1/%6dodels']) {
    assert.equal((await f.send({ path })).status, 404);
  }
  assert.equal((await f.send({ method: 'OPTIONS' })).status, 404);
  assert.equal(f.approvals.length, 0);
  assert.deepEqual(f.calls(), []);
});

test('model listing only checks executable files, not login, version or inference', async t => {
  const f = await fixture(t);
  async function listed() {
    const result = await f.send({ path: models });
    assert.equal(result.status, 200);
    return JSON.parse(result.text).data;
  }
  assert.deepEqual(await listed(), []);
  assert.equal((await f.send()).status, 503);
  f.install('gemini');
  f.install('codex', 'success', 0o600);
  assert.deepEqual(await listed(), [{ id: 'gemini-cli', object: 'model' }]);
  assert.deepEqual(f.calls(), []);
});

test('rejects command selection, tool calls, multimodal/oversized input and invalid JSON', async t => {
  const f = await fixture(t);
  f.install('codex');
  for (const patch of [
    { model: '/bin/sh' }, { model: 'codex --help' }, { model: 'constructor' }, { stream: false },
    { command: 'echo hello' }, { args: [] }, { tools: [] }, { messages: [] }, { messages: [null] },
    { messages: [{ role: 'tool', content: 'x' }] }, { messages: [{ role: 'user', content: [1] }] },
    { messages: [{ role: 'user', content: 'x', tool_calls: [] }] },
    { messages: [{ role: 'user', content: '\ud800' }] }, { messages: Array(129).fill(payload.messages[2]) },
  ]) assert.equal((await f.send({ body: { ...payload, ...patch } })).status, 400);
  assert.equal((await f.send({ body: '{' })).status, 400);
  assert.equal((await f.send({ body: 'x'.repeat(256 * 1024 + 1) })).status, 413);
  assert.equal((await f.send({ headers: { 'Content-Type': 'text/plain' } })).status, 415);
  assert.deepEqual(f.approvals, []);
  assert.deepEqual(f.calls(), []);
});

function checkFailure(result) {
  assert.equal(result.status, 200);
  assert.match(result.text, /event: error\ndata: \{"error":/);
  assert.doesNotMatch(result.text, /hidden|do not expose|"stop"|\[DONE\]/);
}

test('declining terminal approval runs nothing, even --version', async t => {
  const f = await fixture(t, { approve: () => false });
  f.install('codex');
  checkFailure(await f.send());
  assert.deepEqual(f.calls(), []);
});

for (const model of ['codex', 'gemini-cli']) {
  test(`${model}: sends text by stdin, restricts CLI permissions and streams valid OpenAI frames`, async t => {
    const f = await fixture(t);
    f.install(model === 'codex' ? 'codex' : 'gemini');
    const result = await f.send({ body: { ...payload, model } });
    assert.equal(result.status, 200);
    assert.match(result.headers['content-type'], /^text\/event-stream/);
    assert.doesNotMatch(result.text, /hidden|do not expose|event: error/);
    const data = result.text.split('\n\n').filter(s => s.startsWith('data: ')).map(s => s.slice(6));
    assert.equal(data.pop(), '[DONE]');
    const frames = data.map(s => JSON.parse(s));
    assert.ok(frames.every(chunk => chunk.model === model && chunk.object === 'chat.completion.chunk'));
    assert.equal(frames.pop().choices[0].finish_reason, 'stop');
    assert.ok(frames.every(chunk => chunk.choices[0].finish_reason === null));
    assert.equal(frames.map(chunk => chunk.choices[0].delta.content).join(''), '龙🐲\n骨');
    assert.equal(f.approvals.length, 1);
    assert.ok(f.approvals[0].startsWith(model));
    assert.doesNotMatch(f.approvals[0], /\x1b|\u202e|not-a-command|你好/);
    const calls = f.calls();
    assert.equal(calls.length, 2);
    const { args, input, cwd, policy, files, env } = calls[1];
    assert.deepEqual(files, []);
    assert.equal(existsSync(cwd), false);
    assert.ok(env.every(key => ['PATH', 'LANG', 'NO_BROWSER', 'HOME'].includes(key)));
    assert.doesNotMatch(args.join(' '), /not-a-command|--yolo|--dangerously|auto_edit|--trust/);
    assert.doesNotMatch(input, /@|\$skill/);
    assert.deepEqual(JSON.parse(input.split('\n')[1]), payload.messages);
    if (model === 'codex') {
      assert.ok(args.includes('read-only') && args.includes('--ignore-user-config') && args.includes('--ephemeral'));
      assert.equal(args[args.indexOf('--ask-for-approval') + 1], 'never');
      assert.equal(args.at(-1), '-');
    } else {
      assert.equal(args[args.indexOf('--approval-mode') + 1], 'plan');
      assert.ok(args.includes('stream-json'));
      assert.equal(args[args.indexOf('--extensions') + 1], 'none');
      assert.match(args[args.indexOf('--allowed-mcp-server-names') + 1], /^dragonbone-none-[a-f0-9]{32}$/);
      assert.match(policy, /toolName = "\*"\ndecision = "deny"/);
    }
  });
}

test('unknown version and CLI failures never get a successful trailer or automatic retry', async t => {
  const f = await fixture(t);
  for (const behavior of ['version', 'exit', 'truncated', 'empty', 'error', 'malformed', 'tool', 'overflow', 'failed']) {
    const before = f.calls().length;
    const gemini = behavior === 'failed';
    f.install(gemini ? 'gemini' : 'codex', behavior);
    checkFailure(await f.send({ body: gemini ? { ...payload, model: 'gemini-cli' } : payload }));
    assert.equal(f.calls().length - before, behavior === 'version' ? 1 : 2);
  }
});

test('late approval after cancellation cannot start even a version check', async t => {
  let signalAborted;
  const cancelled = new Promise(resolve => { signalAborted = resolve; });
  const f = await fixture(t, { approve: async (_, signal) => {
    await once(signal, 'abort');
    signalAborted();
    return true;
  } });
  f.install('codex');
  const res = await f.open();
  res.destroy();
  await cancelled;
  assert.deepEqual(f.calls(), []);
});

test('deadline kills the CLI even after partial assistant output', async t => {
  const f = await fixture(t, { timeoutMs: 2000 });
  f.install('codex', 'hang');
  const result = await f.send();
  checkFailure(result);
  assert.match(result.text, /龙🐲/);
  const calls = f.calls();
  assert.equal(calls.length, 2);
  assert.throws(() => process.kill(calls[1].pid, 0), { code: 'ESRCH' });
});

test('busy returns 429; closing an SSE client terminates its CLI without replay', async t => {
  const f = await fixture(t, { timeoutMs: 12_000 });
  f.install('gemini', 'hang');
  const res = await f.open({ body: { ...payload, model: 'gemini-cli' } });
  res.setEncoding('utf8');
  let partial = '';
  for await (const chunk of res) {
    partial += chunk;
    if (partial.includes('龙🐲')) {
      assert.equal((await f.send()).status, 429);
      res.destroy();
      break;
    }
  }
  assert.match(partial, /龙🐲/);
  const calls = f.calls();
  assert.equal(calls.length, 2);
  for (let i = 0; i < 100 && existsSync(calls[1].cwd); i++) await delay(10);
  assert.equal(existsSync(calls[1].cwd), false);
  assert.throws(() => process.kill(calls[1].pid, 0), { code: 'ESRCH' });
  assert.equal(f.approvals.length, 1);
  assert.equal(f.calls().length, 2);
});
