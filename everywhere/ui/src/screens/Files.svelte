<script lang="ts">
  import { isPicture, rowsOf } from '../lib/files'
  import type { Attachment, Message } from '../lib/types'
  import FileRow from './FileRow.svelte'
  import Picture from './Picture.svelte'
  import { gap, ratioOf, single, tallestRow, widest } from '../lib/files'

  /** Pictures and files of a message, under its words or among them. `words` say what is on a picture. */
  let { message, files, thread, words }: { message: Message; files: Attachment[]; thread?: string; words?: (file: Attachment) => string | undefined } = $props()
  const pictures = $derived(files.filter(f => isPicture(f) && !f.gone)), rest = $derived(files.filter(f => !isPicture(f) || f.gone))
  // Rows above each other end at the same place. One row is as wide as it needs to be.
  const rows = $derived(rowsOf(pictures).map(row => {
    const sum = row.reduce((n, f) => n + ratioOf(f), 0), between = gap * (row.length - 1), height = `min(${tallestRow}px, round(down, (100cqw - ${between}px) / ${sum}, 1px))`
    return { row, height, width: pictures.length > 3 ? '100%' : `min(100%, calc(${height} * ${sum} + ${between}px))` }
  }))
</script>

<!-- By their order and not by what they are. What you sent is another file once it has gone, and it's the same picture in the same place. -->
{#if pictures.length === 1}
  {const f = $derived(pictures[0]!), size = $derived(single(f))}
  <div class="one" style:width="{size.width}px" style:aspect-ratio="{size.width} / {size.height}"><Picture file={f} {message} {thread} words={words?.(f)} /></div>
{:else if pictures.length}
  <div class="mosaic" style:max-width="{widest}px">
    {#each rows as { row, height, width }, r (r)}
      <div class="row" style:height={height} style:width={width}>{#each row as f, i (i)}<div style:flex="{ratioOf(f)} 1 0"><Picture file={f} {message} {thread} words={words?.(f)} /></div>{/each}</div>
    {/each}
  </div>
{/if}
{#each rest as f, i (i)}<FileRow file={f} {message} />{/each}

<style>
  .one { max-width: 100%; }
  .mosaic { container-type: inline-size; display: grid; gap: 4px; }
  .row { display: flex; gap: 4px; } .row > div { min-width: 0; }
</style>
