import { svelte } from '@sveltejs/vite-plugin-svelte'
import { defineConfig } from 'vite'

// The app serves its own runtime at /wails, so that isn't bundled.
export default defineConfig({
  plugins: [svelte()],
  build: { target: 'safari17', assetsInlineLimit: 0, modulePreload: false, rollupOptions: { external: ['/wails/runtime.js'] } },
})
