// agentpad pi extension: record this pi session's state for the keypad.
//
// Writes $XDG_STATE_HOME/agentpad/pi/<tty>.json with { state, at }.
// `agentpad install` links this file into ~/.pi/agent/extensions.

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const STATE_DIR = path.join(process.env.XDG_STATE_HOME || path.join(os.homedir(), ".local/state"), "agentpad", "pi");

// Dialogs that wait for an answer. Panels the user opens (help, editor) are not "needs you".
const WAITING_PROMPTS = new Set(["select", "confirm", "input"]);

// A turn that ends by asking the user something waits for them, like a dialog. Only the last two
// paragraphs count (a question and the options under it), so a question quoted earlier in a report
// does not. Code is ignored.
function asksUser(text) {
  const prose = text.replace(/```[\s\S]*?```/g, "").replace(/`[^`\n]*`/g, "");
  const ending = prose.trim().split(/\n\s*\n/).slice(-2).join("\n");
  return /\?(?=[\s*_)"']|$)/.test(ending);
}

function controllingTty() {
  try {
    const tty = execFileSync("ps", ["-o", "tty=", "-p", String(process.pid)], { encoding: "utf8" }).trim();
    return tty && tty !== "??" ? tty : null;
  } catch {
    return null;
  }
}

export default function agentpad(pi) {
  const tty = controllingTty();
  if (!tty) return;
  const file = path.join(STATE_DIR, `${tty}.json`);
  let interactive = false;
  let running = false;
  let failed = false;
  let asked = false;

  const write = (state) => {
    // Task subagents run pi in print or JSON mode on the same tty; only the TUI session reports.
    if (!interactive) return;
    try {
      fs.mkdirSync(STATE_DIR, { recursive: true });
      fs.writeFileSync(file, JSON.stringify({ state, at: Date.now() }));
    } catch {}
  };

  pi.on("session_start", (_event, ctx) => {
    interactive = ctx.mode === "tui";
    write("idle");
  });
  pi.on("agent_start", () => {
    running = true;
    failed = false;
    write("working");
  });
  pi.on("agent_end", (event) => {
    const last = [...(event.messages ?? [])].reverse().find((m) => m.role === "assistant");
    failed = last?.stopReason === "error";
    const text = (last?.content ?? []).filter((c) => c.type === "text").map((c) => c.text).join("\n");
    asked = !failed && asksUser(text);
  });
  pi.on("ui_prompt_start", (event) => {
    if (running && WAITING_PROMPTS.has(event.kind)) write("waiting");
  });
  pi.on("ui_prompt_end", () => {
    if (running) write("working");
  });
  pi.on("agent_settled", (event) => {
    running = false;
    // "waiting" never fades to idle on the keypad; only "done" does.
    write(event.aborted ? "idle" : failed ? "error" : asked ? "waiting" : "done");
  });
  pi.on("session_shutdown", () => {
    if (interactive) fs.rmSync(file, { force: true });
  });
}
