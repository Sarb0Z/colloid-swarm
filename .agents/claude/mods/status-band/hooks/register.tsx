import type { EngineInterface, Register, RenderElement, ResolveInput, SessionRateLimit } from 'claude-code'

import { DIM, FG, GREEN, RED, YEL, merge, parseGit, stripRows } from './strip'
import type { Git, Profile, Run } from './strip'
import { NEW_TASK, afterBash, afterEdit, afterTurn, billedCost, callersText, markdown, parseCallers } from './task'
import type { Task } from './task'

// The band above the prompt: the status strip's rows, drawn from the copy of
// Claude Code's status JSON that .agents/claude/statusline.sh (the relay)
// leaves in a per-user folder, plus this task's own state.
//
// The rows and the task are items of one wrapping line, so a wide terminal
// holds identity and model on one row and a narrow one stacks them; they sit
// on a panel of their own, which sets them off from the transcript without
// costing a row.
//
// The two meet at ${TMPDIR:-/tmp}/colloid-status-$USER/: the band writes
// <session>.on, and while it stands the relay writes <session>.json and prints
// nothing; without it the person's own status line draws. The marker is
// written at session.start and at a draw that sees a new id (/clear goes on
// under one with no session.start), once the switch says on and the folder is
// this user's own and no link, before git and the readouts; the relay's first
// run waits for it over that gap. A new id starts the task over.
//
// Opening a session (the switch, git, the readouts) runs outside the render
// hook: a draw never waits on a process, and draws nothing of its own until
// the opening finished.
//
// Cost while idle: one in-process stat of the relay file every 2 s, and no
// process. git and readout.py run at the opening, at a prompt, after a Bash,
// Edit or Write, and when the relay file changes, at most once per 5 s unless
// it names another folder; the relay changes only while the engine draws.
// removed-callers.py runs after a turn that edited Python files.
//
// The switch is hooks.status_band.enabled (default true) in the session
// repository's policy.json and config.json, read by this checkout's config.py.

type Json = Record<string, unknown>
type Answer = { exitCode: number; stdout: string; stderr: string }

const ID = /^[A-Za-z0-9_-]+$/
const POLL_MS = 2000
const GIT_EVERY_MS = 5000
const READER_FAILED = 'readouts: reader failed'

/**
 * The panel under the band on the terminal: TokyoNight's highlight ground,
 * a step above Night's #1a1b26 that still reads at a glance.
 */
const PANEL = '#292e42'
/** The strip's dim on the panel, where #565f89 falls to 2.2:1: this reads at 4.8:1. */
const MUTED = '#9099c2'
/** Columns between the band's items, wider than the two inside a row. */
const ITEM_GAP = 4
/** Columns of panel either side of the band, and between its buttons and the rest. */
const PAD = 1
const GAP = 2
const FOLD = 'One line'
const COPY = 'Copy'

type Session = {
  readonly id: string
  /** The session repository: a worktree's main checkout, else the top level. */
  readonly repo: string
  /** The checkout this mod's folder belongs to, which holds its scripts. */
  readonly checkout: string
  readonly on: boolean
  readonly profile: Profile
  /** The relay folder, or undefined where USER is unset. */
  readonly folder: string | undefined
  relay: { mtimeMs: number; status: Json } | undefined
  fallback: Json | undefined
  git: Git | null
  gitCwd: string | undefined
  /** When git last ran, in $.clock.now() milliseconds. */
  gitAt: number
  readouts: string | null
  task: Task
  view: 'full' | 'line'
  refreshing: boolean
  refreshAgain: boolean
  timer: { cancel: () => void } | undefined
  /** The folder could not be made this user's own: the marker is never written. */
  folderRefused: boolean
  /**
   * A rate-limit window was seen, in the relay's copy or the engine's figures:
   * Claude Code reports them to a subscription alone. Never unset for the id.
   */
  subscription: boolean
}

/** A session id seen, and its opening: under way, done, or failed for good. */
type Opened = {
  readonly id: string
  /** Settles once the marker write was tried. */
  readonly marked: Promise<void>
  session: Session | undefined
  /** The timer of the retry waiting on an aborted opening, while one waits. */
  retry: { cancel: () => void } | undefined
  /** Settles `marked` without a marker write. */
  readonly settle: () => void
}

