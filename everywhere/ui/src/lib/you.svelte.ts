import { inOrder, nameOf, pairingIn, type Account, type Asking, type Device, type Email, type Pairing } from './devices'
import * as hilltop from './hilltop'
import { linkIn } from './chats'
import { info } from './info.svelte'
import { Revision } from './live'
import { people } from './people.svelte'
import { store } from './store.svelte'

export type Sheet = { kind: 'signIn'; pair?: boolean; username?: string } | { kind: 'addDevice' | 'changePassword' | 'email' | 'signOut' | 'deleteAccount' } | { kind: 'removeDevice'; device: Device }
export type Tab = 'general' | 'notifications' | 'devices' | 'updates'
interface SignedIn { account: Account }
const wasRemoved = 'This device was removed from your account, and its chats were cleared.'

/**
 * You: your account and your devices, the way ChatStore+Devices.swift keeps them. Every secret goes to the command as
 * its input, and none is kept here.
 */
class You {
  account = $state.raw<Account>({ signed_in: false })
  /** This computer, as your other devices will list it. */
  here = $state.raw<{ name: string; kind: string }>({ name: '', kind: '' })
  devices = $state.raw<Device[]>([])
  /** The list has come. Until then only this computer is known. */
  loaded = $state(false)
  email = $state.raw<Email>()
  now = $state(Date.now())
  /** Another device was added. */
  notice = $state('')
  /** Why there are no chats here any more, for the welcome. */
  removed = $state('')
  busy = $state(false)
  problem = $state('')
  /** The code on screen, and who has asked to be added with it. */
  pairing = $state.raw<Pairing>()
  asking = $state.raw<Asking>()
  /** Waiting for the approval of another device. */
  waiting = $state(false)
  settings = $state(false)
  /** The page Settings is on. It opens where you left it. */
  tab = $state<Tab>('general')
  /** What is wrong with the name you're changing to. */
  nameProblem = $state('')
  /** You typed in the name just now. One left over from before you quit waits for you, and isn't used until you say so. */
  #named = false
  sheet = $state.raw<Sheet>()

  offline = $derived(store.offline.size > 0)
  signedIn = $derived(this.account.signed_in)
  /** Someone who chose a username only to sign in is asked once whether others may use it. */
  asksAboutInvitations = $derived(this.signedIn && this.account.ask_invitations === true)
  known = $derived(this.devices.length ? this.devices : [{ id: this.account.device_id ?? '', name: this.account.device_name || this.here.name, kind: this.account.device_kind || this.here.kind, last_seen_at: 0, current: true }])
  #stop?: () => void
  /** You signed out or deleted the account here yourself, or are about to. */
  #left = false
  #accountRev = new Revision()
  #devicesRev = new Revision()

