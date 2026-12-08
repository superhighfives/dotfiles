// agentpad OpenCode plugin: record each session's state for the keypad.
//
// Writes $XDG_STATE_HOME/agentpad/opencode/<session id>.json with
// { state, at }. `agentpad install` links this file into the OpenCode plugins
// directory. The event names are the OpenCode v2 names that the cmux session
// plugin in this repo also uses.

import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";

const ACTIVE = Symbol.for("agentpad.opencode.active");
const STATE_DIR = path.join(
  process.env.XDG_STATE_HOME || path.join(os.homedir(), ".local/state"),
  "agentpad",
  "opencode",
);

const STATE_BY_EVENT = {
  "session.created": "idle",
  "session.execution.started": "working",
  "permission.replied": "working",
  "form.replied": "working",
  "form.cancelled": "working",
  "permission.asked": "waiting",
  "form.created": "waiting",
  "session.execution.succeeded": "done",
  "session.deleted": null,
};

async function record(event) {
  if (!event || !(event.type in STATE_BY_EVENT)) return;
  const data = event.data || {};
  // Form events carry the form's own id in data.id, never the session id.
  const sessionId = data.sessionID || data.form?.sessionID || (event.type.startsWith("form.") ? null : data.id);
  if (typeof sessionId !== "string" || !sessionId.startsWith("ses_")) return;
  const file = path.join(STATE_DIR, `${sessionId}.json`);
  const state = STATE_BY_EVENT[event.type];
  if (state === null) return fs.rm(file, { force: true });
  await fs.mkdir(STATE_DIR, { recursive: true });
  await fs.writeFile(file, JSON.stringify({ state, at: Date.now() }));
}

export default {
  id: "agentpad.opencode",
  async setup(ctx) {
    // Several setup() instances can exist per server process; one subscribes.
    if (globalThis[ACTIVE] || typeof ctx?.event?.subscribe !== "function") return () => {};
    const controller = new AbortController();
    globalThis[ACTIVE] = controller;
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          record(event).catch(() => {});
        }
      } catch {}
    })();
    return () => {
      controller.abort();
      if (globalThis[ACTIVE] === controller) delete globalThis[ACTIVE];
    };
  },
};