/** Ends a waiting retry: no marker will come for this id, so `marked` settles. */
function cancelRetry(opened: Opened): void {
  if (opened.retry === undefined) return
  opened.retry.cancel()
  opened.retry = undefined
  opened.settle()
}

let current: Opened | undefined
let reported = false

function report($: EngineInterface, line: string): void {
  $.ui.log(`${$.plugin.name}: ${line}`, reported ? { to: 'debug' } : undefined)
  reported = true
}

const run = ($: EngineInterface, argv: readonly string[], init?: { cwd?: string; env?: Record<string, string>; stdin?: string }) =>
  $.process.run([...argv], { ...init, env: { LC_ALL: 'C', ...init?.env } })

/** A worktree's main checkout; else the folder's top level; outside git, the folder. */
async function sessionRepository($: EngineInterface, folder: string): Promise<string> {
  const located = await run($, ['git', '-C', folder, 'rev-parse', '--path-format=absolute', '--git-common-dir', '--show-toplevel'])
  if (located.exitCode === 0) {
    const [common = '', top = ''] = located.stdout.trim().split('\n')
    return common.endsWith('/.git') ? common.slice(0, -'/.git'.length) : top
  }
  if (located.stderr.includes('not a git repository')) return folder
  throw new Error(`git cannot place ${folder}: ${located.stderr.trim()}`)
}

/**
 * hooks.status_band.enabled as config.py answers it. config.py falls back to
 * the default for a file that does not parse and says so on stderr: that is
 * reported, and the answer stands.
 */
async function switchIsOn($: EngineInterface, checkout: string, repo: string): Promise<boolean> {
  const answer = await run($, ['python3', `${checkout}/.agents/hooks/lib/config.py`, `${repo}/.agents/config.json`, 'hooks.status_band.enabled=true'])
  const word = answer.stdout.trim()
  if (answer.exitCode !== 0 || (word !== 'yes' && word !== 'no')) {
    throw new Error(`config.py answered ${JSON.stringify(word)} (exit ${answer.exitCode}): ${answer.stderr.trim()}`)
  }
  if (answer.stderr.trim() !== '') report($, `in ${repo}: ${answer.stderr.trim()}`)
  return word === 'yes'
}

/** The relay folder, or undefined where USER is unset. */
async function relayFolder($: EngineInterface): Promise<string | undefined> {
  const [tmp, user] = await Promise.all([$.env.get('TMPDIR'), $.env.get('USER')])
  return user === undefined || user === '' ? undefined : `${(tmp || '/tmp').replace(/\/$/, '')}/colloid-status-${user}`
}

/** A cancellation the engine made (an interrupted or superseded dispatch), not a fault. */
const isAbort = (error: unknown) => /\baborted\b/.test(String(error))

/** What decides whether the band runs for a session, read before any marker. */
type Gate = {
  readonly checkout: string
  readonly repo: string
  readonly on: boolean
  readonly folder: string | undefined
  /** The folder is a link or another user's: the band writes nothing there. */
  readonly folderRefused: boolean
}

/** The switch, then the folder's link and owner checks: two quick processes. */
async function gate($: EngineInterface): Promise<Gate> {
  const own = (await $.fs.stat($.plugin.root, { resolve: true })).realPath
  if (own === undefined) throw new Error('cannot resolve the mod folder')
  const checkout = own.split(/[\\/]/).slice(0, -4).join('/')
  const repo = await sessionRepository($, await $.session.root())
  const [on, folder] = await Promise.all([switchIsOn($, checkout, repo), relayFolder($)])
  const folderRefused = on && folder !== undefined ? !(await ownFolder($, folder)) : false
  return { checkout, repo, on, folder, folderRefused }
}

/**
 * Makes the relay folder, or finds it, this user's own and no link: a shared
 * /tmp may hold another user's folder or link under the name. `$.fs.write`
 * makes missing parents 0700 and files 0600 on its own.
 */
