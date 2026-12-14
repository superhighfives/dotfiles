// agentpad: show each coding agent running in tmux as a styled key on an MX
// Creative Keypad. Tap a key to focus that agent; hold it to send "continue".
//
// Agents are tmux panes whose tty runs `opencode` (the TUI), `claude`, or `pi`.
// Their state comes from files that hooks write under $STATE_DIR:
//   opencode/<session id>.json  written by opencode-plugin.js
//   claude/<tty>.json           written by `agentpad hook claude`
//   pi/<tty>.json               written by pi-extension.js
// A finished turn whose reply ends with a question shows as "waiting" (asks-user.js).
// OpenCode panes are matched to their session through the pane title, which
// the TUI sets to "OC | <session title>", and the session table in opencode.db.

import { execFileSync, spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { asksUser } from './asks-user.js'

const HOME = os.homedir()
const PKG_DIR = path.dirname(fileURLToPath(import.meta.url))
const STATE_DIR = path.join(process.env.XDG_STATE_HOME ?? path.join(HOME, '.local/state'), 'agentpad')
const OPENCODE_DB = path.join(HOME, '.local/share/opencode/opencode.db')
const LABEL = 'com.superhighfives.agentpad'
const PLIST = path.join(HOME, 'Library/LaunchAgents', `${LABEL}.plist`)
const LOG = path.join(HOME, 'Library/Logs/agentpad.log')

const KEYS_PER_PAGE = 9
const PAGE_LEFT = 9
const PAGE_RIGHT = 10
const TILE = 118
const LONG_PRESS_MS = 500
const POLL_MS = 3000
// The panel forgets its images on some resets without an error reaching us,
// so every tile is repainted on this interval.
const REPAINT_MS = 30000
// A finished turn shows as "done" for this long, then as "idle".
const DONE_FADE_MS = 60 * 1000
// The keypad library's error when the panel rejects images for a second.
const BUSY_ERROR = 'Device was too busy to accept the image'

const STATES = {
  working: { bg: '#1f6feb', fg: '#ffffff', label: 'working' },
  waiting: { bg: '#d29922', fg: '#ffffff', label: 'needs you' },
  done: { bg: '#238636', fg: '#ffffff', label: 'done' },
  error: { bg: '#da3633', fg: '#ffffff', label: 'error' },
  idle: { bg: '#30363d', fg: '#ffffff', label: 'idle' },
  unknown: { bg: '#0d1117', fg: '#6e7681', label: '?' },
}
const KIND_TAG = { opencode: 'OC', claude: 'CC', pi: 'PI' }
const PI_EXTENSIONS = path.join(HOME, '.pi/agent/extensions')

function run(cmd, args, options = {}) {
  try {
    return execFileSync(cmd, args, { encoding: 'utf8', timeout: 3000, stdio: ['ignore', 'pipe', 'ignore'], ...options })
  } catch {
    return ''
  }
}

function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch {
    return null
  }
}

// --- Discovery -------------------------------------------------------------

function agentKindsByTty() {
  const kinds = new Map()
  for (const line of run('ps', ['-axo', 'tty=,args=']).split('\n')) {
    const match = line.match(/^\s*(\S+)\s+(\S+)(.*)$/)
    if (!match || match[1] === '??') continue
    const [, tty, exe, rest] = match
    const name = path.basename(exe)
    if (name === 'opencode' && !/^\s*(serve|run)\b/.test(rest)) kinds.set(tty, 'opencode')
    else if (name === 'claude' || exe.includes('/claude/versions/')) kinds.set(tty, 'claude')
    // pi sets its process title to "pi". Its Task subagents share the parent's tty.
    else if (name === 'pi') kinds.set(tty, 'pi')
  }
  return kinds
}

function discoverAgents() {
  const format = ['#{pane_id}', '#{pane_tty}', '#{pane_current_path}', '#{session_name}', '#{pane_title}'].join('\t')
  // -u: without a UTF-8 locale (as under launchd) tmux prints tabs as "_".
  const panes = run('tmux', ['-u', 'list-panes', '-a', '-F', format])
  if (!panes) return []
  const kinds = agentKindsByTty()
  const agents = []
  for (const line of panes.trim().split('\n')) {
    const [id, ttyPath, cwd, session, title = ''] = line.split('\t')
    const tty = ttyPath.replace('/dev/', '')
    const kind = kinds.get(tty)
    if (kind) agents.push({ id, tty, cwd, session, title, kind })
  }
  attachState(agents)
  return agents
}

