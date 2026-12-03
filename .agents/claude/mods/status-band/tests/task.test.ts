import { expect, test } from 'claude-code/testing'

import { NEW_TASK, billedCost, isTestRun } from '../hooks/task'

// Whether a Bash command's exit status is a test runner's, so the band may
// read pass or fail from it.

test('a runner in command position counts, through a launcher or after &&', async () => {
  for (const command of [
    'pytest -q',
    'pytest 2>&1',
    'FORCE_COLOR=0 pytest tests/',
    'uv run pytest tests/ -q',
    'python -m pytest',
    'python3 -m pytest -x',
    'npx vitest run',
    'pnpm exec jest',
    'npm test',
    'npm run test',
    'go test ./...',
    'cd app && pytest',
    'pytest && echo ok',
    'time pytest',
    'time -p pytest',
    'env CI=1 FOO=bar pytest',
    'timeout 600 pytest',
    'timeout -s KILL 10m pytest',
    'nice pytest',
    'nice -n 10 pytest',
    'command pytest',
    '(cd app && pytest)',
    'pytest;',
    'pytest\n',
    'pytest -q  # all of it',
    'FOO="a b" pytest',
    "FOO='a b' pytest",
    'uv run --with x pytest',
    'uv run --frozen --python 3.14 pytest -q',
    'npm run test:unit',
    'pnpm test -- --watch=false',
    'npm run test.unit',
    'yarn test-ci',
    'cd app && \\\n  pytest -q',
    'uv run \\\npytest',
  ]) {
    expect(isTestRun(command), command).toBe(true)
  }
})

test('this repository\'s own runners count', async () => {
  for (const command of [
    '.agents/suite.sh',
    '/Users/me/repo/.agents/suite.sh',
    '.agents/check-all.sh',
    'bash .agents/test-owed.sh',
    '.agents/test-statusline.sh',
    'python3 .agents/test-lsp.py',
    'claude plugin test .agents/claude/mods/status-band',
    'command claude plugin test .agents/claude/mods/status-band',
  ]) {
    expect(isTestRun(command), command).toBe(true)
  }
})

test('a runner whose exit status does not reach the end does not count', async () => {
  for (const command of [
    'pytest -q 2>&1 | tail -20',
    'pytest | tee log',
    'pytest &',
    'pytest; echo done',
    'pytest || true',
    'pytest\necho done',
  ]) {
    expect(isTestRun(command), command).toBe(false)
  }
})

test('a runner word anywhere but command position does not count', async () => {
  for (const command of [
    'uv pip install pytest',
    'rg jest',
    'echo "pytest"',
    'git commit -m "run pytest | tail"',
    'cat .agents/test-owed.sh',
    'command -v pytest',
    'npm run testdata:seed',
    'yarn testing',
    'ls',
  ]) {
    expect(isTestRun(command), command).toBe(false)
  }
})

test('a comment ends at its newline, so the command after it decides', async () => {
  expect(isTestRun("pytest -q  # confirm it's green\ngit status")).toBe(false)
  expect(isTestRun('git status  # then pytest')).toBe(false)
  expect(isTestRun('# pytest\nls')).toBe(false)
  expect(isTestRun("cd app  # don't skip\npytest")).toBe(true)
})

test('a quote still open at the end is no test run', async () => {
  expect(isTestRun("pytest -q -k 'login")).toBe(false)
  expect(isTestRun('pytest -m "slow')).toBe(false)
})

// The cost the band shows: none on a subscription, none that rounds to $0.00.

const BEGAN_AT_ONE = { ...NEW_TASK, startCost: 1, lastCost: 1.75, turnCosts: [0.75] }

test('billed, the task cost and the last turn\'s show', async () => {
  expect(billedCost(BEGAN_AT_ONE, 2.25, false)).toEqual({ task: '$1.25', last: '$0.75' })
})

test('on a subscription no cost shows, whatever it came to', async () => {
  expect(billedCost(BEGAN_AT_ONE, 2.25, true)).toBeUndefined()
})

test('a task cost under half a cent shows nothing, as $0.00 would say nothing', async () => {
  expect(billedCost({ ...NEW_TASK, startCost: 1 }, 1.004, false)).toBeUndefined()
  expect(billedCost({ ...NEW_TASK, startCost: 1 }, 1.006, false)).toEqual({ task: '$0.01', last: undefined })
})

test('a last turn under half a cent leaves the task cost alone', async () => {
  expect(billedCost({ ...NEW_TASK, startCost: 1, turnCosts: [0.004] }, 1.5, false)).toEqual({ task: '$0.50', last: undefined })
})

test('no cost figure at all shows nothing', async () => {
  expect(billedCost(NEW_TASK, undefined, false)).toBeUndefined()
})