async function ownFolder($: EngineInterface, folder: string): Promise<boolean> {
  const made = await run($, ['/bin/sh', '-c', '[ ! -L "$1" ] && mkdir -p -m 700 "$1" && [ -O "$1" ]', 'sh', folder])
  if (made.exitCode !== 0) report($, `${folder} is a link or not this user's own folder; the person's own status line stays`)
  return made.exitCode === 0
}

/** The marker, once the switch is on and the folder passed its checks. */
async function writeMarker($: EngineInterface, opened: Gate, id: string): Promise<void> {
  if (!opened.on || opened.folderRefused || opened.folder === undefined || !ID.test(id)) return
  const marker = `${opened.folder}/${id}.on`
  if (!(await $.fs.exists(marker))) await $.fs.write(marker, `${id}\n`)
}

const ATTEMPTS = 3
const RETRY_MS = 250

/**
 * The band for a session id, opened once and never waited on by a draw: the
 * switch and the folder checks, then the marker, then git and the readouts.
 * The relay's first run waits for the marker over that gap. An opening the
 * engine aborted is tried again on a timer with backoff, three attempts in
 * all; one that failed, or the last attempt, gives the line back, reported
 * once, so a broken switch is not read again on every draw.
 */
function begin($: EngineInterface, id: string): Opened {
  if (current !== undefined) {
    cancelRetry(current)
    current.session?.timer?.cancel()
  }
  let markedDone = () => {}
  const marked = new Promise<void>(resolve => {
    markedDone = resolve
  })
  const opened: Opened = { id, marked, session: undefined, retry: undefined, settle: () => markedDone() }
  current = opened
  const attempt = (n: number): void => {
    opened.retry = undefined
    gate($)
      .then(async decided => {
        // Ended or replaced meanwhile: no marker for it.
        if (current !== opened) return markedDone()
        await writeMarker($, decided, id)
        markedDone()
        const session = await open($, id, decided)
        if (current !== opened) {
          session.timer?.cancel()
          return
        }
        opened.session = session
        $.ui.invalidate('ui.render')
      })
      .catch((error: unknown) => {
        if (current !== opened) return markedDone()
        if (isAbort(error) && n < ATTEMPTS) {
          $.ui.log(`${$.plugin.name}: opening session ${id} was cut short, attempt ${n}: ${String(error)}`, { to: 'debug' })
          opened.retry = $.clock.after(RETRY_MS * 2 ** (n - 1), () => attempt(n + 1))
          return
        }
        markedDone()
        report($, isAbort(error) ? `opening session ${id} was cut short ${ATTEMPTS} times; the person's own status line stays` : `off for session ${id}: ${String(error)}`)
        // The person's own status line comes back; the relay's .nomod stays, so it does not wait again.
        relayFolder($)
          .then(folder => removeRelayFiles($, folder, id, ['on', 'json']))
          .catch((cleanup: unknown) => report($, `the marker for ${id} was not removed: ${String(cleanup)}`))
      })
  }
  attempt(1)
  return opened
}

/** The id the engine answers now, begun when new. */
async function seen($: EngineInterface): Promise<Opened> {
  const id = await $.session.id()
  return current?.id === id ? current : begin($, id)
}

/** The rest of the opening, after the gate: the relay file, git and the readouts. */
async function open($: EngineInterface, id: string, decided: Gate): Promise<Session> {
  const [home, profile, configDir, usage, now] = await Promise.all([
    $.env.get('HOME'),
    $.env.get('CLAUDE_PROFILE'),
    $.env.get('CLAUDE_CONFIG_DIR'),
    $.session.usage(),
    $.clock.now(),
  ])
  const session: Session = {
    id,
    repo: decided.repo,
    checkout: decided.checkout,
    on: decided.on,
    profile: { HOME: home, CLAUDE_PROFILE: profile, CLAUDE_CONFIG_DIR: configDir },
    folder: decided.folder,
    relay: undefined,
    fallback: undefined,
    git: null,
    gitCwd: undefined,
    gitAt: now,
    readouts: null,
    task: { ...NEW_TASK, startCost: usage.cost?.usd },
    view: 'full',
    refreshing: false,
    refreshAgain: false,
    timer: undefined,
    folderRefused: decided.folderRefused,
    subscription: false,
  }
  noteWindows($, session, usage.rateLimits)
  if (!session.on) {
    // A marker left from a run with the switch on.
    if (!decided.folderRefused) await removeRelayFiles($, decided.folder, id, ['on', 'json'])
    return session
  }
  await readRelay($, session)
  await refresh($, session)
  session.fallback = session.relay === undefined ? await fallbackStatus($, session) : undefined
  session.timer = $.clock.every(POLL_MS, () => {
    poll($, session).catch((error: unknown) => {
      if (!isAbort(error)) report($, `the relay file was not read: ${String(error)}`)
    })
  })
  return session
}