function opencodeSessions(directories) {
  if (!directories.length || !fs.existsSync(OPENCODE_DB)) return []
  const list = directories.map((dir) => `'${dir.replaceAll("'", "''")}'`).join(',')
  const sql = `select id, directory, title from session_v2 where parent_id is null and directory in (${list}) order by time_updated desc;`
  try {
    return JSON.parse(run('sqlite3', ['-json', `file:${OPENCODE_DB}?mode=ro`, sql]) || '[]')
  } catch {
    return []
  }
}

// The text of a session's last assistant message. OpenCode reports a finished turn as
// succeeded even when the reply ends with a question, so the reply decides "waiting".
function opencodeLastReply(sessionId) {
  const id = sessionId.replaceAll("'", "''")
  const sql = `select json_extract(data, '$.text') as text from session_part where type = 'text' and message_id = (select id from session_message where session_id = '${id}' and type = 'assistant' order by seq desc limit 1) order by ordinal;`
  try {
    const rows = JSON.parse(run('sqlite3', ['-json', `file:${OPENCODE_DB}?mode=ro`, sql]) || '[]')
    return rows.map((row) => row.text ?? '').join('\n')
  } catch {
    return ''
  }
}

// One lookup per finished turn: keyed by session id and the record's timestamp.
const askedCache = new Map()
function opencodeAsked(sessionId, record) {
  const key = `${sessionId}:${record.at}`
  if (!askedCache.has(key)) askedCache.set(key, asksUser(opencodeLastReply(sessionId)))
  return askedCache.get(key)
}

function attachState(agents) {
  const opencode = agents.filter((agent) => agent.kind === 'opencode')
  const sessions = opencodeSessions([...new Set(opencode.map((agent) => agent.cwd))])
  for (const agent of opencode) {
    // The TUI truncates long titles with an ellipsis.
    const prefix = agent.title.replace(/^OC \| /, '').replace(/…$/, '')
    const inDir = sessions.filter((session) => session.directory === agent.cwd)
    const session = inDir.find((s) => prefix && s.title?.startsWith(prefix)) ?? (prefix ? null : inDir[0])
    agent.detail = session?.title ?? prefix
    const record = session && readJson(path.join(STATE_DIR, 'opencode', `${session.id}.json`))
    agent.state = record?.state === 'done' && opencodeAsked(session.id, record) ? 'waiting' : stateFrom(record)
  }
  for (const agent of agents.filter((a) => a.kind === 'claude' || a.kind === 'pi')) {
    agent.detail = agent.title.replace(/^[^\p{L}\p{N}]+/u, '') || path.basename(agent.cwd)
    agent.state = stateFrom(readJson(path.join(STATE_DIR, agent.kind, `${agent.tty}.json`)))
  }
}

// No record means agentpad has no data for the agent, which is "unknown",
// not "idle": a broken hook or plugin then shows as "?" instead of gray.
function stateFrom(record) {
  if (!record?.state || !STATES[record.state]) return 'unknown'
  if (record.state === 'done' && Date.now() - record.at > DONE_FADE_MS) return 'idle'
  return record.state
}

// --- Actions ---------------------------------------------------------------

