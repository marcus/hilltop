<script lang="ts" generics="T extends string">
  // One of a few, all in view. The arrow keys move between them.
  let { label, value, choices, choose }: { label: string; value: T; choices: [T, string][]; choose: (value: T) => void } = $props()
  function key(e: KeyboardEvent & { currentTarget: HTMLElement }) {
    const by = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0, to = choices[choices.findIndex(([v]) => v === value) + by]
    if (!by || !to) return
    e.preventDefault(); choose(to[0]);
    (e.currentTarget.children[choices.indexOf(to)] as HTMLElement).focus()
  }
</script>

<div role="radiogroup" tabindex="-1" aria-label={label} onkeydown={key}>
  {#each choices as [v, name]}<button type="button" role="radio" aria-checked={v === value} tabindex={v === value ? 0 : -1} class={{ on: v === value }} onclick={() => choose(v)}>{name}</button>{/each}
</div>

<style>
  div { display: flex; padding: 2px; border-radius: var(--pill); background: var(--control); }
  button { flex: 1; min-height: 28px; padding: 2px 8px; text-align: center; border-radius: var(--pill); color: var(--ink); }
  .on { font-weight: 600; background: var(--selection); color: var(--selection-ink); }
  :global(.phone) button { min-height: 44px; }
</style>