const relayFile = (session: Session, ext: 'on' | 'json') =>
  session.folder !== undefined && ID.test(session.id) ? `${session.folder}/${session.id}.${ext}` : undefined

/** The stat of a path, or undefined when it does not exist; other failures throw. */
async function statOrMissing($: EngineInterface, path: string) {
  return $.fs.stat(path).catch((error: unknown) => {
    if (String(error).includes('ENOENT')) return undefined
    throw error
  })
}

/** Reads the relay file when its mtime moved; true when the status changed. */
async function readRelay($: EngineInterface, session: Session): Promise<boolean> {
  const file = relayFile(session, 'json')
  if (file === undefined) return false
  const stat = await statOrMissing($, file)
  if (stat === undefined || stat.mtimeMs === session.relay?.mtimeMs) return false
  const text = await $.fs.read(file)
  let parsed: unknown
  try {
    parsed = JSON.parse(text)
  } catch (error) {
    report($, `the relay file ${file} does not parse: ${String(error)}`)
    return false
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    report($, `the relay file ${file} holds no JSON object`)
    return false
  }
  session.relay = { mtimeMs: stat.mtimeMs, status: parsed as Json }
  return true
}

async function poll($: EngineInterface, session: Session): Promise<void> {
  if (!(await readRelay($, session))) return
  // The relay is written only while the engine draws, so this runs nothing
  // while the session is idle; it catches a commit made in another terminal.
  const cwd = statusCwd(session)
  const moved = cwd !== undefined && cwd !== session.gitCwd
  if (moved || (await $.clock.now()) - session.gitAt >= GIT_EVERY_MS) await refresh($, session)
  $.ui.invalidate('ui.render')
}

function statusCwd(session: Session): string | undefined {
  const workspace = session.relay?.status.workspace
  const cwd = workspace !== null && typeof workspace === 'object' ? (workspace as Json).current_dir : undefined
  return typeof cwd === 'string' && cwd !== '' ? cwd : undefined
}

/** git and the readouts, one refresh at a time; a call during one asks for one more. */
async function refresh($: EngineInterface, session: Session): Promise<void> {
  if (session.refreshing) {
    session.refreshAgain = true
    return
  }
  session.refreshing = true
  try {
    do {
      session.refreshAgain = false
      session.gitAt = await $.clock.now()
      const cwd = statusCwd(session) ?? (await $.session.cwd())
      const [git, readouts] = await Promise.all([readGit($, cwd), readReadouts($, session)])
      session.git = git
      session.gitCwd = cwd
      session.readouts = readouts
    } while (session.refreshAgain)
  } finally {
    session.refreshing = false
  }
}

function refreshInBackground($: EngineInterface, session: Session): void {
  refresh($, session)
    .then(() => $.ui.invalidate('ui.render'))
    .catch((error: unknown) => {
      if (!isAbort(error)) report($, `git and the readouts were not refreshed: ${String(error)}`)
    })
}

