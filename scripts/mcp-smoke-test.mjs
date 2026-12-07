#!/usr/bin/env node
/**
 * MCP stdio smoke test.
 *
 * Spawns a built MCP server, performs the initialize handshake, lists its tools,
 * and exits non-zero on failure. Zero dependencies.
 *
 * Usage:
 *   node scripts/mcp-smoke-test.mjs dist/index.js
 *   node scripts/mcp-smoke-test.mjs dist/index.js --call get_repository --args '{"owner":"nodejs","repo":"node"}'
 */
import { spawn } from "node:child_process";
import { createInterface } from "node:readline";

const argv = process.argv.slice(2);
const target = argv.find((arg) => !arg.startsWith("--")) ?? "dist/index.js";
const callIndex = argv.indexOf("--call");
const toolName = callIndex >= 0 ? argv[callIndex + 1] : undefined;
const argsIndex = argv.indexOf("--args");
const toolArgs = argsIndex >= 0 ? JSON.parse(argv[argsIndex + 1]) : {};

const child = spawn(process.execPath, [target], {
  stdio: ["pipe", "pipe", "inherit"],
});

const pending = new Map();
let nextId = 1;

createInterface({ input: child.stdout }).on("line", (line) => {
  const trimmed = line.trim();
  if (!trimmed) return;
  let message;
  try {
    message = JSON.parse(trimmed);
  } catch {
    // Not protocol output; ignore.
    return;
  }
  const waiter = message.id !== undefined ? pending.get(message.id) : undefined;
  if (waiter) {
    pending.delete(message.id);
    waiter(message);
  }
});

function send(payload) {
  child.stdin.write(`${JSON.stringify(payload)}\n`);
}

function request(method, params) {
  const id = nextId++;
  return new Promise((resolve, reject) => {
    pending.set(id, resolve);
    send({ jsonrpc: "2.0", id, method, params });
    setTimeout(() => {
      if (pending.has(id)) {
        pending.delete(id);
        reject(new Error(`timed out after 15s waiting for ${method}`));
      }
    }, 15_000).unref();
  });
}

function finish(code) {
  child.kill();
  process.exit(code);
}

const hardStop = setTimeout(() => {
  console.error("FAIL: server did not respond within 20s");
  finish(1);
}, 20_000);

try {
  const init = await request("initialize", {
    protocolVersion: "2024-11-05",
    capabilities: {},
    clientInfo: { name: "mcp-smoke-test", version: "1.0.0" },
  });
  if (init.error) throw new Error(`initialize rejected: ${JSON.stringify(init.error)}`);

  send({ jsonrpc: "2.0", method: "notifications/initialized" });

  const listed = await request("tools/list", {});
  if (listed.error) throw new Error(`tools/list failed: ${JSON.stringify(listed.error)}`);

  const tools = listed.result?.tools ?? [];
  if (tools.length === 0) throw new Error("server exposed no tools");

  const info = init.result?.serverInfo ?? {};
  console.log(`OK: ${info.name ?? "server"} ${info.version ?? ""} exposes ${tools.length} tool(s):`);
  for (const tool of tools) {
    console.log(`  - ${tool.name}: ${tool.description ?? ""}`);
  }

  if (toolName) {
    if (!tools.some((tool) => tool.name === toolName)) {
      throw new Error(`tool "${toolName}" is not registered`);
    }
    const called = await request("tools/call", { name: toolName, arguments: toolArgs });
    if (called.error) throw new Error(`tools/call failed: ${JSON.stringify(called.error)}`);
    if (called.result?.isError) {
      throw new Error(`tool "${toolName}" returned an error: ${called.result.content?.[0]?.text ?? ""}`);
    }
    const text = called.result?.content?.[0]?.text ?? "";
    console.log(`OK: ${toolName} -> ${text.slice(0, 300)}`);
  }

  clearTimeout(hardStop);
  finish(0);
} catch (error) {
  clearTimeout(hardStop);
  console.error(`FAIL: ${error instanceof Error ? error.message : String(error)}`);
  finish(1);
}
