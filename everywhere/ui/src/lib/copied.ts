import { opens, shown } from './links.ts'
import { blocks, clean, inline, type Item } from './markdown.ts'
import { bold, code, inCode, italic, linesOf, merged, isFormatted, run, strike, text, type Block, type Line, type Run } from './rich.ts'
import { codeLines } from './typing.ts'
import { addressIn } from './links.ts'

// What copied words become somewhere else, and what words from somewhere else become here. As in CopiedText.swift.

/** Keeps everything when it's pasted back into Hilltop. */
export const kind = 'application/x-hilltop-message'

export function plainOf(markdown: string): string {
  return linesOf(markdown).map(({ block: b, runs }) => {
    const words = runs.map(r => clean(r.text) + (r.link && opens(r.link) ? ` (${shown(r.link)})` : '')).join('')
    return b.kind === 'bullet' ? '  '.repeat(b.depth) + '- ' + words : b.kind === 'number' ? '  '.repeat(b.depth) + b.n + '. ' + words : b.kind === 'quote' ? '> ' + words : words
  }).join('\n')
}

const safe = (s: string) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;')
const said = (s: string) => inline(s).map(p => {
  let out = safe(clean(p.text)).replaceAll('\n', '<br>')
  if (p.code) out = `<code>${out}</code>`
  if (p.strike) out = `<s>${out}</s>`
  if (p.italic) out = `<em>${out}</em>`
  if (p.bold) out = `<strong>${out}</strong>`
  return p.link && opens(p.link) ? `<a href="${safe(p.link)}">${out}</a>` : out
}).join('')
function listed(items: Item[]): string {
  let out = ''
  const open: string[] = []
  for (const i of items) {
    const tag = i.marker === '•' ? 'ul' : 'ol'
    while (open.length > i.depth + 1 || open.length === i.depth + 1 && open.at(-1) !== tag) out += `</${open.pop()}>`
    while (open.length < i.depth + 1) { out += tag === 'ol' ? `<ol start="${i.marker.slice(0, -1)}">` : '<ul>'; open.push(tag) }
    out += `<li>${said(i.text)}</li>`
  }
  return out + open.reverse().map(t => `</${t}>`).join('')
}
export const htmlOf = (markdown: string) => '<meta charset="utf-8">' + blocks(markdown).map(b => {
  switch (b.kind) {
    case 'heading': return `<h3>${said(b.text)}</h3>`
    case 'paragraph': return `<p>${said(b.text)}</p>`
    case 'quote': return `<blockquote>${said(b.text)}</blockquote>`
    case 'code': return `<pre><code>${safe(b.code)}</code></pre>`
    case 'list': return listed(b.items)
    case 'table': return `<table><tr>${b.header.map(c => `<th>${said(c)}</th>`).join('')}</tr>${b.rows.map(r => `<tr>${r.map(c => `<td>${said(c)}</td>`).join('')}</tr>`).join('')}</table>`
  }
}).join('')

const apart = new Set('ADDRESS ARTICLE ASIDE BLOCKQUOTE DD DIV DL DT FIGURE FOOTER H1 H2 H3 H4 H5 H6 HEADER LI MAIN NAV OL P PRE SECTION TABLE TR UL'.split(' ')), silent = new Set('HEAD SCRIPT STYLE TEMPLATE TITLE NOSCRIPT'.split(' '))
/** From another app. Nothing when it has nothing to add to the words. What it holds is only read, never shown or run. */
export function fromHTML(html: string): Line[] | undefined {
  if (!html || html.length > 1_000_000) return
  const body = new DOMParser().parseFromString(html, 'text/html').body, out: Line[] = []
  let block: Block = text, runs: Run[] = [], any = false, fixed = true
  const end = (always = false) => {
    if (runs.some(r => /\S/.test(r.text)) || always) {
      if (runs[0]) runs[0] = { ...runs[0], text: runs[0].text.trimStart() }
      out.push({ block, runs: merged(block.kind === 'code' ? runs.map(r => run(r.text)) : runs) })
      if (block.kind !== 'code' && block.kind !== 'quote') block = text
    }
    runs = []
  }
  const walk = (node: Node, style: number, link: string | undefined, depth: number, isMono: boolean, pre: boolean) => {
    if (node.nodeType === 3) {
      let s = node.nodeValue!.replaceAll('\u00a0', ' ')
      if (!pre) { s = s.replace(/\s+/g, ' '); if (s.startsWith(' ') && (!runs.length || runs.at(-1)!.text.endsWith(' '))) s = s.slice(1) }
      if (/\S/.test(s)) { any = true; fixed &&= isMono }
      for (const [i, part] of s.split('\n').entries()) { if (i) end(true); if (part) runs.push(run(part, style, link)) }
      return
    }
    if (!(node instanceof Element) || silent.has(node.tagName)) return
    const tag = node.tagName, css = (node as HTMLElement).style, was = block
    if (tag === 'BR') { end(true); return }
    if (apart.has(tag)) end()
    if (tag === 'LI') block = node.parentElement?.tagName === 'OL' ? { kind: 'number', n: Math.max(1, ((node.parentElement as HTMLOListElement).start || 1) + [...node.parentElement.children].indexOf(node)), depth: Math.min(Math.max(depth - 1, 0), 4) } : { kind: 'bullet', depth: Math.min(Math.max(depth - 1, 0), 4) }
    if (tag === 'BLOCKQUOTE') block = { kind: 'quote' }
    if (tag === 'PRE') block = inCode
    const heavy = parseInt(css?.fontWeight || (css?.fontWeight === 'bold' ? '700' : '0')) || (css?.fontWeight === 'bold' ? 700 : 0), mono = /^(CODE|KBD|SAMP|TT|PRE)$/.test(tag) || /mono|menlo|consol|courier/i.test(css?.fontFamily ?? '')
    if (/^(B|STRONG|TH|H[1-6])$/.test(tag) && css?.fontWeight !== 'normal' || heavy >= 600) style |= bold
    if (/^(I|EM)$/.test(tag) || css?.fontStyle === 'italic') style |= italic
    if (/^(S|STRIKE|DEL)$/.test(tag) || css?.textDecoration?.includes('line-through')) style |= strike
    if (mono && tag !== 'PRE') style |= code
    if (tag === 'A') link = addressIn(node.getAttribute('href') ?? '') ?? link
    const keeps = pre || tag === 'PRE' || /^pre/.test(css?.whiteSpace ?? '')
    for (const n of node.childNodes) walk(n, style, link, depth + (tag === 'UL' || tag === 'OL' ? 1 : 0), isMono || mono, keeps)
    if (apart.has(tag)) { end(); if (tag === 'BLOCKQUOTE' || tag === 'PRE' || tag === 'LI') block = was.kind === 'bullet' || was.kind === 'number' ? text : was }
  }
  walk(body, 0, undefined, 0, false, false)
  end()
  while (out.length && !out.at(-1)!.runs.length) out.pop()
  if (!any || !out.length) return
  // Everything in a code font came from an editor or a terminal.
  if (fixed) return out.length > 1 ? codeLines(out.map(l => l.runs.map(r => r.text).join('')).join('\n')) : undefined
  return isFormatted(out) ? out : undefined
}