// GIT_OPTIONAL_LOCKS=0: the band refreshes while agents run git in the same
// tree, and status would otherwise take index.lock against their commits.
async function readGit($: EngineInterface, cwd: string): Promise<Git | null> {
  const env = { GIT_OPTIONAL_LOCKS: '0' }
  // A folder git cannot start in (one since removed) shows no git segments, as
  // a folder outside a work tree does.
  const status = await run($, ['git', 'status', '--porcelain=v2', '--branch'], { cwd, env }).catch((error: unknown) => {
    if (isAbort(error)) throw error
    $.ui.log(`${$.plugin.name}: git did not start in ${cwd}: ${String(error)}`, { to: 'debug' })
    return undefined
  })
  if (status === undefined || status.exitCode !== 0) return null
  const detached = status.stdout.includes('# branch.head (detached)\n')
  const short = detached ? await run($, ['git', 'rev-parse', '--short', 'HEAD'], { cwd, env }) : undefined
  return parseGit(status.stdout, short?.exitCode === 0 ? short.stdout : '')
}

// The reader starts only when the readout folder exists, so a repository no
// unit writes to pays nothing.
async function readReadouts($: EngineInterface, session: Session): Promise<string | null> {
  const folder = await statOrMissing($, `${session.repo}/.agents/.readout`)
  if (folder?.kind !== 'dir') return null
  const sessionId = session.relay?.status.session_id
  const answer: Answer | undefined = await run($, [
    'python3',
    `${session.repo}/.agents/hooks/lib/readout.py`,
    'strip',
    session.repo,
    typeof sessionId === 'string' ? sessionId : session.id,
  ]).catch((error: unknown) => {
    if (isAbort(error)) throw error
    report($, `readout.py did not start: ${String(error)}`)
    return undefined
  })
  if (answer === undefined || answer.exitCode !== 0) return READER_FAILED
  return answer.stdout.replace(/\n+$/, '')
}

/** Puts back a marker something removed, with no process. */
async function keepMarker($: EngineInterface, session: Session): Promise<void> {
  const marker = relayFile(session, 'on')
  if (marker === undefined || session.folderRefused) return
  if (!(await $.fs.exists(marker))) await $.fs.write(marker, `${session.id}\n`)
}

const ALL_RELAY_FILES = ['on', 'json', 'nomod'] as const

/**
 * The id's relay files of these kinds. A band that is switched off keeps
 * <id>.nomod: it says no band came for the id, so the relay stops waiting.
 */
async function removeRelayFiles(
  $: EngineInterface,
  folder: string | undefined,
  id: string,
  kinds: readonly (typeof ALL_RELAY_FILES)[number][],
): Promise<void> {
  if (folder === undefined || !ID.test(id)) return
  const files = kinds.map(kind => `${folder}/${id}.${kind}`)
  const present = await Promise.all(files.map(file => $.fs.exists(file)))
  if (!present.some(Boolean)) return
  const removed = await run($, ['rm', '-f', ...files])
  if (removed.exitCode !== 0) report($, `could not remove ${files.join(' ')}: ${removed.stderr.trim()}`)
}

/** Before the first relay write, the figures the engine gives a mod. */
async function fallbackStatus($: EngineInterface, session: Session): Promise<Json> {
  const [usage, model, rows, cwd] = await Promise.all([$.session.usage(), $.session.model(), $.config.list(), $.session.cwd()])
  const row = (key: string) => rows.find(entry => entry.key === key)?.value
  const limit = (kind: string) => {
    const found = usage.rateLimits.find(entry => entry.kind === kind)
    if (found === undefined) return undefined
    const reset = found.resetsAt === undefined ? undefined : Math.floor(Date.parse(found.resetsAt) / 1000)
    return { used_percentage: found.percentUsed, resets_at: reset === undefined || Number.isNaN(reset) ? undefined : reset }
  }
  const style = row('outputStyle')
  return {
    session_id: session.id,
    transcript_path: '',
    workspace: { current_dir: cwd },
    model: { display_name: model },
    thinking: { enabled: row('thinking') === true },
    output_style: typeof style === 'string' ? { name: style } : undefined,
    context_window:
      usage.context.percent === undefined
        ? undefined
        : { used_percentage: usage.context.percent, context_window_size: usage.context.window, current_usage: { input_tokens: usage.context.tokens ?? 0 } },
    rate_limits: { five_hour: limit('five_hour'), seven_day: limit('seven_day') },
    cost: usage.cost === undefined ? undefined : { total_cost_usd: usage.cost.usd },
  }
}

