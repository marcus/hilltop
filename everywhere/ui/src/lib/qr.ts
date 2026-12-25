// A QR code for up to 213 bytes, at the middle level M that the Mac uses. ISO/IEC 18004, versions 1 to 10.

/** For each version: bytes in all, bytes of error correction in a block, blocks, and where the small squares are. */
const versions: [all: number, check: number, blocks: number, marks: number[]][] = [
  [26, 10, 1, []], [44, 16, 1, [6, 18]], [70, 26, 1, [6, 22]], [100, 18, 2, [6, 26]], [134, 24, 2, [6, 30]],
  [172, 16, 4, [6, 34]], [196, 18, 4, [6, 22, 38]], [242, 22, 4, [6, 24, 42]], [292, 22, 5, [6, 26, 46]], [346, 26, 5, [6, 28, 50]],
]

/** Multiplies in the field of 256 elements. */
function times(a: number, b: number): number {
  let out = 0
  for (let i = 7; i >= 0; i--) out = (out << 1) ^ ((out >> 7) * 0x11d) ^ (((b >> i) & 1) * a)
  return out
}
function divisor(degree: number): number[] {
  const out = Array<number>(degree).fill(0)
  out[degree - 1] = 1
  for (let i = 0, root = 1; i < degree; i++, root = times(root, 2)) for (let j = 0; j < degree; j++) out[j] = times(out[j]!, root) ^ (out[j + 1] ?? 0)
  return out
}
function checkOf(data: number[], by: number[]): number[] {
  const out = by.map(() => 0)
  for (const b of data) { const lead = b ^ out.shift()!; out.push(0); by.forEach((d, i) => (out[i] = out[i]! ^ times(d, lead))) }
  return out
}
const remainder = (value: number, by: number, bits: number) => { let r = value; for (let i = 0; i < bits; i++) r = (r << 1) ^ ((r >> (bits - 1)) * by); return (value << bits) | r }

