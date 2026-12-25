<script lang="ts">
  import { atLogin, openAtLogin, problemOf } from '../lib/hilltop'
  import { store } from '../lib/store.svelte'
  import { you } from '../lib/you.svelte'
  import Appearances from './Appearances.svelte'
  import Me from './Me.svelte'

  let login = $state<boolean | null>(null), problem = $state('')
  void atLogin().then(on => (login = on), () => {})
  async function turn(on: boolean) {
    problem = ''
    try { await openAtLogin(on); login = on } catch (e) { problem = problemOf(e).message }
  }
</script>

<Me />
<Appearances />
<!-- The Mac has these in its menus. -->
<div class="row"><span>Text Size</span><span class="value">{Math.round(1.1 ** store.step * 100)}%</span><button class="act" onclick={() => store.resize(-1)} aria-label="Make Text Smaller" title="Make Text Smaller">−</button><button class="act" onclick={() => store.resize(1)} aria-label="Make Text Bigger" title="Make Text Bigger">+</button></div>
<div class="row"><span>Keyboard Shortcuts</span><button class="act" onclick={() => { you.close(); store.helping = true }}>Show</button></div>
<!-- Not everyone's desktop has a place to choose this. It opens in the bar, where it hears about new messages. -->
{#if login !== null}
  <div class="row"><span>Open at Login</span><span class="value">{login ? 'On' : 'Off'}</span><button class="act" onclick={() => turn(!login)}>{login ? 'Turn Off' : 'Turn On'}</button></div>
  {#if problem}<p class="wrong" role="alert">{problem}</p>{/if}
{/if}

<style>
  :global(.all) + .row { margin-top: 20px; }
</style>