function costNow(session: Session): number | undefined {
  const cost = session.relay?.status.cost
  const total = cost !== null && typeof cost === 'object' ? (cost as Json).total_cost_usd : undefined
  return typeof total === 'number' ? total : (session.task.lastCost ?? session.task.startCost)
}

function project(session: Session): string {
  const cwd = statusCwd(session) ?? session.repo
  return cwd.replace(/\/+$/, '').split('/').pop() ?? cwd
}

/** The windows Claude Code reports to a subscription; a gateway's `spend_limit` is billed by use. */
const SUBSCRIPTION_WINDOWS: readonly string[] = ['five_hour', 'seven_day']

/** Whether the relay's copy names a subscription window under `rate_limits`. */
function hasWindow(status: Json): boolean {
  const limits = status.rate_limits
  if (limits === null || typeof limits !== 'object') return false
  const named = limits as Json
  return SUBSCRIPTION_WINDOWS.some(kind => named[kind] !== null && typeof named[kind] === 'object')
}

/** Marks the session a subscription once the engine reports one of its windows. */
function noteWindows($: EngineInterface, session: Session, limits: readonly SessionRateLimit[]): void {
  if (session.subscription || !limits.some(limit => SUBSCRIPTION_WINDOWS.includes(limit.kind))) return
  session.subscription = true
  $.ui.invalidate('ui.render')
}

/** Terminal cells a text takes: two for a wide character (an emoji, CJK), one for the rest. */
function cells(text: string): number {
  let count = 0
  for (const char of text) count += WIDE.test(char) ? 2 : 1
  return count
}
// Emoji drawn as emoji, Hangul jamo, CJK and its punctuation, kana, Yi, Hangul
// syllables, compatibility ideographs and forms, and the full-width forms.
const WIDE = /[\p{Emoji_Presentation}\u{1100}-\u{115F}\u{2E80}-\u{303E}\u{3041}-\u{33FF}\u{3400}-\u{4DBF}\u{4E00}-\u{9FFF}\u{A000}-\u{A4CF}\u{AC00}-\u{D7A3}\u{F900}-\u{FAFF}\u{FE30}-\u{FE4F}\u{FF00}-\u{FF60}\u{FFE0}-\u{FFE6}\u{20000}-\u{3FFFD}]/u

const SPACE: Run = { text: '  ', color: DIM, bold: false }
const ITEM_SPACE: Run = { text: ' '.repeat(ITEM_GAP), color: DIM, bold: false }

/** The task's own item: tests, callers open, and its cost where it is billed; empty when none holds. */
function taskRuns(session: Session): Run[] {
  const task = session.task
  const parts: Run[][] = []
  if (task.tests !== 'none') {
    const color = task.tests === 'pass' ? GREEN : task.tests === 'fail' ? RED : DIM
    parts.push([{ text: `tests ${task.tests}`, color, bold: false }])
  }
  const callers = callersText(task.callers)
  if (callers !== undefined) parts.push([{ text: callers, color: YEL, bold: false }])
  const cost = billedCost(task, costNow(session), session.subscription)
  if (cost !== undefined) {
    const shown: Run[] = [{ text: `${cost.task} task`, color: FG, bold: false }]
    if (cost.last !== undefined) shown.push(SPACE, { text: `last ${cost.last}`, color: DIM, bold: false })
    parts.push(shown)
  }
  return merge(parts.flatMap((part, index) => (index === 0 ? part : [SPACE, ...part])))
}

/**
 * One item: its runs on one line, cut at its end. On the panel, runs with no
 * colour of their own take the band's, and dim ones the dim that reads there.
 */
function line($: EngineInterface, e: ResolveInput, runs: readonly Run[], key: string): RenderElement {
  const { Box, Text } = $.ui.resolve(e)
  const color = (run: Run) => (run.color === DIM ? MUTED : (run.color ?? undefined))
  return (
    <Box key={key} flexShrink={1}>
      <Text wrap="truncate-end" color={FG}>
        {runs.map(part => (
          <Text color={color(part)} bold={part.bold}>
            {part.text}
          </Text>
        ))}
      </Text>
    </Box>
  )
}

