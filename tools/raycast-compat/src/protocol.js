"use strict";

// Newline-delimited JSON transport between the Tabame launcher and this host.
//
// stdout belongs to the protocol. Raycast extensions log freely with
// console.log, so every console method is redirected to stderr before any
// extension code runs; Tabame shows stderr in the plugin debug console.

const writeStdout = process.stdout.write.bind(process.stdout);

for (const method of ["log", "info", "debug", "warn", "trace"]) {
  console[method] = (...args) => {
    process.stderr.write(args.map(formatLogArg).join(" ") + "\n");
  };
}

function formatLogArg(arg) {
  if (typeof arg === "string") return arg;
  if (arg instanceof Error) return arg.stack || arg.message;
  try {
    return JSON.stringify(arg);
  } catch {
    return String(arg);
  }
}

const listeners = [];
const pending = new Map();
let nextRequestId = 1;

function send(message) {
  writeStdout(JSON.stringify(message) + "\n");
}

function command(name, fields = {}) {
  send({ type: "command", command: name, ...fields });
}

/**
 * Sends a command that Tabame answers with a message echoing `requestId`
 * (storage get, clipboardRead, clipboardHistory, oauth, browserBridge).
 */
function request(name, fields = {}, timeoutMs = 20000) {
  const requestId = `rc${nextRequestId++}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(requestId);
      reject(new Error(`Tabame did not answer the "${name}" request`));
    }, timeoutMs);
    pending.set(requestId, (message) => {
      clearTimeout(timer);
      resolve(message);
    });
    command(name, { ...fields, requestId });
  });
}

function onMessage(listener) {
  listeners.push(listener);
}

function start() {
  let buffer = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    buffer += chunk;
    let index;
    while ((index = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, index).trim();
      buffer = buffer.slice(index + 1);
      if (!line) continue;
      let message;
      try {
        message = JSON.parse(line);
      } catch {
        continue;
      }
      const resolveReply = message.requestId ? pending.get(message.requestId) : undefined;
      if (resolveReply) {
        pending.delete(message.requestId);
        resolveReply(message);
        continue;
      }
      for (const listener of listeners) {
        try {
          listener(message);
        } catch (error) {
          console.error("[raycast-host] listener failed:", error);
        }
      }
    }
  });
  process.stdin.on("end", () => process.exit(0));
}

module.exports = { send, command, request, onMessage, start };