// The macOS app that hosts a tmux client, found by walking up its process tree.
function hostApp(pid) {
  for (let i = 0; i < 12 && pid > 1; i++) {
    const [ppid, ...comm] = run('ps', ['-o', 'ppid=,comm=', '-p', String(pid)]).trim().split(/\s+/)
    const bundle = comm.join(' ').match(/^(.*?\.app)\/Contents\/MacOS\//)
    if (bundle) return bundle[1]
    pid = Number(ppid)
  }
  return null
}

function focus(agent) {
  run('tmux', ['select-window', '-t', agent.id])
  run('tmux', ['select-pane', '-t', agent.id])
  const clients = run('tmux', ['-u', 'list-clients', '-F', '#{client_pid}\t#{client_tty}\t#{client_session}\t#{session_path}'])
  const client = clients
    .trim()
    .split('\n')
    .map((line) => line.split('\t'))
    .find(([, , session]) => session === agent.session)
  if (!client) return console.log(`focus ${agent.session}: no tmux client is attached`)
  const [pid, tty, , sessionPath] = client
  const app = hostApp(Number(pid))
  if (app?.endsWith('/Ghostty.app')) {
    const script = `const g = Application('Ghostty'); const t = g.terminals().find((t) => t.tty() === ${JSON.stringify(tty)}); if (t) g.focus(t)`
    run('osascript', ['-l', 'JavaScript', '-e', script])
  } else if (app?.endsWith('/Zed.app')) {
    // Opening the workspace path brings that Zed window to the front.
    run('open', ['-a', app, sessionPath])
  } else if (app) {
    run('open', ['-a', app])
  }
}

// Never answer a pending prompt blind: a waiting agent is only focused.
function unstick(agent) {
  if (agent.state === 'waiting') return focus(agent)
  run('tmux', ['send-keys', '-t', agent.id, '-l', 'continue'])
  run('tmux', ['send-keys', '-t', agent.id, 'Enter'])
}

// --- Rendering -------------------------------------------------------------

let canvasModule
async function renderTile(agent, { pressed = false, flash = false, page = '' } = {}) {
  canvasModule ??= await import('@napi-rs/canvas')
  const canvas = canvasModule.createCanvas(TILE, TILE)
  const ctx = canvas.getContext('2d')
  const style = STATES[agent.state] ?? STATES.unknown
  const fg = pressed ? '#0d1117' : style.fg
  ctx.fillStyle = pressed ? '#ffffff' : style.bg
  ctx.fillRect(0, 0, TILE, TILE)
  ctx.fillStyle = fg
  ctx.textBaseline = 'alphabetic'

  if (flash) {
    ctx.textAlign = 'center'
    ctx.font = 'bold 20px sans-serif'
    ctx.fillText(agent.state === 'waiting' ? 'focus' : 'continue', TILE / 2, 64)
    return ctx.getImageData(0, 0, TILE, TILE).data
  }

  ctx.textAlign = 'left'
  ctx.globalAlpha = 0.75
  ctx.font = 'bold 12px sans-serif'
  ctx.fillText(KIND_TAG[agent.kind], 10, 20)
  ctx.textAlign = 'right'
  ctx.fillText(page, TILE - 10, 20)
  ctx.globalAlpha = 1

  ctx.textAlign = 'left'
  ctx.font = `bold ${fitFont(ctx, agent.session, TILE - 20, 22, 13)}px sans-serif`
  ctx.fillText(ellipsize(ctx, agent.session, TILE - 20), 10, 48)

  ctx.globalAlpha = 0.85
  ctx.font = '12px sans-serif'
  wrap(ctx, agent.detail ?? '', TILE - 20, 2).forEach((line, i) => ctx.fillText(line, 10, 67 + i * 15))

  ctx.globalAlpha = 1
  ctx.font = 'bold 13px sans-serif'
  ctx.fillText(style.label, 10, TILE - 12)
  return ctx.getImageData(0, 0, TILE, TILE).data
}

function fitFont(ctx, text, width, max, min) {
  for (let size = max; size > min; size--) {
    ctx.font = `bold ${size}px sans-serif`
    if (ctx.measureText(text).width <= width) return size
  }
  return min
}

function ellipsize(ctx, text, width) {
  if (ctx.measureText(text).width <= width) return text
  let cut = text
  while (cut && ctx.measureText(`${cut}…`).width > width) cut = cut.slice(0, -1)
  return `${cut}…`
}

function wrap(ctx, text, width, maxLines) {
  const lines = []
  let line = ''
  for (const word of text.split(/\s+/).filter(Boolean)) {
    const next = line ? `${line} ${word}` : word
    if (ctx.measureText(next).width <= width || !line) {
      line = next
      continue
    }
    lines.push(line)
    line = word
    if (lines.length === maxLines) break
  }
  if (lines.length < maxLines && line) lines.push(line)
  else if (line && lines.length === maxLines) lines[maxLines - 1] = ellipsize(ctx, `${lines[maxLines - 1]} ${line}`, width)
  return lines.map((l) => ellipsize(ctx, l, width))
}

// --- Daemon ----------------------------------------------------------------

async function daemon() {
  for (const level of ['log', 'error']) {
    const write = console[level]
    console[level] = (...args) => write(new Date().toISOString(), ...args)
  }
  const { listMXCreativeConsoleDevices, openMxCreativeConsole } = await import('@logitech-mx-creative-console/node')
  let device = null
  let agents = new Map()
  // Slot i holds the pane id shown on page floor(i / 9), key i % 9. Slots are
  // sticky so keys do not move when another agent starts or exits.
  let slots = []
  let page = 0
  const painted = new Map()
  const presses = new Map()
  let painting = Promise.resolve()

  const pageCount = () => Math.max(1, Math.ceil(slots.length / KEYS_PER_PAGE))
  const agentAt = (key) => agents.get(slots[page * KEYS_PER_PAGE + key])

  function refresh() {
    agents = new Map(discoverAgents().map((agent) => [agent.id, agent]))
    slots = slots.map((id) => (agents.has(id) ? id : null))
    for (const id of agents.keys()) {
      if (slots.includes(id)) continue
      const free = slots.indexOf(null)
      if (free === -1) slots.push(id)
      else slots[free] = id
    }
    while (slots.length && slots.at(-1) === null) slots.pop()
    page = Math.min(page, pageCount() - 1)
  }

  // Paints are chained so two passes never interleave writes to one key.
  // The panel rejects every image while it is powered down (as in dark wake),
  // so a busy streak is logged once at its start and once at its end.
  let busyPaints = 0
  function paint(force = false) {
    painting = painting.then(() => paintNow(force)).then(
      () => {
        if (busyPaints) console.log(`keypad accepted paints again after ${busyPaints} busy failures`)
        busyPaints = 0
      },
      (err) => {
        if (err?.message !== BUSY_ERROR) return console.error('paint failed:', err)
        if (busyPaints++ === 0) console.error('paint failed: keypad is too busy; retrying each tick')
      },
    )
    return painting
  }

  async function paintNow(force) {
    if (!device) return
    const pages = pageCount()
    for (let key = 0; key < KEYS_PER_PAGE; key++) {
      const agent = agentAt(key)
      const press = presses.get(key)
      const view = { pressed: Boolean(press), flash: Boolean(press?.long), page: pages > 1 ? `${page + 1}/${pages}` : '' }
      const face = agent ? JSON.stringify([agent.session, agent.detail, agent.state, agent.kind, view]) : 'blank'
      if (!force && painted.get(key) === face) continue
      if (agent) await device.fillKeyBuffer(key, await renderTile(agent, view), { format: 'rgba' })
      else await device.clearKey(key)
      painted.set(key, face)
    }
  }

  function onDown(control) {
    if (control.index === PAGE_LEFT || control.index === PAGE_RIGHT) {
      const step = control.index === PAGE_LEFT ? -1 : 1
      page = (page + step + pageCount()) % pageCount()
      return paint()
    }
    const agent = agentAt(control.index)
    if (!agent) return
    const press = { agent, long: false }
    press.timer = setTimeout(() => {
      press.long = true
      unstick(agent)
      paint()
    }, LONG_PRESS_MS)
    presses.set(control.index, press)
    paint()
  }

  function onUp(control) {
    const press = presses.get(control.index)
    if (!press) return
    clearTimeout(press.timer)
    presses.delete(control.index)
    if (!press.long) focus(press.agent)
    setTimeout(() => {
      refresh()
      paint()
    }, 300)
    paint()
  }

  async function connect() {
    const info = (await listMXCreativeConsoleDevices()).find((d) => d.modelInfo.id === 'mx-creative-keypad')
    if (!info) return
    const opened = await openMxCreativeConsole(info.path)
    opened.on('down', onDown)
    opened.on('up', onUp)
    opened.on('error', (err) => {
      console.error('keypad error, reconnecting:', err?.message ?? err)
      if (device === opened) device = null
      opened.close().catch(() => {})
    })
    device = opened
    painted.clear()
    console.log(`connected to ${info.modelInfo.name}`)
    await paint(true)
  }

  let ticking = false
  async function tick() {
    if (ticking) return
    ticking = true
    try {
      if (!device) await connect()
    } catch (err) {
      console.error('connect failed:', err?.message ?? err)
    }
    try {
      refresh()
      await paint()
    } catch (err) {
      console.error('tick failed:', err?.message ?? err)
    } finally {
      ticking = false
    }
  }

  fs.mkdirSync(STATE_DIR, { recursive: true })
  let debounce
  const watcher = fs.watch(STATE_DIR, { recursive: true }, () => {
    clearTimeout(debounce)
    debounce = setTimeout(tick, 100)
  })
  const timers = [setInterval(tick, POLL_MS), setInterval(() => paint(true), REPAINT_MS)]

  const shutdown = async (signal) => {
    console.log(`${signal}: clearing the keypad`)
    timers.forEach(clearInterval)
    watcher.close()
    clearTimeout(debounce)
    await painting
    // The keypad can refuse the logo reset (a HID feature report), so clear
    // the keys with ordinary writes first; the logo then shows if it can.
    await device?.clearPanel().catch((err) => console.error('clear failed:', err?.message ?? err))
    await device?.resetToLogo().catch(() => {})
    await device?.close().catch((err) => console.error('close failed:', err?.message ?? err))
    console.log('stopped')
    process.exit(0)
  }
  process.on('SIGTERM', shutdown)
  process.on('SIGINT', shutdown)
  await tick()
}

// --- Hooks -----------------------------------------------------------------

// The tty of the agent that ran this hook: the nearest process up the tree
// that has one.
function controllingTty() {
  let pid = process.pid
  for (let i = 0; i < 12 && pid > 1; i++) {
    const [ppid, tty] = run('ps', ['-o', 'ppid=,tty=', '-p', String(pid)]).trim().split(/\s+/)
    if (tty && tty !== '??') return tty
    pid = Number(ppid)
  }
  return null
}

function claudeState(input) {
  switch (input.hook_event_name) {
    case 'SessionStart':
      return 'idle'
    case 'UserPromptSubmit':
    case 'PostToolUse':
      return 'working'
    case 'PermissionRequest':
      return 'waiting'
    case 'Notification':
      return ['permission_prompt', 'elicitation_dialog', 'agent_needs_input'].includes(input.notification_type)
        ? 'waiting'
        : undefined
    case 'Stop':
      return 'done'
    case 'StopFailure':
      return 'error'
    case 'SessionEnd':
      return null
    default:
      return undefined
  }
}

function hook(kind) {
  if (kind !== 'claude') throw new Error(`unknown hook: ${kind}`)
  const input = JSON.parse(fs.readFileSync(0, 'utf8') || '{}')
  // Subagents share the session's terminal; only the main agent sets state.
  if (input.agent_id) return
  const state = claudeState(input)
  const tty = controllingTty()
  if (state === undefined || !tty) return
  const file = path.join(STATE_DIR, 'claude', `${tty}.json`)
  if (state === null) return fs.rmSync(file, { force: true })
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, JSON.stringify({ state, sessionId: input.session_id, at: Date.now() }))
}

