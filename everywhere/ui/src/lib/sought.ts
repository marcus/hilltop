import { placeIn } from './found'

/**
 * The part of a message that these words are in, as it is on screen. First where they begin a word. A file is found by its name.
 * Who wrote it and what can be pressed are not what was said.
 */
export function soughtIn(row: HTMLElement, words: string, begins: boolean): { line: DOMRect; part: HTMLElement } | undefined {
  const walk = document.createTreeWalker(row.querySelector('.body') ?? row, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, n =>
    n instanceof HTMLElement && (n.tagName === 'HEADER' || n.tagName === 'BUTTON' && !n.closest('[data-file]')) ? NodeFilter.FILTER_REJECT : n instanceof Text ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP)
  const pieces: { node: Text; at: number; part: HTMLElement }[] = []
  let text = ''
  while (walk.nextNode()) {
    const node = walk.currentNode as Text
    let part = node.parentElement!
    while (part !== row && getComputedStyle(part).display.startsWith('inline')) part = part.parentElement!
    // Words go on from one piece to the next, and end where a paragraph, an item or a cell does.
    if (pieces.length && pieces.at(-1)!.part !== part) text += '\n'
    pieces.push({ node, at: text.length, part }); text += node.data
  }
  const at = placeIn(text, words, begins)
  if (!at) return
  const holding = (i: number) => pieces.findLast(p => p.at <= i)!, from = holding(at[0]), to = holding(at[1] - 1), range = document.createRange()
  range.setStart(from.node, at[0] - from.at); range.setEnd(to.node, Math.min(at[1] - to.at, to.node.length))
  return { line: range.getClientRects()[0] ?? from.part.getBoundingClientRect(), part: from.part }
}
