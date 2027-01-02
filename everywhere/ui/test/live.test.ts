import assert from 'node:assert/strict'
import { test } from 'node:test'
import { canReact, hasTalked } from '../src/lib/chats.ts'
import { matching } from '../src/lib/found.ts'
import { chatsInGroup } from '../src/lib/groups.ts'
import {
  allowsKeyBehindModal,
  applyInvitationGone,
  hasActiveChat,
  hasActiveModal,
  isLookingAtChat,
  keptFileChats,
  nextPanelFocus,
  resolveChat,
  Revision,
  settleLooking,
  shouldWithdrawOnDelete,
  takePendingNotice,
  withoutFoundMessage,
} from '../src/lib/live.ts'
import type { Found } from '../src/lib/found.ts'
import type { Chat, ChatGroup, Member, PersonalInvitation } from '../src/lib/types.ts'

const sam: Member = { seat: 's1', name: 'Sam', label: 'Sam', kind: 'person', mine: true, state: 'in', read_to: 5 }
const robin: Member = { seat: 's2', name: 'Robin', label: 'Robin', kind: 'person', state: 'in', read_to: 5 }
const kart: ChatGroup = { id: 'g-kart', title: 'Tiny Kart', state: 'active', members: [sam, robin], general: 'gen' }
const mkChat = (id: string, title: string, more: Partial<Chat> = {}): Chat => ({
  id, title, state: 'active', members: [sam, robin], unread: 0, pending: 0, head: 2, last_at: 1000, ...more,
})

test('joining one chat never closes another you opened meanwhile', () => {
  const soundPreview = mkChat('sound', 'Sound', { state: 'open', group: kart.id, listed: true })
  const musicPreview = mkChat('music', 'Music', { state: 'open', group: kart.id, listed: true })
  assert.equal(settleLooking(musicPreview, 'sound'), musicPreview)
  assert.equal(settleLooking(soundPreview, 'sound'), undefined)
})

test('Delete dialog counts as modal and blocks background keys', () => {
  assert.equal(hasActiveModal({ deleting: { id: 'm1' } }), true)
  assert.equal(hasActiveModal({ startingIn: 'g-kart' }), true)
  assert.equal(hasActiveModal({ browsingIn: 'g-kart' }), true)
  assert.equal(hasActiveModal({ leavingGroup: kart }), true)
  assert.equal(hasActiveModal({}), false)

  // Focus wraps inside panel instead of escaping behind it.
  assert.equal(nextPanelFocus(3, 0, true), 2)
  assert.equal(nextPanelFocus(3, 2, false), 0)

  // Background Enter / shortcuts are blocked while a modal is open; Quit/Close/Zoom stay allowed.
  assert.equal(allowsKeyBehindModal('Enter', false), false)
  assert.equal(allowsKeyBehindModal('k', true), false)
  assert.equal(allowsKeyBehindModal('q', true), true)
})

test('attachments picked while looking inside an open chat survive restart while group is active', () => {
  const general = mkChat('gen', 'General', { group: kart.id, listed: true })
  const openPlaces = { sound: kart.id, goneChat: 'g-gone' }
  const kept = keptFileChats([general], [kart], undefined, openPlaces)

  assert.ok(kept.includes('gen'))
  assert.ok(kept.includes('sound'), 'unjoined open chat in an active group must keep its waiting attachments')
  assert.ok(!kept.includes('goneChat'), 'unjoined chat of a group no longer active must be discarded')

  // If the group is no longer active (left), attachments for its unjoined open chats are dropped.
  const leftKart = { ...kart, state: 'left' }
  const keptAfterLeave = keptFileChats([general], [leftKart], undefined, openPlaces)
  assert.ok(!keptAfterLeave.includes('sound'))
})

test('deleting a message removes it from open search results and withdraws posted notifications', () => {
  const found: Found = {
    messages: [
      { id: 'm1', chat: 'gen', pos: 1, at: 100, from: { seat: 's1', name: 'Sam', label: 'Sam' }, in_chat: true, words: [{ text: 'secret', match: true }] },
      { id: 'm2', chat: 'gen', pos: 2, at: 200, from: { seat: 's2', name: 'Robin', label: 'Robin' }, in_chat: true, words: [{ text: 'secret too', match: true }] },
    ],
    more: false,
  }
  const after = withoutFoundMessage(found, 'gen', 'm1')
  assert.deepEqual(after?.messages.map(m => m.id), ['m2'])

  // Even when another unread message remains in the chat, deleting a notified message withdraws the notification.
  const posted = new Map<string, Set<string>>([['gen', new Set(['m1', 'm2'])]])
  assert.equal(shouldWithdrawOnDelete(posted, 'gen', 'm1', true), true)
  assert.equal(shouldWithdrawOnDelete(posted, 'gen', 'm999', true), false)
  // An unread chat with no posted record in this run (e.g. notification left over from before a restart) also withdraws.
  assert.equal(shouldWithdrawOnDelete(posted, 'other', 'm1', true), true)
  assert.equal(shouldWithdrawOnDelete(posted, 'other', 'm1', false), false)
})