// --- Setup -----------------------------------------------------------------

function list() {
  const agents = discoverAgents()
  if (!agents.length) return console.log('no agents found in tmux')
  for (const agent of agents) {
    console.log([agent.id, KIND_TAG[agent.kind], agent.state.padEnd(7), agent.session, agent.detail].join('\t'))
  }
}

function install() {
  const npm = spawnSync('npm', ['ci', '--omit=dev'], { cwd: PKG_DIR, stdio: 'inherit' })
  if (npm.status !== 0) throw new Error('npm ci failed')

  const pluginsDir = fs.realpathSync(path.join(HOME, '.config/opencode')) + '/plugins'
  const pluginLink = path.join(pluginsDir, 'agentpad.js')
  fs.mkdirSync(pluginsDir, { recursive: true })
  fs.rmSync(pluginLink, { force: true })
  fs.symlinkSync(path.relative(pluginsDir, path.join(fs.realpathSync(PKG_DIR), 'opencode-plugin.js')), pluginLink)

  const piLink = path.join(PI_EXTENSIONS, 'agentpad.js')
  fs.mkdirSync(PI_EXTENSIONS, { recursive: true })
  fs.rmSync(piLink, { force: true })
  fs.symlinkSync(path.join(fs.realpathSync(PKG_DIR), 'pi-extension.js'), piLink)

  // A bare launchd environment needs Homebrew (tmux) and the mise shims (node).
  const PATH = [path.join(HOME, '.local/share/mise/shims'), '/opt/homebrew/bin', '/usr/bin', '/bin', '/usr/sbin', '/sbin'].join(':')
  fs.mkdirSync(path.dirname(PLIST), { recursive: true })
  fs.writeFileSync(
    PLIST,
    `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${path.join(HOME, '.local/bin/agentpad')}</string>
    <string>run</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${PATH}</string>
    <key>LANG</key>
    <string>en_US.UTF-8</string>
  </dict>
  <key>WorkingDirectory</key>
  <string>${HOME}</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${LOG}</string>
  <key>StandardErrorPath</key>
  <string>${LOG}</string>
</dict>
</plist>
`,
  )
  stop()
  start()
  console.log(`installed ${LABEL}`)
  console.log('restart the OpenCode service to load the plugin; Claude Code hooks load from ~/.claude/settings.json; run /reload in pi')
}