/**
 * The band's own work after an engine event it passed on: never in the way of
 * that event's result, its failure reported instead.
 */
async function afterward($: EngineInterface, what: string, work: (session: Session) => void | Promise<void>): Promise<void> {
  try {
    const session = (await seen($)).session
    if (session?.on === true) await work(session)
  } catch (error) {
    if (!isAbort(error)) report($, `the band missed ${what}: ${String(error)}`)
  }
}

/**
 * The git top level of the session's own folder, so a worktree session reads
 * its own files and HEAD; undefined, reported, when git cannot name one.
 */
async function ownTopLevel($: EngineInterface, session: Session): Promise<string | undefined> {
  const folder = statusCwd(session) ?? (await $.session.cwd())
  const top = await run($, ['git', '-C', folder, 'rev-parse', '--show-toplevel']).catch((error: unknown) => {
    if (isAbort(error)) throw error
    report($, `git did not start in ${folder}: ${String(error)}`)
    return undefined
  })
  if (top === undefined) return undefined
  if (top.exitCode !== 0) {
    report($, `git names no top level for ${folder}: ${top.stderr.trim()}`)
    return undefined
  }
  return top.stdout.trim()
}

/** Callers open: removed-callers.py over the task's edited Python files. */
async function checkCallers($: EngineInterface, session: Session): Promise<void> {
  const project = await ownTopLevel($, session)
  if (project === undefined) {
    session.task = { ...session.task, callers: { kind: 'failed' } }
    $.ui.invalidate('ui.render')
    return
  }
  const answer = await run($, ['python3', `${session.checkout}/.agents/hooks/lib/removed-callers.py`, '--json', project], {
    stdin: `${session.task.editedPy.join('\n')}\n`,
  }).catch((error: unknown) => {
    if (isAbort(error)) throw error
    report($, `removed-callers.py did not run: ${String(error)}`)
    return undefined
  })
  if (answer !== undefined && answer.exitCode !== 0) report($, `removed-callers.py failed: ${answer.stderr.trim()}`)
  session.task = { ...session.task, callers: answer === undefined ? { kind: 'failed' } : parseCallers(answer.exitCode, answer.stdout) }
  $.ui.invalidate('ui.render')
}

