import { areaOf, numbersOf, overlap, partsOf, reachOf, useFonts, type Markup, type Part, type Rect, type Size } from './marks.ts'

// How letters look here, and marks as pixels: for the file that is sent, and for the small picture in the message box.

const across = 100
let family = '', brush: CanvasRenderingContext2D | undefined, ruler: HTMLElement | undefined
const weight = (round: boolean) => round ? 700 : 600, faces = (round: boolean) => (round ? 'ui-rounded, ' : '') + family
export const fontOf = (size: number, round: boolean) => `${weight(round)} ${size}px ${faces(round)}`

/** The system's own letters, measured large, so that a label has the same shape at every size. */
export function readyToWrite() {
  if (family) return
  family = getComputedStyle(document.body).fontFamily
  brush = document.createElement('canvas').getContext('2d')!
  const wide = (words: string, round: boolean) => { brush!.font = fontOf(across, round); return brush!.measureText(words) }
  const line = wide('0', false), up = line.fontBoundingBoxAscent / across, down = line.fontBoundingBoxDescent / across, tall = wide('0', true).actualBoundingBoxAscent / across
  useFonts({ up, down, tall, width: (words, round) => wide(words, round).width / across, broken: (words, room) => words.split('\n').flatMap(part => wide(part, false).width <= room * across ? [part] : brokenIn(part, room)) })
}
/** Asks the page where it breaks the line, because the field where it's typed is part of the page too. */
function brokenIn(words: string, room: number): string[] {
  if (!ruler) {
    ruler = document.createElement('div')
    ruler.style.cssText = 'position:fixed;top:0;left:0;visibility:hidden;pointer-events:none;white-space:pre-wrap;overflow-wrap:anywhere'
    document.body.append(ruler)
  }
  ruler.style.font = fontOf(across, false); ruler.style.width = room * across + 'px'; ruler.textContent = words
  const text = ruler.firstChild!, r = document.createRange(), out: string[] = []
  let start = 0, line = -Infinity
  for (let i = 0; i < words.length; i++) {
    if (/[\udc00-\udfff]/.test(words[i]!)) continue
    r.setStart(text, i); r.setEnd(text, i + 1)
    const at = r.getClientRects()[0]
    if (!at?.width) continue
    if (at.top > line + across / 2 && line > -Infinity) { out.push(words.slice(start, i)); start = i }
    if (at.top > line) line = at.top
  }
  ruler.textContent = ''
  return [...out, words.slice(start)]
}

function draw(c: CanvasRenderingContext2D, parts: { part: Part; path: Path2D }[]) {
  c.lineCap = c.lineJoin = 'round'
  for (const { part, path } of parts) {
    c.fillStyle = c.strokeStyle = part.color
    if (part.words) {
      const { text, at, size, round } = part.words, k = size / across
      c.save(); c.translate(...at); c.scale(k, k); c.font = fontOf(across, round); c.fillText(text, 0, 0); c.restore()
      continue
    }
    if (part.filled) c.fill(path)
    if (part.line) { c.lineWidth = part.line; c.stroke(path) }
  }
}
const inked = (m: Markup, first: number) => { const numbers = numbersOf(m.marks); return m.marks.map(m => ({ m, reach: reachOf(m), parts: partsOf(m, first + Math.max(numbers.indexOf(m.id), 0)).map(part => ({ part, path: new Path2D(part.d) })) })) }

/** A part of the marks on nothing, at the picture's own size, as a PNG. */
export interface Piece { x: number; y: number; png: string }
/** The marks, cut into pieces that each take a moment to make, so that nothing stops for a large photo. */
export async function piecesOf(m: Markup, first: number, size: Size): Promise<Piece[]> {
  readyToWrite()
  const side = 1024, all = inked(m, first), area = overlap(areaOf(m, size), { x: 0, y: 0, ...size }), out: Piece[] = [], c = document.createElement('canvas').getContext('2d')!
  const meets = (a: Rect, b: Rect) => { const o = overlap(a, b); return o.w > 0 && o.h > 0 }
  for (let y = Math.floor(area.y); y < area.y + area.h; y += side) for (let x = Math.floor(area.x); x < area.x + area.w; x += side) {
    const here = { x, y, w: Math.min(side, Math.ceil(area.x + area.w) - x), h: Math.min(side, Math.ceil(area.y + area.h) - y) }, on = all.filter(o => meets(o.reach, here))
    if (!on.length) continue
    c.canvas.width = here.w; c.canvas.height = here.h
    c.translate(-x, -y)
    for (const o of on) draw(c, o.parts)
    out.push({ x, y, png: await bytes(c.canvas) })
  }
  return out
}
export const bytes = (canvas: HTMLCanvasElement) => new Promise<string>((done, fail) => canvas.toBlob(blob => {
  if (!blob) { fail(new Error('no drawing')); return }
  const read = new FileReader()
  read.onload = () => done((read.result as string).split(',')[1]!); read.onerror = () => fail(read.error)
  read.readAsDataURL(blob)
}, 'image/png'))

/** What shows now, small. Drawn as the file that is sent. */
export async function stillOf(picture: HTMLImageElement, m: Markup, first: number, size: Size, most: number): Promise<string | undefined> {
  const area = areaOf(m, size), k = Math.min(1, most / Math.max(area.w, area.h)), c = document.createElement('canvas').getContext('2d')!
  c.canvas.width = Math.max(Math.round(area.w * k), 1); c.canvas.height = Math.max(Math.round(area.h * k), 1)
  c.scale(k, k); c.translate(-area.x, -area.y); c.imageSmoothingQuality = 'high'
  c.drawImage(picture, 0, 0, size.w, size.h)
  for (const o of inked(m, first)) draw(c, o.parts)
  const blob = await new Promise<Blob | null>(done => c.canvas.toBlob(done, 'image/png'))
  return blob ? URL.createObjectURL(blob) : undefined
}
