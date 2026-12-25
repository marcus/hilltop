import { mount } from 'svelte'
import './app.css'
import App from './App.svelte'

// Where scroll bars take room from the page, app.css draws them.
document.documentElement.classList.toggle('windows', navigator.userAgent.includes('Windows'))

mount(App, { target: document.getElementById('app')! })
