<script lang="ts">
  /** Something in the list of chats that waits for an answer: a line or two and two buttons. */
  let {
    tile, title, text, problem, yes, no, busy = false, onyes, onno,
  }: {
    tile: string; title: string; text: string; problem?: string
    yes: string; no: string; busy?: boolean
    onyes: () => void; onno: () => void
  } = $props()
</script>

<div class="ask">
  <span class="tile" aria-hidden="true">{tile}</span>
  <div class="body">
    <b class="title">{title}</b>
    <p class="text">{text}</p>
    {#if problem}<p class="problem" role="alert">{problem}</p>{/if}
    <div class="actions">
      <button type="button" class="yes" disabled={busy} onclick={onyes} aria-label="{yes}, {title}">{yes}</button>
      <button type="button" class="no" disabled={busy} onclick={onno} aria-label="{no}, {title}">{no}</button>
    </div>
  </div>
</div>

<style>
  .ask { display: flex; align-items: flex-start; gap: 10px; }
  .tile { flex: none; width: 40px; height: 40px; display: grid; place-items: center; border-radius: var(--row); background: var(--control); font-size: var(--t-title); font-weight: 600; color: var(--ink); letter-spacing: -0.02em; }
  .body { flex: 1; min-width: 0; display: grid; gap: 2px; text-align: left; }
  .title { font-size: var(--t-control); font-weight: 600; color: var(--ink); overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow-wrap: anywhere; }
  .text { font-size: var(--t-second); color: var(--secondary); line-height: 1.35; overflow-wrap: anywhere; }
  .problem { font-size: var(--t-second); color: var(--alert); line-height: 1.35; overflow-wrap: anywhere; }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; margin-top: 6px; }
  .yes { min-height: 28px; padding: 0 12px; border-radius: var(--pill); background: var(--control); font-size: var(--t-control); font-weight: 500; color: var(--ink); white-space: nowrap; }
  .yes:not(:disabled):hover { background: color-mix(in srgb, var(--control), var(--ink) 8%); }
  .no { min-height: 28px; padding: 0 8px; border-radius: var(--pill); font-size: var(--t-control); font-weight: 500; color: var(--secondary); white-space: nowrap; }
  .no:not(:disabled):hover { color: var(--ink); background: var(--hover); }
  button:disabled { opacity: 0.55; }
  :global(.phone) :is(.yes, .no) { min-height: 48px; padding: 0 20px; } :global(.phone) .actions { gap: 8px; } :global(.phone) .tile { width: 52px; height: 52px; }
</style>
