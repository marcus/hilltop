import { isActive } from './chats.ts'
import type { Found } from './found.ts'
import { isInvitationGone } from './invitations.ts'
import type { Chat, ChatGroup, PersonalInvitation } from './types.ts'

// Live store rules shared between the Svelte stores/screens and unit tests.

/** Only clears the open-chat preview if the user is still looking at that same chat. */
export function settleLooking(current: Chat | undefined, joinedId: string): Chat | undefined {
  return current?.id === joinedId ? undefined : current
}

// Modal keyboard containment (Panel focus cycle + App background key guard).
export function nextPanelFocus(count: number, current: number, shiftKey: boolean): number {
  if (count <= 0) return -1
  return current < 0 ? (shiftKey ? count - 1 : 0) : (current + (shiftKey ? -1 : 1) + count) % count
}
export function hasActiveModal(s: { memberPage?: object; startingIn?: string; grouping?: boolean; adding?: object; browsingIn?: string; leavingGroup?: ChatGroup; deleting?: unknown }): boolean {
  return !!s.memberPage || !!s.startingIn || !!s.grouping || !!s.adding || !!s.browsingIn || !!s.leavingGroup || !!s.deleting
}
export function allowsKeyBehindModal(key: string, ctrlOnly: boolean): boolean {
  return ctrlOnly && 'qw+=-0'.includes(key)
}

// Which chat IDs keep waiting attachments on startup (also those you look inside, in groups you're in).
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

// Removing deleted words from open search results and withdrawing posted notifications.
export function withoutFoundMessage(found: Found | undefined, chatId: string, messageId: string): Found | undefined {
  if (!found || !found.messages.some(m => m.chat === chatId && m.id === messageId)) return found
  return { ...found, messages: found.messages.filter(m => !(m.chat === chatId && m.id === messageId)) }
}
/** Withdraws when this run posted that message, or when the chat is unread with a notification possibly left over from an earlier run. */
export function shouldWithdrawOnDelete(posted: Map<string, Set<string>>, chatId: string, messageId: string, unread = false): boolean {
  const ids = posted.get(chatId)
  return ids ? ids.has(messageId) : unread
}

// A notification pressed for a chat not yet loaded in the list waits until that chat arrives.
export interface PendingNotice { chat: string; thread?: string }
export function takePendingNotice(pending: PendingNotice | undefined, chats: Chat[]): PendingNotice | undefined {
  return pending && chats.some(c => c.id === pending.chat) ? pending : undefined
}

// Resolving an open-chat preview over a retained left chat.
export function hasActiveChat(chats: Chat[], id: string): boolean {
  return chats.some(c => c.id === id && isActive(c))
}
export function resolveChat(chats: Chat[], looking: Chat | undefined, id: string | undefined, groups: ChatGroup[]): Chat | undefined {
  if (!id) return undefined
  const mine = chats.find(c => c.id === id)
  if (mine && isActive(mine)) return mine
  if (looking?.id === id) {
    // Use the reactions in General without taking its membership or unread state.
    const first = groups.find(g => g.id === looking.group)?.general
    return { ...looking, art: chats.find(c => c.id === first)?.art }
  }
  return mine
}

// One staleness rule for all lists: an answer asked for before a newer event never overwrites it.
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

// Reading guard behind modal dialogs and shortcuts sheet.
export function isLookingAtChat(s: {
  watching: boolean
  selection?: string
  id: string
  joining: boolean
  listing: boolean
  hasModal: boolean
  helping: boolean
}): boolean {
  return s.watching && s.selection === s.id && !s.joining && !s.listing && !s.hasModal && !s.helping
}