export const register: Register = on => {
  // The marker before anything else, so the relay's first run is silent.
  on('session.start', async ($, e, next) => {
    try {
      await (await seen($)).marked
    } catch (error) {
      if (!isAbort(error)) report($, `the band did not start: ${String(error)}`)
    }
    return next(e)
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.plugin !== $.plugin.name || e.props.hasSurvey) return next(e)
    const session = (await seen($)).session
    if (session === undefined || !session.on) return next(e)
    await keepMarker($, session)
    if (session.relay === undefined) session.fallback = await fallbackStatus($, session)
    const status = session.relay?.status ?? session.fallback ?? {}
    if (!session.subscription && hasWindow(status)) session.subscription = true
    const strip = stripRows(status, session.profile, session.git, await $.clock.now(), session.readouts)
    const rows = strip.filter(row => row.length > 0)
    const task = taskRuns(session)
    // Identity, model and the task, by place: an empty identity never brings the readouts in.
    const folded = merge(
      [strip[0] ?? [], strip[1] ?? [], task].filter(part => part.length > 0).flatMap((part, index) => (index === 0 ? part : [ITEM_SPACE, ...part])),
    )

    const toggle = () => {
      session.view = session.view === 'full' ? 'line' : 'full'
      $.ui.invalidate('ui.render')
    }
    const copy = async () => {
      const text = markdown(session.task, { project: project(session), model: await $.session.model(), session: session.id, costNow: costNow(session) })
      const done = await $.ui.copy({ text, surface: e.surface })
      $.ui.toast(done.isCopied ? 'Task copied as Markdown' : `Copy failed: ${done.reason}`)
    }

    const { Box, Button, Text } = $.ui.resolve(e)
    // Folding hides the readouts and stops the wrap: it is offered while either
    // would change what is drawn, and while folded, to unfold.
    const room = e.props.bodyColumns - 2 * PAD - GAP - cells(`${FOLD}${' '.repeat(GAP)}${COPY}`)
    const hasReadouts = (strip[2]?.length ?? 0) > 0
    const canFold = session.view === 'line' || hasReadouts || cells(folded.map(run => run.text).join('')) > room
    // A plain Button's label takes the terminal's own colour, which a light profile makes dark on the panel.
    const button = (key: string, label: string, onPress: () => void | Promise<void>) => (
      <Button key={key} plain label={label} onPress={onPress}>
        <Text color={FG}>{label}</Text>
      </Button>
    )
    const controls = [button('copy', COPY, copy)]
    if (canFold) controls.unshift(button('fold', session.view === 'full' ? FOLD : 'Full', toggle))
    const buttons = (
      <Box flexShrink={0} gap={GAP}>
        {controls}
      </Box>
    )
    // The band's palette is fixed, so it carries its own ground on every surface.
    if (session.view === 'line') {
      return (
        <Box backgroundColor={PANEL} paddingX={PAD} flexDirection="row" gap={GAP}>
          <Box flexGrow={1} flexShrink={1}>
            {line($, e, folded, 'line')}
          </Box>
          {buttons}
        </Box>
      )
    }
    const items = rows.map((row, index) => line($, e, row, `row-${index + 1}`))
    if (task.length > 0) items.push(line($, e, task, 'task'))
    return (
      <Box backgroundColor={PANEL} paddingX={PAD} flexDirection="row" gap={GAP}>
        <Box flexDirection="row" flexWrap="wrap" flexGrow={1} flexShrink={1} columnGap={ITEM_GAP}>
          {items}
        </Box>
        {buttons}
      </Box>
    )
  })

  // Rate-limit windows come with a response's headers, before the relay's copy
  // names them: a subscription is known as the first one lands.
  on('session.measure', async ($, e, next) => {
    const measured = await next(e)
    await afterward($, 'a measurement', session => noteWindows($, session, e.rateLimits))
    return measured
  })

  // A test run sets the state, a later code edit makes it stale; git and the
  // readouts may have moved.
  on('tool.call', async ($, e, next) => {
    if (e.tool !== 'Bash' && e.tool !== 'Edit' && e.tool !== 'Write') return next(e)
    const ran = await next(e)
    if (ran.deny !== undefined) return ran
    await afterward($, 'a tool call', session => {
      // A background run resolves at once, before its tests ran.
      if (e.tool === 'Bash') {
        if (e.run_in_background !== true) session.task = afterBash(session.task, e.command, ran.isError === true)
      }
      else if (ran.isError !== true) session.task = afterEdit(session.task, e.file_path)
      refreshInBackground($, session)
    })
    return ran
  })

  on('prompt.submit', async ($, e, next) => {
    const submitted = await next(e)
    await afterward($, 'a prompt', session => refreshInBackground($, session))
    return submitted
  })

  on('turn.complete', async ($, e, next) => {
    const completed = await next(e)
    if (e.agentId !== undefined) return completed
    await afterward($, 'a turn', async session => {
      const usage = await $.session.usage()
      noteWindows($, session, usage.rateLimits)
      session.task = afterTurn(session.task, usage.cost?.usd, e.durationMs)
      $.ui.invalidate('ui.render')
      if (session.task.editedPy.length > 0) await checkCallers($, session)
    })
    return completed
  })

  // Only the ending id's files go: the process may go on under a new id.
  on('session.end', async ($, e, next) => {
    // A marker still being written for the ending id lands before the removal.
    const ending = current?.id === e.sessionId ? current : undefined
    if (ending !== undefined) {
      current = undefined
      cancelRetry(ending)
      await ending.marked
      ending.session?.timer?.cancel()
    }
    await relayFolder($)
      .then(folder => removeRelayFiles($, folder, e.sessionId, ALL_RELAY_FILES))
      .catch((error: unknown) => {
        if (!isAbort(error)) report($, `the relay files of ${e.sessionId} were not removed: ${String(error)}`)
      })
    return next(e)
  })
}
