import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { posix, win32 } from 'node:path'
import { isDeepStrictEqual } from 'node:util'

assert.equal(process.version, 'v24.22.2', 'use the Node version documented in README.md')
const executable = process.argv[2]
assert.ok(executable, 'expected the path of the built comparison binary')

const examples = [
  [':'], ['CONx'], ['COM1é'], ['com1🐈'], ['LPT³:foo'], ['PRN:'], ['//./NUL:foo'],
  ['a', 'CON:', '..', 'file'], ['COM1:/x/../y'], ['//?/COM1:foo'], ['COM1\0'],
  ['a\\COM1:', '..', 'x'], ['a/COM1:', '..', 'x'], ['//', 'AUX:', 'x/../y'],
  ['a\\CON:\\..\\file'], ['\\\\?\\COM1:foo'], ['///COM1:/../x'],
  ['a/CON:/../file'], ['/COM1:/../x'],
  [], [''], ['.', '..', 'a', '..'], ['/', '/'], ['//', 'host', 'share'],
  ['//a/b'], ['//a/b/'], ['//a/b///c'], ['/..'], ['//..'], ['/.env'],
  ['C:'], ['C:..\\foo'], ['C:/'], ['C:\\a\\..\\b'], ['C:dir', '/leaf'],
  ['\\\\wsl.localhost\\Ubuntu\\home\\project\\readme.md'],
  ['//?/UNC/host/share/../path'], ['//?/C:/..'], ['//./pipe/name'],
  ['./x:y'], ['x/../Z:y'], ['C:\\', 'foo', '..', 'file'], ['//?', 'c:'],
  ['//./'], ['//?/'], ['..//'], ['foo:'], ['a\x00b/leaf'], ['a//b/./c/../'],
  ['中/🦎.zig'], ['/dir/file.tar.gz'], ['.config.json'], ['..foo'],
  ['/', 'a'.repeat(8000), '..', 'b'], ['a/../'.repeat(8000)]
]
const pieces = ['', '/', '\\', '\\\\', '//', '..', '.', '...', '中文', '🐈', 'é', 'e\u0301',
  'x', 'foo.bar', 'd:', 'foo:', 'X:/', ':', '?', ' ', 'a/../', '._', '\x00', 'COM1', 'ñ', '9:']
let seed = 0xc001cafe
function choose(n) {
  seed ^= seed << 13
  seed ^= seed >>> 17
  seed ^= seed << 5
  return (seed >>> 0) % n
}
function word() {
  return Array.from({ length: choose(12) }, () => pieces[choose(pieces.length)]).join('')
}
for (let i = 0; i < 12000; i++) examples.push([word(), ...Array.from({ length: choose(5) }, word)])

const records = [
  { name: 'a', ext: 'txt' }, { root: '/', name: 'a', ext: '.txt' },
  { dir: '/x', root: '/', base: 'b', name: 'n', ext: '.e' }, { dir: '/x' },
  { root: 'D:', name: 'share' }, { dir: '\\', name: 'file' }, { ext: '.' }, {},
]
for (let i = 0; i < 3000; i++) {
  records.push({ root: word(), dir: word(), base: i % 2 ? word() : '', name: word(), ext: word() })
}

let failures = 0
const seen = new Map()
for (const [dialect, p] of Object.entries({ posix, win32 })) {
  for (let start = 0; start < examples.length; start += 1000) {
    const batch = examples.slice(start, start + 1000).map((parts, i) => ({
      dialect, parts, record: records[start + i],
    }))
    const result = spawnSync(executable, [], {
      input: JSON.stringify(batch), encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
    })
    assert.ifError(result.error)
    assert.equal(result.status, 0, result.stderr)
    const actual = JSON.parse(result.stdout)
    assert.equal(actual.length, batch.length)
    for (const [i, { parts, record }] of batch.entries()) {
      const s = parts[0] ?? ''
      const parsed = p.parse(s)
      const expected = {
        absolute: p.isAbsolute(s), dirname: p.dirname(s), basename: p.basename(s),
        extname: p.extname(s), parse: parsed, format: p.format(record ?? parsed),
        normalized: p.normalize(s), joined: p.join(...parts),
      }
      assert.deepEqual(Object.keys(actual[i]).sort(), Object.keys(expected).sort())
      for (const field in expected) {
        if (isDeepStrictEqual(actual[i][field], expected[field])) continue
        failures++
        const key = dialect + '.' + field
        const count = (seen.get(key) ?? 0) + 1
        seen.set(key, count)
        if (count <= 5) console.error(key, JSON.stringify([field === 'format' ? (record ?? parsed) : field === 'joined' ? parts : s, actual[i][field], expected[field]]))
      }
    }
  }
}
if (failures) console.error(Object.fromEntries(seen))
assert.equal(failures, 0)
console.log('Node', process.version, 'matched', examples.length * 2, 'cases across both dialects, 8 operations each')

// Resolve each side from an explicit absolute directory, even for empty parts.
// A process with a different working directory must produce the same answers.
for (let start = 0; start < examples.length; start += 1000) {
  const batch = examples.slice(start, start + 1000).map((parts, i) => ({
    dialect: 'posix', parts, cwd: ['/', '/work/app', '//work/a/../b/'][i % 3],
  }))
  const result = spawnSync(executable, [], {
    input: JSON.stringify(batch), encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
  })
  assert.ifError(result.error)
  assert.equal(result.status, 0, result.stderr)
  const actual = JSON.parse(result.stdout)
  assert.equal(actual.length, batch.length)
  for (const [i, { cwd, parts }] of batch.entries()) {
    const [from = '', to = ''] = parts
    const expected = {
      resolved: posix.resolve(cwd, ...parts),
      relative: posix.relative(posix.resolve(cwd, from), posix.resolve(cwd, to)),
    }
    assert.deepEqual(actual[i], expected, JSON.stringify({ cwd, parts, expected, actual: actual[i] }))
  }
}
console.log('POSIX resolution and relative paths matched', examples.length, 'input lists')
