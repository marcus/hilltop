<script lang="ts">
  // One pen for every symbol: 24 square, 2 wide, round ends.
  const paths = {
    search: 'M10.5 17a6.5 6.5 0 1 0 0-13 6.5 6.5 0 0 0 0 13ZM15.5 15.5 20 20',
    plus: 'M12 5v14M5 12h14',
    send: 'M12 19V5M6 11l6-6 6 6',
    down: 'M12 5v14M6 13l6 6 6-6',
    back: 'M14.5 5.5 8 12l6.5 6.5',
    close: 'M6 6l12 12M18 6 6 18',
    copy: 'M9 9.5A1.5 1.5 0 0 1 10.500 8h8A1.500 1.500 0 0 1 20 9.500v9a1.500 1.500 0 0 1-1.500 1.500h-8A1.500 1.500 0 0 1 9 18.500ZM15.500 4.500A1.500 1.500 0 0 0 14 4H5.500A1.500 1.500 0 0 0 4 5.500V14a1.500 1.500 0 0 0 .5 1',
    check: 'M5 12.500l4.500 4.500L19 7.500',
    reply: 'M9 7 4 12l5 5M4.500 12H14a6 6 0 0 1 6 6v.5',
    file: 'M13.500 3.500H7A1.500 1.500 0 0 0 5.500 5v14A1.500 1.500 0 0 0 7 20.500h10a1.500 1.500 0 0 0 1.500-1.500V8.500ZM13.500 3.500v5h5',
    pin: 'M9 4h6M10 4v6l-3 4h10l-3-4V4M12 14v6',
    offline: 'M3 3l18 18M8.500 15.500a5 5 0 0 1 5-1.200M5 12a10 10 0 0 1 4-2.500M2 8.500A15 15 0 0 1 6 6M11 5a15 15 0 0 1 11 3.500M16 10.500a10 10 0 0 1 3 1.500M12 19.500v.01',
  }
  let { name, size = 18 }: { name: keyof typeof paths; size?: number } = $props()
</script>

<svg viewBox="0 0 24 24" width={size} height={size} fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d={paths[name]} /></svg>

<style>svg { flex: none; display: block; }</style>