test('leaving an open chat still allows looking inside and rejoining it', () => {
  const general = mkChat('gen', 'General', { group: kart.id, listed: true })
  const leftSound = mkChat('sound', 'Sound', { state: 'left', note: 'You left this chat.', group: kart.id, listed: true })
  const openSound = mkChat('sound', 'Sound', { state: 'open', group: kart.id, listed: true })

  // A retained left chat must not be treated as an active membership.
  assert.equal(hasActiveChat([general, leftSound], 'sound'), false)
  assert.equal(hasActiveChat([general, mkChat('sound', 'Sound')], 'sound'), true)

  // Looking inside Sound must win over the retained left copy.
  general.art = [{ id: 'kite', name: 'Flying-2', picture: 'kite.jpg' }]
  const preview = resolveChat([general, leftSound], openSound, 'sound', [kart])!
  assert.equal(preview.state, 'open')
  assert.deepEqual(preview.art, general.art)
  assert.equal(canReact(preview, { chat: 'sound', id: 'm', kind: 'message', pos: 1, at: 1, text: 'Look up' }), false)
  const rows = chatsInGroup([general, leftSound], kart, openSound)
  assert.deepEqual(rows.map(c => [c.id, c.state]), [['gen', 'active'], ['sound', 'open']])
})

test('stale list answers never overwrite newer events, and gone always drops an invitation', () => {
  // Stale refresh after a live event (removed group, removed invitation, or new invitation) is rejected.
  const rev = new Revision()
  const startedAt = rev.start()
  rev.touch() // live event arrived while refresh was in flight
  assert.equal(rev.isFresh(startedAt), false)
  const nextStart = rev.start()
  assert.equal(rev.isFresh(nextStart), true)

  // When accept failed with no_invitation right before gone arrived, gone still removes the row and clears the error.
  const invs: PersonalInvitation[] = [{ id: 'inv-1', group_title: 'Comic Reader', from: 'Robin', username: 'robin' }]
  const res = applyInvitationGone(invs, { id: 'inv-1', why: 'This invitation is no longer available.' }, { id: 'inv-1', state: 'gone' })
  assert.equal(res.dropped, true)
  assert.deepEqual(res.invitations, [])
  assert.equal(res.problem, undefined)
})

test('messages behind New Chat or other modal dialogs are not marked read', () => {
  const base = { watching: true, selection: 'gen', id: 'gen', joining: false, listing: false, hasModal: false, helping: false }
  assert.equal(isLookingAtChat(base), true)
  assert.equal(isLookingAtChat({ ...base, hasModal: true }), false)
  assert.equal(isLookingAtChat({ ...base, helping: true }), false)
})

test('notification for an unloaded chat waits until that chat arrives', () => {
  const pending = { chat: 'unlisted-1', thread: 't1' }
  assert.equal(takePendingNotice(pending, [mkChat('gen', 'General')]), undefined)
  assert.deepEqual(takePendingNotice(pending, [mkChat('gen', 'General'), mkChat('unlisted-1', 'Secret')]), pending)
})

test('matching finds a group’s General by the group’s title', () => {
  const gen = mkChat('gen', 'General', { group: kart.id, group_title: 'Tiny Kart', listed: true })
  assert.deepEqual(matching(gen, 'tiny kart'), [])
  assert.deepEqual(matching(mkChat('gen', 'General', { group: kart.id }), 'tiny kart', 'Tiny Kart'), [])
  assert.equal(matching(gen, 'unrelated'), undefined)
})

test('hasTalked knows a chat has messages from chat.last before its messages load', () => {
  const last = { id: 'm1', chat: 'gen', pos: 1, at: 1000, kind: 'message', text: 'hello' }
  assert.equal(hasTalked(mkChat('gen', 'General', { last }), undefined), true)
  assert.equal(hasTalked(mkChat('gen', 'General'), undefined), false)
  assert.equal(hasTalked(mkChat('gen', 'General'), [last]), true)
})