  async begin() {
    hilltop.onHeard(e => {
      if (e.type === 'ready' || e.type === 'vault_changed') void this.refresh()
      // The server says so too when you sign out yourself.
      else if (e.type === 'device_removed') { if (!this.#left) void this.#gone(wasRemoved) }
      else if (e.type === 'devices_changed') { void this.#devicesChanged(); void store.refreshAgents() }
      else if (e.type === 'account' && e.account) {
        this.#accountRev.touch()
        this.account = e.account
        if (e.account.signed_in) void store.refreshInvitations(); else store.forgetInvitations()
      }
      else if (e.type === 'pairing' && e.pairing_id === this.pairing?.id) void this.poll()
    })
    // You asked for a chat, so nothing stays over it.
    store.notified = () => { while (this.open) this.close(); people.adding = undefined; if (store.covering) info.close() }
    this.here = await hilltop.device()
    await this.refresh()
  }

  // MARK: Where you are on screen

  get open() { return this.settings || !!this.sheet }
  show(sheet: Sheet) { this.problem = ''; this.sheet = sheet }
  /** Closes the topmost thing. */
  close() {
    if (this.sheet) { this.stopWaiting(); this.sheet = undefined; this.problem = '' } else this.settings = false
  }
  /** From an invitation you have already used somewhere else, or from the welcome. */
  alreadyUse() {
    store.joining = undefined; this.problem = ''
    if (store.chats.length) this.show({ kind: 'signIn', pair: true }); else store.arriving = 'menu'
  }
  /** While Settings is open the keyboard is its own. Says whether that was all there is to do with a key. */
  key(e: KeyboardEvent): boolean {
    if (e.key === 'Escape' || e.ctrlKey && [',', 'w'].includes(e.key)) { this.close(); e.preventDefault(); return true }
    if (!e.ctrlKey || e.altKey) return true
    if (['k', 'n', 'o', '/'].includes(e.key) || e.shiftKey && 'ib'.includes(e.key.toLowerCase())) { while (this.open) this.close(); return false }
    return !['+', '=', '-', '0', 'q'].includes(e.key)
  }

  // MARK: Your name

  draftName(name?: string) {
    const draft = name === store.profile.name ? undefined : name
    if (draft === store.myName) return
    store.myName = draft; this.#named = draft !== undefined; this.nameProblem = ''
    store.keep()
  }
  async useName() {
    const draft = store.myName, name = draft?.trim()
    if (draft === undefined) return
    this.#named = false
    // You may have typed on while it was saved.
    const done = () => { if (store.myName === draft) { store.myName = undefined; store.keep() } }
    if (!name || name === store.profile.name) return done()
    try { await store.setName(name); done() } catch (e) { if (store.myName === draft) this.nameProblem = hilltop.problemOf(e).message }
  }
  /** When you leave the field or close Settings. */
  finishName() { if (this.#named) void this.useName() }

  // MARK: Your account

  async refresh() {
    const at = this.#accountRev.start()
    let acc: Account
    try { acc = await hilltop.run<Account>(['account']) } catch { return }
    if (!this.#accountRev.isFresh(at)) return
    this.account = acc
    if (this.signedIn) await Promise.all([this.refreshDevices(), this.refreshEmail(), store.refreshInvitations()]); else this.#forget()
  }
  #forget() { this.#accountRev.touch(); this.#devicesRev.touch(); this.account = { signed_in: false }; this.devices = []; this.loaded = false; this.email = undefined; this.notice = ''; this.pairing = undefined; this.asking = undefined; store.forgetInvitations() }
  /** Also answers the question about it. */
  async setOpenToInvitations(on: boolean) {
    const was = this.account
    this.#accountRev.touch()
    const at = this.#accountRev.start()
    this.account = { ...this.account, open_to_invitations: on, ask_invitations: undefined }
    this.problem = ''
    try {
      const next = await hilltop.run<Account>(['account', 'invitations', on ? 'on' : 'off'])
      if (this.#accountRev.isFresh(at)) this.account = next
    } catch (e) {
      if (this.#accountRev.isFresh(at)) this.account = was
      this.problem = hilltop.problemOf(e).message
    }
  }
  /** This computer is no longer one of your devices, and the command has deleted its chats. */
  async #gone(why: string) {
    this.stopWaiting(); this.#forget(); this.problem = ''; this.removed = why; this.sheet = undefined; this.settings = false; people.adding = undefined
    await store.clear()
  }

  async refreshDevices() {
    this.#devicesRev.touch()
    const at = this.#devicesRev.start()
    try {
      const list = await hilltop.run<{ devices: Device[] }>(['devices'])
      if (!this.signedIn || !this.#devicesRev.isFresh(at)) return
      this.now = Date.now(); this.devices = inOrder(list.devices); this.loaded = true
    } catch (e) { if (hilltop.problemOf(e).code === 'device_removed') await this.#gone(wasRemoved) }
  }
  async #devicesChanged() {
    const had = new Set(this.devices.map(d => d.id))
    await this.refreshDevices()
    const added = had.size ? this.devices.find(d => !had.has(d.id) && !d.current) : undefined
    if (added) this.notice = `New device added: ${nameOf(added)}.`
  }
  async refreshEmail() { try { const email = await hilltop.run<Email>(['email']); if (this.signedIn) this.email = email } catch { /* It isn't shown until it's known. */ } }

  /** One thing at a time. Says whether it went well, and keeps why it didn't. */
  async #do(what: () => Promise<unknown>): Promise<boolean> {
    if (this.busy) return false
    this.busy = true; this.problem = ''
    try { await what(); return true } catch (e) { this.problem = hilltop.problemOf(e).message; return false } finally { this.busy = false }
  }
  #device() { return { device_name: this.here.name, device_kind: this.here.kind } }
  async #signedIn(account: Account) {
    this.#accountRev.touch(); this.#devicesRev.touch()
    this.account = account; this.#left = false; this.removed = ''; store.arriving = undefined
    await store.load()
    void this.refreshDevices(); void this.refreshEmail(); void store.refreshInvitations()
  }

  /** `taken` when someone else has that username. */
  async create(username: string, password: string): Promise<'done' | 'taken' | 'failed'> {
    let taken = false
    const done = await this.#do(async () => {
      try { this.account = await hilltop.run<Account>(['account', 'create', '--from-json'], JSON.stringify({ username: username.trim(), password, ...this.#device() })) }
      catch (e) { taken = hilltop.problemOf(e).code === 'username_taken'; throw e }
      this.#left = false; this.removed = ''
      await Promise.all([this.refreshDevices(), this.refreshEmail()])
    })
    return done ? 'done' : taken ? 'taken' : 'failed'
  }
  signIn(username: string, password: string) {
    return this.#do(async () => this.#signedIn((await hilltop.run<SignedIn>(['sign-in', '--from-json'], JSON.stringify({ username: username.trim(), password, ...this.#device() }))).account))
  }
  signOut() { return this.#leave(['sign-out']) }
  deleteAccount(password: string) { return this.#leave(['account', 'delete', '--from-json'], JSON.stringify({ password })) }
  async #leave(args: string[], input = '') {
    if (this.busy) return false
    this.#left = true
    const done = await this.#do(async () => { await hilltop.run(args, input); await this.#gone('') })
    if (!done) this.#left = false
    return done
  }
  changePassword(password: string, new_password: string) { return this.#do(() => hilltop.run(['password', '--from-json'], JSON.stringify({ password, new_password }))) }
  removeDevice(device_id: string, password: string, new_password?: string) {
    return this.#do(async () => {
      await hilltop.run(['remove-device', '--from-json'], JSON.stringify({ device_id, password, new_password }))
      this.devices = this.devices.filter(d => d.id !== device_id)
      await this.refreshDevices()
    })
  }

  // MARK: Forgetting the password

  addEmail(email: string) { return this.#do(() => hilltop.run(['email', 'add', '--', email.trim()])) }
  confirmEmail(email: string, code: string) { return this.#do(async () => { this.email = await hilltop.run<Email>(['email', 'confirm', '--from-json'], JSON.stringify({ email: email.trim(), code: code.trim() })) }) }
  removeEmail() { return this.#do(async () => { await hilltop.run(['email', 'remove']); this.email = { enabled: this.email?.enabled ?? true } }) }
  startReset(who: string) { return this.#do(() => hilltop.run(['reset-password', 'start', '--', who.trim()])) }
  finishReset(who: string, code: string, new_password: string) {
    return this.#do(async () => this.#signedIn((await hilltop.run<SignedIn>(['reset-password', 'finish', '--from-json'], JSON.stringify({ identifier: who.trim(), code: code.trim(), new_password, ...this.#device() }))).account))
  }

  // MARK: Showing the code

  startPairing() { return this.#do(async () => { const p = await hilltop.run<Pairing>(['pair', 'start']); this.pairing = p; this.asking = { id: p.id, state: 'waiting' } }) }
  async poll() {
    const id = this.pairing?.id
    if (!id) return
    try {
      const asking = await hilltop.run<Asking>(['pair', 'status', '-'], id)
      if (this.pairing?.id === id) this.asking = asking
    } catch (e) {
      if (this.pairing?.id !== id) return
      const code = hilltop.problemOf(e).code
      if (code === 'device_removed') await this.#gone(wasRemoved)
      // A code lasts two minutes, and getting Hilltop on the other device can take longer. A new one takes its place.
      else if ((code === 'pairing_expired' || code === 'not_found') && !this.busy && !await this.startPairing()) this.stopPairing()
    }
  }
  approve() {
    const p = this.pairing
    return this.#do(async () => { if (p) await hilltop.run(['pair', 'approve', '--from-json'], JSON.stringify({ id: p.id, device_name: this.asking?.device_name })); await this.refreshDevices() })
  }
  stopPairing() { this.pairing = undefined; this.asking = undefined }

  // MARK: Being added by another device

  /** True once this computer is signed in. An invitation that was pasted here opens instead. */
  async pair(pasted: string): Promise<boolean> {
    const url = pairingIn(pasted), invitation = linkIn(pasted)
    if (!url && invitation) { while (this.open) this.close(); store.arriving = undefined; void store.open(invitation); return false }
    if (this.busy) return false
    if (!url) { this.problem = 'That isn’t a Hilltop pairing code. Scan the QR code or paste the whole link.'; return false }
    this.waiting = true
    let stopped = false
    const done = await this.#do(async () => {
      const call = hilltop.wait<SignedIn>(['pair', 'join', '--from-json', '--timeout', '120s'], JSON.stringify({ url, ...this.#device() }))
      this.#stop = () => { stopped = true; call.stop() }
      try { const { account } = await call.answer; await this.#signedIn(account) }
      // The approval may have come just before.
      catch (e) { if (!stopped) throw e; void this.refresh().then(() => { if (this.signedIn) void store.load() }) }
      finally { this.#stop = undefined; this.waiting = false }
    })
    return done && !stopped
  }
  stopWaiting() { this.#stop?.() }
}

export const you = new You()
