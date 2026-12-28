import type { LinkPreview } from './types'

/** Words with something in them that could have a preview. */
export const linked = (words: string) => /:\/\/|www\./i.test(words)
/** The words still have its link, which may be written without its beginning. */
export const isIn = (url: string, words: string) => words.includes(url) || url.startsWith('https://www.') && words.includes(url.slice(8))
export const plays = (p: LinkPreview) => !!(p.player || p.video)
export const spoken = (p: LinkPreview) => [plays(p) ? 'Video' : 'Link', p.title, p.host].filter(Boolean).join(', ')
/** How wide the picture is for its height. The same while a video plays, so nothing moves. */
export const shape = (p: LinkPreview) => p.picture ? Math.min(Math.max(p.picture.width / p.picture.height, 1), 2.5) : 16 / 9
/** A small picture stays small, beside the words. */
export const isBeside = (p: LinkPreview) => !plays(p) && !!p.picture && p.picture.width < 400
