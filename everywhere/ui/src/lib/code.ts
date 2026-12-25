// The few parts of code worth telling apart, for any language, and changes to code. As in CodeColors.swift, CodeGuess.swift and Diff.swift.

export type Kind = 'comment' | 'string' | 'number' | 'word'
export interface Part { text: string; kind?: Kind }

const plain = new Set('text txt plain log output markdown md diff'.split(' '))
const slashOnly = new Set('c cpp c++ h css swift js javascript ts typescript go java rust kotlin'.split(' '))
const words = new Set(`func def fn function class struct enum protocol interface trait impl extension type typealias typedef module namespace package import from export include use using
  let var val const static final public private protected internal fileprivate open override async await throws throw try catch finally except raise defer go chan select
  if else elif unless guard switch case default match when for while loop do repeat until break continue return yield in of is as not and or new delete this self super
  true false True False nil null None undefined void where with lambda pass global nonlocal mut pub extern unsafe some any then fi done esac echo
  SELECT FROM WHERE INSERT INTO UPDATE DELETE CREATE TABLE JOIN LEFT INNER ON GROUP ORDER BY LIMIT AND OR NOT NULL VALUES SET AS`.split(/\s+/))

/** Names people write after the marks that open a block. */
export const languages = new Set([...plain, ...slashOnly, ...`python py ruby rb bash sh shell zsh console json yaml yml toml xml html sql lua php
  perl r scala dart elixir haskell hs zig jsx tsx scss graphql dockerfile makefile golang rs objc`.split(/\s+/)])

const starts = ['func ', 'def ', 'class ', 'struct ', 'enum ', 'import ', 'from ', 'const ', 'let ', 'var ', 'return ', 'public ', 'private ', 'static ', 'package ', '#include', '#!', '//', '/*', '}', '</', '<!', 'SELECT ', '$ ']
function isStrong(line: string): boolean {
  if (/[{;}([]$|\):$|^[\])]$|^\],$/.test(line)) return true
  const start = starts.find(s => line.startsWith(s))
  // "Let", "from" and "import" begin sentences too. Code has some sign of itself after them.
  return !!start && (!start.endsWith(' ') || start === '$ ' || /[=(){}<>:;*"']/.test(line) || line.split(' ').filter(Boolean).length <= 3)
}
/** Tells pasted code from pasted sentences. It would rather miss some code than take someone's words for it. */
export function isCode(text: string): boolean {
  const lines = text.split('\n').filter(l => l.trim())
  if (lines.length < 2 || lines.length > 5000) return false
  let strong = 0, some = 0
  for (const source of lines) {
    const line = source.trim()
    if (isStrong(line)) { strong++; some++ } else if (/^\s/.test(source) || line.endsWith(',') && /["=():]/.test(line)) some++
  }
  return strong > 0 && some * 2 >= lines.length
}

/** Longer code is drawn plain, so a huge paste costs nothing. */
export function colored(code: string, language: string): Part[] {
  const l = language.toLowerCase()
  if (code.length > 20_000 || plain.has(l)) return [{ text: code }]
  const comment = ['/\\*[^]*?(?:\\*/|$)', '(?<!:)//[^\\n]*']
  if (!slashOnly.has(l)) comment.push('(?<=^|\\s)#(?=[ !#\\n]|$)[^\\n]*')
  if (['sql', 'lua', 'haskell', 'hs'].includes(l)) comment.push('--[^\\n]*')
  const pattern = new RegExp(
    `(?<comment>${comment.join('|')})` +
    `|(?<string>"""(?:\\\\[^]|[^\\\\])*?(?:"""|$)|\`\`\`[^]*?(?:\`\`\`|$)|"(?:\\\\[^]|[^"\\\\\\n])*"|\`(?:\\\\[^]|[^\`\\\\])*\`|(?<![\\p{L}\\p{N}])'(?:\\\\[^]|[^'\\\\\\n])*')` +
    `|(?<word>[\\p{L}_@$][\\p{L}\\p{N}_]*)|(?<number>\\d(?:\\w|\\.(?=\\d))*)`, 'gu')
  const out: Part[] = []
  let at = 0
  for (const m of code.matchAll(pattern)) {
    const g = m.groups!, kind: Kind | undefined = g.comment ? 'comment' : g.string ? 'string' : g.number ? 'number' : words.has(m[0]) && code[m.index - 1] !== '.' ? 'word' : undefined
    if (!kind) continue
    if (m.index > at) out.push({ text: code.slice(at, m.index) })
    out.push({ text: m[0], kind })
    at = m.index + m[0].length
  }
  if (at < code.length) out.push({ text: code.slice(at) })
  return out
}

export type Change = 'added' | 'removed' | 'same' | 'about'

export function isDiff(code: string, language: string): boolean {
  if (['diff', 'patch'].includes(language.toLowerCase())) return true
  return !language && (code.startsWith('diff --git ') || /^--- [^\n]*\n\+\+\+ /.test(code))
}

export function changes(code: string): { kind: Change; line: string }[] {
  const lines = code.split('\n')
  let old = 0, now = 0
  return lines.map((line, i) => {
    let kind: Change
    // While a counted stretch goes on, `--- x` is a line `-- x` that went.
    if ((old > 0 || now > 0) && (!line || ' +-\\'.includes(line[0]!))) {
      if (line[0] === '+') { kind = 'added'; now-- }
      else if (line[0] === '-') { kind = 'removed'; old-- }
      else if (line[0] === '\\') kind = 'about'
      else { kind = 'same'; old--; now-- }
      return { kind, line }
    }
    const m = line.match(/^@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/)
    if (m) { old = +(m[1] ?? 1); now = +(m[2] ?? 1); kind = 'about' }
    else if ((line.startsWith('--- ') && lines[i + 1]?.startsWith('+++ ')) || (line.startsWith('+++ ') && lines[i - 1]?.startsWith('--- ')) || /^(@@|diff --git |index |\\ No newline)/.test(line)) kind = 'about'
    else kind = line.startsWith('+') ? 'added' : line.startsWith('-') ? 'removed' : 'same'
    return { kind, line }
  })
}
