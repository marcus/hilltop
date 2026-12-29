<script lang="ts">
  import { isPicture } from '../lib/files'
  import { openLink } from '../lib/hilltop'
  import { said } from '../lib/markdown'
  import type { Announcement, Message } from '../lib/types'
  import Blocks from './Blocks.svelte'
  import Picture from './Picture.svelte'
  import Words from './Words.svelte'

  /** News on a card, in place of the words that say the same: a picture from edge to edge, a headline, a few words and a button. */
  let { message, news, thread, names, opening }: { message: Message; news: Announcement; thread?: string; names: string[]; opening: () => void } = $props()
  const picture = $derived(message.files?.find(f => f.id === news.picture && isPicture(f) && !f.gone))
</script>

<section class="news" aria-label="Announcement, {said(news.title)}">
  {#if picture}<div class="top" style:aspect-ratio={Math.min(3, Math.max(4 / 3, picture.width! / picture.height!))}><Picture file={picture} {message} {thread} /></div>{/if}
  <div class="all">
    <h3><Words text={news.title} {names} /></h3>
    {#if news.body}<div class="body"><Blocks id={message.id} text={news.body} {names} {opening} /></div>{/if}
    {#if news.button}
      {const b = $derived(news.button)}
      <div class="go"><button class="act first" title={b.url} aria-label="{b.text}, opens {b.host}" onclick={() => void openLink(b.url)}>{b.text}</button><small class="line" title={b.url} aria-hidden="true"><bdi>{b.host}</bdi></small></div>
    {/if}
  </div>
</section>

<style>
  .news { container: news / inline-size; width: 100%; max-width: 46em; margin: 2px 0 6px; border-radius: var(--row); background: var(--code); }
  .top :global(button) { border-radius: var(--row) var(--row) 0 0; }
  .all { padding: 16px; display: grid; grid-template-columns: minmax(0, 1fr); gap: 8px; }
  h3 { font-size: calc(18px * var(--text)); font-weight: 600; line-height: 1.3; }
  .body { display: grid; grid-template-columns: minmax(0, 1fr); gap: 7px; --code: var(--page); }
  .go { margin-top: 4px; display: flex; align-items: center; gap: 12px; } .act { min-height: 32px; padding: 5px 16px; font-size: var(--t-control); overflow-wrap: anywhere; }
  /* The end of a long name says where a link goes, so the beginning is what's left out. */
  small { font-size: var(--t-second); color: var(--secondary); direction: rtl; text-align: left; }
  @container news not (min-width: 28em) { .go { flex-direction: column; align-items: flex-start; gap: 6px; } .act, small { max-width: 100%; } }
  :global(.phone) { h3 { font-size: calc(20px * var(--text)); } .act { min-height: 48px; padding: 8px 20px; } }
</style>
