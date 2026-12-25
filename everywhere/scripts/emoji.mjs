// Writes ui/src/lib/emoji.json: every emoji with its name and other words for it, from Unicode's own lists.
// Run it again for a newer Unicode: node scripts/emoji.mjs
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { writeFileSync } from 'node:fs'

const version = '18.0.0', sha512 = 'TPPRRYv2zPd0jKI+pTpMquwWNZXYAsC3IVsCMeg2X8y8fEzKwOks4/5bz0YavF5r6d71aGPpb6oDnUEwSLLMoA=='
// What fonts have by now. A newer one would be an empty box for some.
const newest = 16
const names = ['Smileys', 'People', , 'Animals and Nature', 'Food and Drink', 'Travel and Places', 'Activities', 'Objects', 'Symbols', 'Flags']

const packed = Buffer.from(await (await fetch(`https://registry.npmjs.org/emojibase-data/-/emojibase-data-${version}.tgz`)).arrayBuffer())
if (createHash('sha512').update(packed).digest('base64') !== sha512) throw new Error('That is not the package this was written for.')
const all = JSON.parse(execFileSync('tar', ['-xzOf', '-', 'package/en/data.json'], { input: packed, maxBuffer: 1e8 }))

// The same rule as in emoji.ts, checked here for each one that has colors of skin.
const toned = (s, tone) => s.replace(/(\p{Emoji_Modifier_Base})\ufe0f?/gu, '$1' + String.fromCodePoint(0x1f3fa + tone))
const bare = s => s.replaceAll('\ufe0f', ''), odd = []
const groups = names.map((name, group) => ({ name, list: all.filter(e => e.group === group && e.version <= newest).sort((a, b) => a.order - b.order).map(e => {
  const skins = (e.skins ?? []).filter(s => typeof s.tone === 'number' || new Set(s.tone).size === 1)
  const fits = skins.length >= 5 && skins.every(s => bare(toned(e.emoji, [s.tone].flat()[0])) === bare(s.emoji))
  if (skins.length && !fits) odd.push(e.emoji)
  const words = (e.tags ?? []).filter(t => !e.label.toLowerCase().includes(t.toLowerCase()))
  return [e.emoji, e.label, words.join(' '), ...(fits ? [1] : [])]
}) })).filter(Boolean)
writeFileSync(new URL('../ui/src/lib/emoji.json', import.meta.url), '[\n' + groups.map(g => `{"name":${JSON.stringify(g.name)},"list":[\n${g.list.map(e => JSON.stringify(e)).join(',\n')}\n]}`).join(',\n') + '\n]\n')
console.log(groups.map(g => `${g.name} ${g.list.length}`).join(', '), odd.length ? '\nWithout colors of skin: ' + odd.join(' ') : '')
