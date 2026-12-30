<script lang="ts">
  import { tick } from 'svelte'
  import { myAgentDetail, myAgentId, myAgentPlace } from '../lib/groups'
  import { picture, pick } from '../lib/icons'
  import { store } from '../lib/store.svelte'
  import type { MyAgent } from '../lib/types'
  import Glyph from './Glyph.svelte'

  /** Your own agents, one press each to bring one into a chat. A new one needs the prompt. */
  let { chat, agents, brought, onbrought }: {
    chat: string; agents: MyAgent[]; brought: Set<string>; onbrought: (id: string) => void
  } = $props()

  let working = $state<string>(), box = $state<HTMLElement>()
  const rows = 4

  async function bring(agent: MyAgent) {
    const id = myAgentId(agent)
    if (brought.has(id) || working) return
    working = id
    if (await store.bringAgent(agent, chat)) onbrought(id)
    working = undefined
    await tick()
    if (!document.activeElement || document.activeElement === document.body) box?.closest<HTMLElement>('[role="dialog"]')?.focus({ preventScroll: true })
  }
</script>

<div class={['agents', { scroll: agents.length > rows }]} bind:this={box} style:--max="{(rows + 0.5) * 44}px">
  {#each agents as agent (myAgentId(agent))}
    {const id = $derived(myAgentId(agent))}
    {const here = $derived(brought.has(id))}
    {const detail = $derived(here ? myAgentPlace(agent) : myAgentDetail(agent))}
    <button type="button" class="agent" disabled={here || !!working} onclick={() => void bring(agent)}
      aria-label={['Bring ' + agent.name, detail].filter(Boolean).join(', ')} aria-pressed={here}>
      <img src={picture(agent.icon || pick('agent', id, []), 'agent', agent.picture, store.dark)} alt="" />
      <span class="info">
        <b class="line">{agent.name}</b>
        {#if detail}<span class="detail">{detail}</span>{/if}
      </span>
      {#if here}<span class="done"><Glyph name="check" size={14} /></span>{/if}
    </button>
  {/each}
</div>

<style>
  .agents { display: grid; margin: 0 -8px; }
  .scroll { max-height: var(--max); overflow-y: auto; }
  .agent { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 6px 8px; border-radius: var(--item); text-align: left; }
  .agent:not(:disabled):hover { background: var(--hover); }
  img { width: 28px; height: 28px; flex: none; }
  .info { flex: 1; min-width: 0; display: grid; gap: 1px; }
  b { font-weight: 500; color: var(--ink); }
  .detail { font-size: var(--t-second); color: var(--secondary); overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; }
  .done { flex: none; color: var(--accent); display: grid; place-items: center; }
  :global(.phone) .agent { min-height: 56px; gap: 14px; } :global(.phone) img { width: 40px; height: 40px; } :global(.phone) .scroll { max-height: none; }
</style>