const masks: ((x: number, y: number) => boolean)[] = [
  (x, y) => (x + y) % 2 === 0, (_, y) => y % 2 === 0, x => x % 3 === 0, (x, y) => (x + y) % 3 === 0,
  (x, y) => (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0, (x, y) => (x * y) % 2 + (x * y) % 3 === 0,
  (x, y) => ((x * y) % 2 + (x * y) % 3) % 2 === 0, (x, y) => ((x + y) % 2 + (x * y) % 3) % 2 === 0,
]

/** The squares by row, true for dark. Nothing if the text is too long. */
export function qr(text: string): boolean[][] | undefined {
  const bytes = [...new TextEncoder().encode(text)]
  const v = versions.findIndex(([all, check, blocks], i) => 4 + (i < 9 ? 8 : 16) + bytes.length * 8 <= (all - check * blocks) * 8)
  if (v < 0) return
  const [all, check, blocks, marks] = versions[v]!, version = v + 1, size = version * 4 + 17, room = all - check * blocks

  // The words: how they are written, how many, the bytes, an end, and then filling.
  let bits = '0100' + bytes.length.toString(2).padStart(v < 9 ? 8 : 16, '0') + bytes.map(b => b.toString(2).padStart(8, '0')).join('')
  bits += '0'.repeat(Math.min(4, room * 8 - bits.length)); bits += '0'.repeat(-bits.length & 7)
  const data = bits.match(/.{8}/g)!.map(b => parseInt(b, 2))
  for (let fill = 0xec; data.length < room; fill ^= 0xec ^ 0x11) data.push(fill)

  // In blocks, a byte from each in turn. The later ones can be a byte longer.
  const short = Math.floor(room / blocks), longer = blocks - room % blocks, by = divisor(check)
  const parts = Array.from({ length: blocks }, (_, i) => { const at = i * short + Math.max(0, i - longer); return data.slice(at, at + short + (i >= longer ? 1 : 0)) })
  const checks = parts.map(p => checkOf(p, by)), stream: number[] = []
  for (let i = 0; i <= short; i++) for (const p of parts) if (i < p.length) stream.push(p[i]!)
  for (let i = 0; i < check; i++) for (const c of checks) stream.push(c[i]!)

  // Undefined squares are free for the bytes.
  const grid: (boolean | undefined)[][] = Array.from({ length: size }, () => Array<boolean | undefined>(size).fill(undefined))
  const put = (x: number, y: number, dark: boolean) => { if (x >= 0 && y >= 0 && x < size && y < size) grid[y]![x] = dark }
  for (let i = 0; i < size; i++) { put(6, i, i % 2 === 0); put(i, 6, i % 2 === 0) }
  for (const [cx, cy] of [[3, 3], [size - 4, 3], [3, size - 4]] as const)
    for (let dy = -4; dy <= 4; dy++) for (let dx = -4; dx <= 4; dx++) { const far = Math.max(Math.abs(dx), Math.abs(dy)); put(cx + dx, cy + dy, far !== 2 && far !== 4) }
  marks.forEach((cx, i) => marks.forEach((cy, j) => {
    const last = marks.length - 1
    if (i === 0 && j === 0 || i === 0 && j === last || i === last && j === 0) return
    for (let dy = -2; dy <= 2; dy++) for (let dx = -2; dx <= 2; dx++) put(cx + dx, cy + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
  }))
  if (version >= 7) {
    const told = remainder(version, 0x1f25, 12)
    for (let i = 0; i < 18; i++) { const dark = ((told >> i) & 1) === 1, a = size - 11 + i % 3, b = Math.floor(i / 3); put(a, b, dark); put(b, a, dark) }
  }
  const format = (mask: number) => {
    const told = remainder(mask, 0x537, 10) ^ 0x5412, bit = (i: number) => ((told >> i) & 1) === 1
    for (let i = 0; i < 6; i++) put(8, i, bit(i))
    put(8, 7, bit(6)); put(8, 8, bit(7)); put(7, 8, bit(8))
    for (let i = 9; i < 15; i++) put(14 - i, 8, bit(i))
    for (let i = 0; i < 8; i++) put(size - 1 - i, 8, bit(i))
    for (let i = 8; i < 15; i++) put(8, size - 15 + i, bit(i))
    put(8, size - 8, true)
  }
  format(0)

  // Up and down in pairs of columns, from the right.
  const free: [number, number][] = []
  for (let right = size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5
    for (let i = 0; i < size; i++) for (const x of [right, right - 1]) {
      const y = ((right + 1) & 2) === 0 ? size - 1 - i : i
      if (grid[y]![x] === undefined) free.push([x, y])
    }
  }
  const dark = free.map((_, i) => (((stream[i >> 3] ?? 0) >> (7 - (i & 7))) & 1) === 1)

  let best: boolean[][] = [], least = Infinity
  masks.forEach((flips, mask) => {
    format(mask)
    free.forEach(([x, y], i) => put(x, y, dark[i] !== flips(x, y)))
    const cost = costOf(grid as boolean[][])
    if (cost < least) { least = cost; best = grid.map(row => [...row] as boolean[]) }
  })
  return best
}

/** How hard it is to read: long runs, blocks, what looks like a corner, and too much of one color. */
function costOf(grid: boolean[][]): number {
  const size = grid.length, lines = [...grid, ...grid.map((_, x) => grid.map(row => row[x]!))].map(l => l.map(d => d ? '1' : '0').join(''))
  let cost = 0, dark = 0
  for (const l of lines) {
    for (const run of l.match(/0{5,}|1{5,}/g) ?? []) cost += run.length - 2
    const wide = '0000' + l + '0000'
    for (let i = 0; i + 11 <= wide.length; i++) { const at = wide.slice(i, i + 11); if (at === '10111010000' || at === '00001011101') cost += 40 }
  }
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
    if (grid[y]![x]) dark++
    if (x && y && grid[y]![x] === grid[y]![x - 1] && grid[y]![x] === grid[y - 1]![x] && grid[y]![x] === grid[y - 1]![x - 1]) cost += 3
  }
  return cost + Math.floor(Math.abs(dark * 20 - size * size * 10) / (size * size)) * 10
}
