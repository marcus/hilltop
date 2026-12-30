/** The square of a picture that shows in the circle. As `Crop` in the apps, in the picture's own pixels. */
export interface Crop { w: number; h: number; zoom: number; /** Its middle. */ x: number; y: number }
export const closest = 4

const within = (n: number, least: number, most: number) => Math.min(Math.max(n, least), most)
export const whole = (w: number, h: number): Crop => ({ w, h, zoom: 1, x: w / 2, y: h / 2 })
export const sideOf = (c: Crop) => Math.min(c.w, c.h) / c.zoom
/** The picture always fills the circle. */
const put = (c: Crop, x: number, y: number): Crop => { const half = sideOf(c) / 2; return { ...c, x: within(x, half, c.w - half), y: within(y, half, c.h - half) } }
/** By so much of the circle's width. */
export const moved = (c: Crop, x: number, y: number) => put(c, c.x - x * sideOf(c), c.y - y * sideOf(c))
export const zoomed = (c: Crop, to: number) => put({ ...c, zoom: within(to, 1, closest) }, c.x, c.y)
/** Where the square starts and how wide it is, as parts of the picture's width. */
export const squareOf = (c: Crop) => { const side = sideOf(c); return { x: (c.x - side / 2) / c.w, y: (c.y - side / 2) / c.w, side: side / c.w } }
