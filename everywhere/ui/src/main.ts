import { mount } from 'svelte'
import './app.css'
import App from './App.svelte'
import { store } from './lib/store.svelte'

// Where scroll bars take room from the page, app.css draws them.
document.documentElement.classList.toggle('windows', store.isWindows)

mount(App, { target: document.getElementById('app')! })
