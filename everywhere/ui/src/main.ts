import { mount } from 'svelte'
import './app.css'
import './phone.css'
import App from './App.svelte'
import { pressesInsteadOfHovers } from './lib/finger'
import { phone } from './lib/phone'
import { store } from './lib/store.svelte'

// Where scroll bars take room from the page, app.css draws them.
document.documentElement.classList.toggle('windows', store.isWindows)
if (phone) pressesInsteadOfHovers()

mount(App, { target: document.getElementById('app')! })
