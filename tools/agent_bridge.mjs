// Manual, loopback-only Dragonbone bridge. No login, credential import or shell.
import { spawn } from 'node:child_process';
import { randomBytes, timingSafeEqual } from 'node:crypto';
import { accessSync, constants, mkdirSync, mkdtempSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { delimiter, isAbsolute, join, resolve } from 'node:path';
import { createInterface } from 'node:readline/promises';
import { pathToFileURL } from 'node:url';

const host = '127.0.0.1';
const maxBody = 256 * 1024;
const providers = new Map([
  ['codex', { command: 'codex', version: 'codex-cli 0.177.4' }],
  ['gemini-cli', { command: 'gemini', version: '0.74.1' }],
]);

function argumentsFor(model, dir) {
  if (model === 'codex') {
    return [
      '--no-daemon', '--ask-for-approval', 'never', 'exec', '--json',
      '--sandbox', 'read-only', '--ephemeral', '--skip-git-repo-check',
      '--ignore-user-config', '-c', 'web_search="disabled"',
      ...['shell_tool', 'unified_exec', 'shell_snapshot', 'apps', 'hooks', 'plugins',
        'multi_agent', 'browser_use', 'computer_use', 'view_image', 'image_generation',
        'daemon_auto_start', 'skill_mcp_dependency_install'].flatMap(k => ['--disable', k]),
      '-',
    ];
  }
  if (model !== 'gemini-cli' || dir.includes(',')) throw new Error();
  // Outside the empty cwd. A deny rule is necessary even in plan mode: the CLI
  // may revert to default approval mode for an untrusted folder.
  const policy = join(dir, 'deny.toml');
  writeFileSync(policy, '[[rule]]\ntoolName = "*"\ndecision = "deny"\npriority = 999\n',
    { mode: 0o600, flag: 'wx' });
  // An empty MCP allowlist means "allow all" in this CLI. Supply a fresh name
  // that won't coincide with an installed server, not a well-known placeholder.
  const noServer = `dragonbone-none-${randomBytes(16).toString('hex')}`;
  return [
    '--output-format', 'stream-json', '--approval-mode', 'plan', '--policy', policy,
    '--extensions', 'none', '--allowed-mcp-server-names', noServer,
    '--prompt', 'Respond in plain text only. Do not use tools.',
  ];
}

function executable(command, path) {
  for (const directory of path.split(delimiter)) {
    if (!isAbsolute(directory)) continue;
    const file = join(directory, command);
    try {
      if (!statSync(file).isFile()) continue;
      accessSync(file, constants.X_OK);
      return file;
    } catch { /* Not installed or not executable here. */ }
  }
}

// Expose only assistant text. Reject unknown events, tools, errors, a missing
// terminal event, or any events following it. Exit code is checked separately.
function eventReader(model, emit) {
  let done = false;
  let nonempty = false;
  let bytes = 0;
  function content(text) {
    if (typeof text !== 'string' || !text.isWellFormed()) throw new Error();
    bytes += Buffer.byteLength(text);
    if (bytes > 768 * 1024) throw new Error();
    if (text.trim()) nonempty = true;
    emit(text);
  }
  return {
    read(line) {
      const event = JSON.parse(line);
      if (done || event.error != null) throw new Error();
      if (model === 'codex') {
        switch (event.type) {
          case 'thread.started': case 'turn.started': return;
          case 'item.started': case 'item.updated': case 'item.completed': {
            const item = event.item;
            if (item.type === 'reasoning') return;
            if (item.type !== 'agent_message') throw new Error();
            if (event.type === 'item.completed' && item.phase !== 'commentary') content(item.text);
            return;
          }
          case 'turn.completed': done = true; return;
          default: throw new Error();
        }
      }
      switch (event.type) {
        case 'init': return;
        case 'message':
          if (event.role === 'user') return;
          if (event.role !== 'assistant' || event.delta !== true) throw new Error();
          content(event.content);
          return;
        case 'result':
          if (event.status !== 'success') throw new Error();
          done = true;
          return;
        default: throw new Error();
      }
    },
    finish() {
      if (!done || !nonempty) throw new Error();
    },
  };
}

// Each invocation owns a POSIX process group, including a CLI's normal wrappers.
// Keep the slot until close so cancellation cannot race the following request.
function run(file, args, input, options, signal, onLine) {
  signal.throwIfAborted();
  return new Promise((resolve, reject) => {
    const child = spawn(file, args, { ...options, detached: true, shell: false, stdio: 'pipe' });
    let failed = false;
    function stop() {
      if (failed) return;
      failed = true;
      if (child.pid) {
        try { process.kill(-child.pid, 'SIGKILL'); }
        catch { child.kill('SIGKILL'); }
      }
      // Even a detached grandchild retaining an inherited fd must not keep
      // the bridge waiting for EOF after the CLI has been reaped.
      for (const pipe of child.stdio) pipe?.destroy();
    }
    signal.addEventListener('abort', stop, { once: true });
    let size = 0;
    let pending = '';
    const decoder = new TextDecoder('utf-8', { fatal: true });
    child.on('error', stop);
    for (const pipe of [child.stdin, child.stdout, child.stderr]) pipe.on('error', stop);
    child.stderr.on('data', chunk => {
      if ((size += chunk.length) > 2 * 1024 * 1024) stop();
    });
    child.stdout.on('data', chunk => {
      if (failed) return;
      if ((size += chunk.length) > 2 * 1024 * 1024) return stop();
      try {
        const lines = (pending + decoder.decode(chunk, { stream: true })).split('\n');
        pending = lines.pop();
        for (const line of lines) if (line.trim()) onLine(line);
      } catch { stop(); }
    });
    child.once('close', code => {
      signal.removeEventListener('abort', stop);
      try {
        if (failed || code !== 0) throw new Error();
        pending += decoder.decode();
        if (pending.trim()) onLine(pending);
        resolve();
      } catch { reject(new Error()); }
    });
    child.stdin.end(input);
  });
}

async function invoke({ model, messages }, file, path, signal, emit) {
  const dir = mkdtempSync(resolve(tmpdir(), 'dragonbone-cli-'));
  try {
    const env = { PATH: path, HOME: process.env.HOME, LANG: 'C.UTF-8', NO_BROWSER: 'true' };
    const versions = [];
    await run(file, ['--version'], '', { env, cwd: dir }, signal, line => versions.push(line.trim()));
    if (versions.length !== 1 || versions[0] !== providers.get(model).version) throw new Error();
    const cwd = join(dir, 'work');
    mkdirSync(cwd, { mode: 0o700 });
    // No leading slash commands, @file includes or $skill mentions in the CLI input.
    const transcript = JSON.stringify(messages).replaceAll('@', '\\u0040').replaceAll('$', '\\u0024');
    const input = `Reply to the last user in this JSON chat. Text only; no tools or file access.\n${transcript}\n`;
    const reader = eventReader(model, emit);
    await run(file, argumentsFor(model, dir), input, { env, cwd }, signal, reader.read);
    reader.finish();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function validBody(body) {
  return body?.stream === true && providers.has(body.model) && Object.keys(body).length === 3 &&
    Array.isArray(body.messages) && body.messages.length > 0 && body.messages.length <= 128 &&
    body.messages.every(m => ['system', 'user', 'assistant'].includes(m?.role) &&
      typeof m.content === 'string' && m.content.isWellFormed() && Object.keys(m).length === 2) &&
    body.messages.some(m => m.role === 'user' && m.content.trim());
}

function summary({ model, messages }) {
  const roles = ['system', 'user', 'assistant'].map(role =>
    `${role}: ${messages.filter(m => m.role === role).length}`);
  const size = messages.reduce((n, m) => n + Buffer.byteLength(m.content), 0);
  return `${model} · ${messages.length} 条消息（${roles.join('，')}）· ${size} 字节`;
}

async function terminalApproval(description, signal) {
  if (!process.stdin.isTTY || !process.stderr.isTTY) return false;
  const rl = createInterface({ input: process.stdin, output: process.stderr });
  rl.once('SIGINT', () => process.emit('SIGINT'));
  const challenge = randomBytes(3).toString('hex');
  try {
    const prompt = `\n${description}\n将检查 CLI 版本并发送本轮对话，可能计费。` +
      `仅确认自己刚发起的请求！输入 ${challenge} 同意，其他输入拒绝：`;
    const answer = await Promise.race([
      new Promise(resolve => rl.once('close', () => resolve(null))), // e.g. Ctrl+D
      rl.question(prompt, { signal }),
    ]);
    return answer === challenge;
  } finally { rl.close(); }
}

function json(res, status, value) {
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(value));
}

function rejectRequest(res, status) {
  json(res, status, { error: { message: 'Bridge request rejected', code: status } });
}

// Options other than the token are for offline tests, never supplied over HTTP.
export function createBridge({ token = process.env.DRAGONBONE_BRIDGE_TOKEN,
  path = process.env.PATH ?? '', approve = terminalApproval, timeoutMs = 240_000 } = {}) {
  if (typeof token !== 'string' || !/^[\x21-\x7e]{32,256}$/.test(token) || new Set(token).size < 10) {
    throw new Error('DRAGONBONE_BRIDGE_TOKEN: 需要 32–256 位独立随机可见 ASCII，至少 10 种字符。');
  }
  const expected = Buffer.from(`Bearer ${token}`);
  const search = path.split(delimiter).filter(p => isAbsolute(p)).join(delimiter);
  let active;
  async function handle(req, res) {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('Connection', 'close');
    const h = req.headersDistinct;
    if (req.socket.remoteAddress !== host || h.host?.length !== 1 ||
        h.host[0] !== `${host}:${req.socket.localPort}` || h.origin || h.referer ||
        Object.keys(h).some(k => k.startsWith('sec-fetch-')) || h.upgrade || h.expect) {
      return rejectRequest(res, 403);
    }
    const supplied = Buffer.from(h.authorization?.[0] ?? '');
    if (h.authorization?.length !== 1 || supplied.length !== expected.length ||
        !timingSafeEqual(supplied, expected)) return rejectRequest(res, 401);
    if (req.url === '/v1/models' && req.method === 'GET') {
      if (h['transfer-encoding'] || Number(req.headers['content-length'] ?? 0) !== 0) return rejectRequest(res, 400);
      const data = [];
      for (const [id, { command }] of providers) {
        if (executable(command, search)) data.push({ id, object: 'model' });
      }
      return json(res, 200, { object: 'list', data });
    }
    if (req.url !== '/v1/chat/completions' || req.method !== 'POST') return rejectRequest(res, 404);
    if (h['content-type']?.length !== 1 || h['content-encoding'] ||
        !/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers['content-type'])) {
      return rejectRequest(res, 415);
    }
    if (active) return rejectRequest(res, 429);
    let size = 0;
    const chunks = [];
    if (Number(req.headers['content-length']) > maxBody) return rejectRequest(res, 413);
    for await (const chunk of req.iterator({ destroyOnReturn: false })) {
      if ((size += chunk.length) > maxBody) return rejectRequest(res, 413);
      chunks.push(chunk);
    }
    let body;
    try { body = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks))); }
    catch { return rejectRequest(res, 400); }
    if (!validBody(body)) return rejectRequest(res, 400);
    const file = executable(providers.get(body.model).command, search);
    if (!file) return rejectRequest(res, 503);
    if (active) return rejectRequest(res, 429);
    if (res.destroyed) return;
    const controller = active = new AbortController();
    const { signal } = controller;
    const cancel = () => controller.abort();
    res.once('close', cancel);
    const timer = setTimeout(cancel, timeoutMs);
    const heartbeat = setInterval(() => res.write(': waiting\n\n'), 15_000);
    const id = `chatcmpl-${randomBytes(12).toString('hex')}`;
    const created = Math.floor(Date.now() / 1000);
    let budget = 4 * 1024 * 1024;
    function frame(delta, finish_reason = null) {
      const data = JSON.stringify({ id, object: 'chat.completion.chunk', created, model: body.model,
        choices: [{ index: 0, delta, finish_reason }] });
      if ((budget -= Buffer.byteLength(data)) < 0) throw new Error();
      res.write(`data: ${data}\n\n`);
    }
    try {
      res.writeHead(200, { 'Content-Type': 'text/event-stream; charset=utf-8' });
      res.write(': waiting for terminal approval\n\n');
      if (!await approve(summary(body), signal)) throw new Error();
      signal.throwIfAborted();
      await invoke(body, file, search, signal, text => {
        while (text) {
          // Keep individual SSE lines below Flutter's framing limit; never split UTF-16 pairs.
          const n = /[\ud800-\udbff]/.test(text.charAt(8191)) ? 8191 : 8192;
          frame({ content: text.slice(0, n) });
          text = text.slice(n);
        }
      });
      signal.throwIfAborted();
      frame({}, 'stop');
      res.end('data: [DONE]\n\n');
    } catch {
      if (!res.destroyed) res.end('event: error\ndata: {"error":{"message":"CLI request did not complete"}}\n\n');
    } finally {
      clearInterval(heartbeat);
      clearTimeout(timer);
      res.off('close', cancel);
      active = undefined;
    }
  }
  const server = createServer({ maxHeaderSize: 8192, headersTimeout: 10_000,
    requestTimeout: 15_000, connectionsCheckingInterval: 1000 }, (req, res) => {
    handle(req, res).catch(() => {
      if (!res.destroyed && !res.headersSent) rejectRequest(res, 500);
      else res.destroy();
    });
  });
  server.maxConnections = 12;
  server.maxRequestsPerSocket = 1;
  server.on('checkContinue', (_, res) => rejectRequest(res, 417));
  server.cancelTurn = () => active?.abort();
  return server;
}

function main() {
  let server;
  try { server = createBridge(); }
  catch (error) { console.error(error.message); process.exitCode = 1; return; }
  delete process.env.DRAGONBONE_BRIDGE_TOKEN;
  if (parseInt(process.versions.node, 10) < 22 || process.platform === 'win32' ||
      !process.stdin.isTTY || !process.stderr.isTTY) {
    console.error('请在 POSIX 主机的交互终端中使用 Node.js 22+ 手动启动。');
    process.exitCode = 1;
    return;
  }
  const shutdown = () => {
    server.cancelTurn();
    server.close();
    server.closeAllConnections();
  };
  for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.once(signal, shutdown);
  server.on('error', () => { console.error('本机桥启动或监听失败。'); process.exitCode = 1; shutdown(); });
  server.listen(3436, host, () => console.error('龙骨 CLI 桥：http://127.0.0.1:3436/v1 · 逐轮确认 · Ctrl+C 停止'));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
