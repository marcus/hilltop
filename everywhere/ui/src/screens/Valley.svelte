<script lang="ts">
  import skyDay from '../from-apps/sky-day.webp'
  import skyNight from '../from-apps/sky-night.webp'
  import day from '../from-apps/valley-day.webp'
  import night from '../from-apps/valley-night.webp'
  import { store } from '../lib/store.svelte'

  // The welcome painting. On Omarchy it is printed in the theme's own colors, from its background to its accent.
  const themed = $derived(store.look.colors), dark = $derived(store.dark)
  let printed = $state('')

  const rgb = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16)) as [number, number, number]
  $effect(() => {
    const colors = themed, isDark = dark
    if (!colors) { printed = ''; return }
    let wanted = true
    const picture = new Image()
    picture.src = isDark ? night : day
    void picture.decode().then(() => {
      if (!wanted) return
      const canvas = document.createElement('canvas'), w = canvas.width = picture.naturalWidth, h = canvas.height = picture.naturalHeight
      const ctx = canvas.getContext('2d', { willReadFrequently: true })!
      ctx.drawImage(picture, 0, 0)
      const data = ctx.getImageData(0, 0, w, h), px = data.data
      // The sky is the page itself, so the painting begins nowhere. What is on the ground moves away from it, toward the accent and then the ink.
      const page = rgb(colors.page!), accent = rgb(colors.accent!), ink = rgb(colors.ink!)
      const light = (i: number) => 0.3 * px[i]! + 0.59 * px[i + 1]! + 0.11 * px[i + 2]!
      let sky = 0
      for (let x = 0; x < w; x += 8) sky += light((Math.floor(h * 0.04) * w + x) * 4)
      sky /= Math.ceil(w / 8)
      const table = new Uint8ClampedArray(256 * 3)
      for (let l = 0; l < 256; l++) {
        const far = Math.min(1, Math.max(0, isDark ? (l - sky) / (235 - sky) : (sky - l) / (sky - 20)))
        for (let k = 0; k < 3; k++) {
          const a = page[k]!, b = page[k]! + (accent[k]! - page[k]!) * 0.72, c = b + (ink[k]! - b) * 0.55
          table[l * 3 + k] = far < 0.6 ? a + (b - a) * (far / 0.6) : b + (c - b) * ((far - 0.6) / 0.4)
        }
      }
      for (let i = 0; i < px.length; i += 4) { const l = Math.round(light(i)) * 3; px[i] = table[l]!; px[i + 1] = table[l + 1]!; px[i + 2] = table[l + 2]! }
      ctx.putImageData(data, 0, 0)
      canvas.toBlob(b => { if (b && wanted) { if (printed) URL.revokeObjectURL(printed); printed = URL.createObjectURL(b) } }, 'image/webp', 0.9)
    })
    return () => { wanted = false }
  })
</script>

<div class={['valley', { themed, dark }]} aria-hidden="true">
  {#if !themed}<img class="sky" src={dark ? skyNight : skyDay} alt="" />{/if}
  {#if !themed || printed}<img class="hills" src={printed || (dark ? night : day)} alt="" />{/if}
</div>

<style>
  .valley { position: absolute; inset: 0; overflow: hidden; background: #ffe5be; }
  .dark { background: #091636; } .themed { background: var(--page); }
  /* The sky ends where the hills have faded in over it, so neither has an edge. */
  .valley { --hills: max(38%, min(62%, 46vw)); }
  .sky { position: absolute; top: 0; left: 0; width: 100%; height: calc(100% - var(--hills) * 0.78); object-fit: cover; }
  .dark .sky { opacity: 0.72; }
  .hills { position: absolute; bottom: 0; left: 0; width: 100%; height: var(--hills); object-fit: cover; mask-image: linear-gradient(transparent, #000 22%); }
</style>
