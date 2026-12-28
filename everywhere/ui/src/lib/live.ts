import { isActive, placeOf } from './chats.ts'
import type { Found } from './found.ts'
import { isInvitationGone } from './invitations.ts'
import type { Chat, ChatGroup, PersonalInvitation } from './types.ts'

// Live store rules shared between the Svelte stores/screens and unit tests.

// #1: Capture what is sent, from where and to where, before the first wait.
export interface SendEnv {
  selection?: string
  looking?: Chat
  chats: Chat[]
  drafts: Record<string, string>
  also: Set<string>
  joinOpen: (chat: Chat) => Promise<Chat | undefined>
  post: (chatId: string, text: string, thread?: string) => Promise<void>
}
export async function performSend(env: SendEnv, thread?: string, chatId?: string): Promise<void> {
  const targetId = chatId ?? env.selection
  if (!targetId) return
  const place = placeOf(targetId, thread)
  const draft = env.drafts[place] ?? ''
  const text = draft.trim()
  if (!text) return
  const wasLooking = env.looking?.id === targetId ? env.looking : undefined
  delete env.drafts[place]
  let target: Chat | undefined
  if (wasLooking) {
    target = await env.joinOpen(wasLooking)
    if (!target) { env.drafts[place] = [draft, env.drafts[place] ?? ''].filter(Boolean).join('\n'); return }
  } else {
    target = env.chats.find(o => o.id === targetId)
  }
  if (!target || !isActive(target)) { env.drafts[place] = [draft, env.drafts[place] ?? ''].filter(Boolean).join('\n'); return }
  await env.post(target.id, text, thread)
}
/** Only clears the open-chat preview if the user is still looking at that same chat. */
export function settleLooking(current: Chat | undefined, joinedId: string): Chat | undefined {
  return current?.id === joinedId ? undefined : current
}

// #2: Modal keyboard containment (Panel focus cycle + App background key guard).
export function nextPanelFocus(count: number, current: number, shiftKey: boolean): number {
  if (count <= 0) return -1
  return current < 0 ? (shiftKey ? count - 1 : 0) : (current + (shiftKey ? -1 : 1) + count) % count
}
export function hasActiveModal(s: { startingIn?: string; browsingIn?: string; leavingGroup?: ChatGroup; deleting?: unknown }): boolean {
  return !!s.startingIn || !!s.browsingIn || !!s.leavingGroup || !!s.deleting
}
export function allowsKeyBehindModal(key: string, ctrlOnly: boolean): boolean {
  return ctrlOnly && 'qw+=-0'.includes(key)
}

// #3: Which chat IDs keep waiting attachments on startup (includes unjoined open chats of active groups).
export function keptFileChats(
  chats: Chat[],
  groups: ChatGroup[],
  looking: Chat | undefined,
  openPlaces: Record<string, string>,
): string[] {
  const activeGroups = new Set(groups.filter(isActive).map(g => g.id))
  const keep = new Set(chats.map(c => c.id))
  if (looking) keep.add(looking.id)
  for (const [chatId, groupId] of Object.entries(openPlaces)) {
    if (activeGroups.has(groupId)) keep.add(chatId)
  }
  return [...keep]
}
export function pruneOpenPlaces(
  openPlaces: Record<string, string>,
  chats: Chat[],
  groups: ChatGroup[],
  waitingPlaces: string[],
): Record<string, string> {
  const activeGroups = new Set(groups.filter(isActive).map(g => g.id))
  const joined = new Set(chats.filter(isActive).map(c => c.id))
  const withFiles = new Set(waitingPlaces.map(p => p.split('/')[0]!))
  const out: Record<string, string> = {}
  for (const [chatId, groupId] of Object.entries(openPlaces)) {
    if (activeGroups.has(groupId) && !joined.has(chatId) && withFiles.has(chatId)) out[chatId] = groupId
  }
  return out
}

// #5: Removing deleted words from open search results and withdrawing posted notifications.
export function withoutFoundMessage(found: Found | undefined, chatId: string, messageId: string): Found | undefined {
  if (!found || !found.messages.some(m => m.chat === chatId && m.id === messageId)) return found
  return { ...found, messages: found.messages.filter(m => !(m.chat === chatId && m.id === messageId)) }
}
export function shouldWithdrawOnDelete(posted: Map<string, Set<string>>, chatId: string, messageId: string): boolean {
  const ids = posted.get(chatId)
  return !!ids && ids.has(messageId)
}

// #6: Resolving an open-chat preview over a retained left chat.
export function hasActiveChat(chats: Chat[], id: string): boolean {
  return chats.some(c => c.id === id && isActive(c))
}
export function resolveChat(chats: Chat[], looking: Chat | undefined, id?: string): Chat | undefined {
  if (!id) return undefined
  const mine = chats.find(c => c.id === id)
  if (mine && isActive(mine)) return mine
  if (looking?.id === id) return looking
  return mine
}

// #7: One staleness rule for all lists: an answer asked for before a newer event never overwrites it.
export class Revision {
  #rev = 0
  touch() { this.#rev++ }
  start() { return this.#rev }
  isFresh(at: number) { return this.#rev === at }
}
export function applyInvitationGone(
  invitations: PersonalInvitation[],
  problem: { id: string; why: string } | undefined,
  inv: PersonalInvitation,
): { invitations: PersonalInvitation[]; problem: { id: string; why: string } | undefined; dropped: boolean } {
  if (!isInvitationGone(inv)) return { invitations, problem, dropped: false }
  return {
    invitations: invitations.filter(o => o.id !== inv.id),
    problem: problem?.id === inv.id ? undefined : problem,
    dropped: true,
  }
}

// #8: Reading guard behind modal dialogs and shortcuts sheet.
export function isLookingAtChat(s: {
  watching: boolean
  selection?: string
  id: string
  joining: boolean
  starting: boolean
  listing: boolean
  hasModal: boolean
  helping: boolean
}): boolean {
  return s.watching && s.selection === s.id && !s.joining && !s.starting && !s.listing && !s.hasModal && !s.helping
}
