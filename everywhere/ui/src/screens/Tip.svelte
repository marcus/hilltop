<script lang="ts">
  /** What the pointer finds out by resting on something, the keyboard finds out by coming to it: where a link goes, who reacted, what a symbol does. */
  let tip = $state.raw<{ text: string; x: number; under: number; over: number }>()
  /** What the pointer is on, without its title meanwhile: the system's own tooltip would cover the menu that a button has just opened. */
  let held: { el: HTMLElement; text: string } | undefined
  let byKey = false, soon = 0
  /** After a moment, so that going past a row of buttons shows none, and what has just opened is in its place. */
  function show(el: HTMLElement, text: string, wait: number, y?: number) {
    go()
    soon = window.setTimeout(() => {
      if (!el.isConnected) return
      const lines = [...el.getClientRects()], r = lines.find(l => y !== undefined && y <= l.bottom) ?? lines[0] ?? el.getBoundingClientRect()
      tip = { text, x: r.left + r.width / 2, under: r.bottom + 6, over: r.top - 6 }
    }, wait)
  }
  function came(e: FocusEvent) {
    const el = e.target as HTMLElement, text = el.title || (held?.el === el ? held.text : '')
    go()
    if (byKey && text && el.matches(':focus-visible') && text !== el.textContent!.trim()) show(el, text, 400)
  }
  function over(e: PointerEvent) {
    const el = (e.target as Element).closest<HTMLElement>('[title]')
    if (el && el === held?.el) return
    left()
    if (!el?.title || e.pointerType !== 'mouse') return
    held = { el, text: el.title }
    el.title = ''
    show(el, held.text, 600, e.clientY)
  }
  function left() {
    if (!held) return
    held.el.title ||= held.text
    held = undefined
    go()
  }
  /** Inside the window, and above it where there's no room below. */
  const put = (el: HTMLElement) => {
    const { width, height } = el.getBoundingClientRect()
    el.style.left = Math.max(8, Math.min(tip!.x - width / 2, innerWidth - width - 8)) + 'px'
    el.style.top = (tip!.under + height <= innerHeight - 8 ? tip!.under : tip!.over - height) + 'px'
  }
  function go() { clearTimeout(soon); tip = undefined }
</script>

<svelte:window onfocusin={came} onfocusout={go} onkeydowncapture={() => { byKey = true; go() }} onpointerover={over} onpointerout={e => { if (!e.relatedTarget) left() }} onpointerdowncapture={() => { byKey = false; go() }} onwheel={go} onblur={go} />
{#if tip}{#key tip}<div class="floats" role="tooltip" {@attach put}>{tip.text}</div>{/key}{/if}

<style>
  div { position: fixed; z-index: 40; max-width: min(420px, calc(100% - 16px)); padding: 5px 10px; font-size: var(--t-second); white-space: pre-line; overflow-wrap: anywhere; border-radius: var(--item); pointer-events: none; }
</style>
