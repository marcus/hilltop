// Import from the app root. Android supplies CSS pixels, including the navigation
// bar in the keyboard height. Use max(var(--safe-bottom), var(--keyboard)).
// --text-scale is a multiplier (WebView zoom stays at 100%). Use
// prefers-color-scheme for colors. In a desktop browser add ?phone to try it.
interface Metrics {
  top: number
  right: number
  bottom: number
  left: number
  keyboard: number
  scale: number
}

export const android = typeof window !== 'undefined' && 'HilltopPhone' in window
export const phone = android || (typeof window !== 'undefined' &&
  (/Android|iPhone|iPad/.test(navigator.userAgent) || new URLSearchParams(location.search).has('phone')))

function metrics(m?: Metrics) {
  const style = document.documentElement.style
  for (const edge of ['top', 'right', 'bottom', 'left'] as const)
    style.setProperty('--safe-' + edge, m ? m[edge] + 'px' : 'env(safe-area-inset-' + edge + ', 0px)')
  const v = window.visualViewport
  const cover = v ? innerHeight - v.height - v.offsetTop : 0
  style.setProperty('--keyboard', (m?.keyboard ?? (cover > 120 ? cover : 0)) + 'px')
  style.setProperty('--text-scale', String(m?.scale ?? 1))
}

if (phone) {
  document.documentElement.classList.add('phone')
  metrics()
  if (android) window.addEventListener('hilltop-metrics', e => metrics((e as CustomEvent<Metrics>).detail))
  else window.visualViewport?.addEventListener('resize', () => metrics())
}

// Return true if the page consumed Back. Otherwise Android leaves the app.
export function onBack(handle: () => boolean) {
  if (!phone) return () => {}
  if (android) {
    const back = (e: Event) => { if (handle()) e.preventDefault() }
    window.addEventListener('hilltop-back', back)
    return () => window.removeEventListener('hilltop-back', back)
  }
  const stay = () => history.pushState({ phone: true }, '')
  if (!history.state?.phone) stay()
  const back = () => handle() ? stay() : history.back()
  window.addEventListener('popstate', back)
  return () => window.removeEventListener('popstate', back)
}
