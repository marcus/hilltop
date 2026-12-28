<script lang="ts">
  import { aboutOf, symbolOf } from '../lib/files'
  import { files } from '../lib/files.svelte'
  import type { Attachment, Message } from '../lib/types'
  import Glyph from './Glyph.svelte'
  import { dragged } from './Picture.svelte'
  import Wait from './Wait.svelte'

  /** Any other file: a name and a size. Press it to open it. */
  let { file, message }: { file: Attachment; message: Message } = $props()
  const how = $derived(files.states.get(file.id)), done = $derived(files.saved.has(file.id))
  const gone = $derived(how?.kind === 'gone' ? how.why : file.gone ? `Ask ${message.from?.name ?? 'them'} to send it again.` : undefined), failed = $derived(how?.kind === 'failed' ? how.why : undefined)
  const going = $derived(message.pending && !message.failed), detail = $derived(gone ?? failed ?? (done ? 'Saved to Downloads' : aboutOf(file, message)))
  // A file is known by its ending, so a long name gives way in the middle.
  const cut = $derived(file.name.length > 12 ? file.name.length - 8 : file.name.length)
</script>

<div class={['row', { gone, done }]} data-file={file.id}>
  <button class="open" disabled={!!gone || message.local} onclick={() => files.open(file, message)} title={file.name} aria-label="{file.name}, {detail}" {...dragged(file, message)}>
    <Glyph name={symbolOf(file)} size={22} />
    <span class="about"><b><span class="line">{file.name.slice(0, cut)}</span><span>{file.name.slice(cut)}</span></b><small class={['line', { failed }]} title={gone ?? failed}>{detail}</small></span>
  </button>
  <!-- Its place is always there, so the name never moves. -->
  <span class="end">
    {#if how?.kind === 'loading'}<Wait done={how.done} />
    {:else if going}{#if files.sending.has(file.id)}<Wait done={files.sending.get(file.id)} />{/if}
    {:else if !gone && !message.local}<button class="save" aria-label={done ? 'Saved to Downloads' : 'Save to Downloads'} title={done ? 'Saved to Downloads' : 'Save to Downloads'} onclick={() => files.save(file, message)}><Glyph name={done ? 'check' : 'save'} size={16} /></button>{/if}
  </span>
</div>

<style>
  .row { position: relative; width: 320px; max-width: 100%; border-radius: var(--row); background: var(--code); }
  .open { width: 100%; min-height: 52px; display: flex; align-items: center; gap: 12px; padding: 6px 44px 6px 12px; border-radius: inherit; color: var(--accent); }
  .open :global(svg) { width: 24px; }
  .gone .open { color: var(--secondary); }
  .about { min-width: 0; display: grid; gap: 2px; } b { display: flex; min-width: 0; font-size: var(--t-control); font-weight: 500; line-height: 1.35; color: var(--ink); white-space: pre; }
  small { font-size: var(--t-second); line-height: 1.35; color: var(--secondary); } .failed { color: var(--alert); }
  .end { position: absolute; right: 8px; top: calc(50% - 14px); width: 28px; height: 28px; pointer-events: none; }
  .save { width: 28px; height: 28px; display: grid; place-items: center; color: var(--secondary); opacity: 0; pointer-events: auto; border-radius: var(--pill); }
  .save:hover { background: var(--control); color: var(--ink); }
  :global(.phone) .open { min-height: 60px; padding-right: 56px; } :global(.phone) .end { right: 4px; top: calc(50% - 24px); width: 48px; height: 48px; display: grid; place-items: center; } :global(.phone) .save { width: 48px; height: 48px; opacity: 1; }
  .row:hover .save, .save:focus-visible, .done .save { opacity: 1; }
</style>