const isLoaded = () => spawnSync('launchctl', ['print', `gui/${process.getuid()}/${LABEL}`], { stdio: 'ignore' }).status === 0

// Loading the agent starts it now; a loaded agent also starts at each login.
function start() {
  if (!fs.existsSync(PLIST)) throw new Error('no launchd agent; run `agentpad install` first')
  const domain = `gui/${process.getuid()}`
  const loaded = isLoaded()
  const result = loaded
    ? spawnSync('launchctl', ['kickstart', '-k', `${domain}/${LABEL}`], { stdio: 'inherit' })
    : spawnSync('launchctl', ['bootstrap', domain, PLIST], { stdio: 'inherit' })
  if (result.status !== 0) throw new Error(`launchctl ${loaded ? 'kickstart' : 'bootstrap'} failed`)
  console.log(`started agentpad; logs: ${LOG}`)
}

// Unloading stops the agent until the next `agentpad start` or login.
// bootout returns before the unload finishes, and a bootstrap before then
// fails, so wait for it.
function stop() {
  spawnSync('launchctl', ['bootout', `gui/${process.getuid()}/${LABEL}`], { stdio: 'ignore' })
  for (let i = 0; i < 50 && isLoaded(); i++) spawnSync('sleep', ['0.2'])
  if (isLoaded()) throw new Error('launchd did not unload agentpad')
  console.log('stopped agentpad')
}

function uninstall() {
  stop()
  fs.rmSync(PLIST, { force: true })
  fs.rmSync(path.join(HOME, '.config/opencode/plugins/agentpad.js'), { force: true })
  fs.rmSync(path.join(PI_EXTENSIONS, 'agentpad.js'), { force: true })
  console.log(`removed ${LABEL}, the OpenCode plugin link, and the pi extension link`)
}

const USAGE = `Usage: agentpad <command>

  start        Start the launchd agent that drives the keypad
  stop         Stop it until the next start or login
  list         Print the agents agentpad sees and their state
  install      Install dependencies, the OpenCode plugin and pi extension links, and the launchd agent
  uninstall    Remove the launchd agent and the plugin and extension links
  hook claude  Record Claude Code hook state (reads hook JSON on stdin)
  run          Drive the keypad in the foreground (what the launchd agent runs)`

const [command, ...args] = process.argv.slice(2)
const commands = { run: daemon, start, stop, list, install, uninstall, hook: () => hook(args[0]) }
if (!commands[command]) {
  console.log(USAGE)
  process.exit(command && command !== '--help' && command !== '-h' ? 1 : 0)
}
await commands[command]()
