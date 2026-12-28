// The shapes the command prints with --json. The names are the command's own.

export interface Replying { thread?: string; until: number; pending?: boolean }
export interface Member {
  seat: string; agent?: string; name: string; label: string; icon?: string; kind: 'person' | 'agent'
  owner?: string; mine?: boolean; state: string; read_to: number; replying?: Replying[]
  invited_by?: string; can_remove?: boolean; device_name?: string
}
export interface Author { seat: string; agent?: string; name: string; label: string; icon?: string; mine?: boolean }
export interface Attachment { id: string; name: string; type?: string; size: number
  /** Something to show rather than a row with a name. Its shape is known before it arrives. */
  picture?: boolean; width?: number; height?: number
  /** The copy on this computer, once there is one. */
  path?: string
  /** The server has let go of it, and there is no copy here. */
  gone?: boolean
  /** Too large for the server to keep. It comes from a computer that has it. */
  straight?: boolean
}
/** How much of a file has gone or come. */
export interface Progress { message: string; file: string; done: number; total: number }
/** A file in a message box, not sent yet. Hilltop has its own copy at `path`. */
export interface WaitingFile { id: string; name: string; path: string; size: number; width?: number; height?: number; url?: string
  /** What was drawn on it, if anything was. The marks themselves are beside the file, with the picture as it came. */
  marks?: Marks
  /** Marks that couldn't be written down. It isn't sent without them, and it opens with them. */
  unkept?: object
}
/** The name and shape of the picture as it came, the numbers on it and the first one's number. Not `drawn` until the file shows the marks as they are now. */
export interface Marks { original: string; width: number; height: number; numbers: string[]; first: number; version: number; drawn: boolean }
export interface Reaction { emoji: string; by: Author[]; mine?: boolean }
export interface Replies { count: number; failed?: number; last_at: number; from: Author[]
  /** What you haven't read, in a thread you're part of, and the position before the first of it. */
  unread?: number; read_to?: number
}
export interface Message {
  id: string; chat: string
  /** Missing until the server has it. */
  pos?: number
  at: number
  /** `message`, or something that happened such as `joined`. */
  kind: string
  from?: Author; text: string
  /** Its words are not what they were at first. */
  edited?: boolean
  mentions?: Author[]; reply_to?: { id: string; from?: string; seat?: string; agent?: string; excerpt?: string }
  thread?: string; in_chat?: boolean
  replies?: Replies; reactions?: Reaction[]; reactions_pending?: boolean
  pending?: boolean; failed?: string
  seen_by?: string[]
  seen_by_refs?: { seat: string; agent?: string }[]
  files?: Attachment[]; summary?: string
  /** Only here: on screen while the command takes it. */
  local?: boolean
}
export interface Chat {
  id: string; title: string; server?: string; state: string; note?: string; members: Member[]; last?: Message
  unread: number; unread_threads?: number; pending: number; head: number; last_at?: number
  marked_unread?: boolean; pinned_at?: number; changed?: number; agents_paused?: boolean; offline?: boolean; on_other_device?: boolean
  /** Nobody has named it, so it is called after who is in it. */
  automatic_title?: boolean
}
/** An invitation, as `links` tells it. */
export interface Open { id: string; history: string; state: string; expires?: number; made_by?: string; mine?: boolean; for_agent?: string }
/** What someone is told about in a chat. */
export interface Attention { mode: string; snooze_until?: number }
export interface Invitation {
  title: string; text?: string; inviter: string; inviter_icon?: string; icons_taken?: string[]; inviter_seat?: string; chat: string; own_device?: boolean
}
export interface Wake { title: string; reason: string; messages: Message[]; thread?: string }
export interface Heard { type: string; chat?: string; message?: Message; view?: Chat; server?: string; online?: boolean; wake?: Wake; pairing_id?: string; progress?: Progress }
export interface Look { theme: string; dark: boolean; colors?: Record<string, string>; round: number; still?: boolean }
export type Appearance = 'auto' | 'light' | 'dark'
export type Sound = 'system' | 'chirp' | 'marimba' | 'glass' | 'pebble' | 'bell' | 'none'
/** New words for a message you sent, until you save them. */
export interface Edit { message: string; text: string }
/** Drafts are by place, which is a chat or a thread in it. */
export interface Kept {
  selection?: string; drafts: Record<string, string>; named?: Record<string, string>; edits?: Record<string, Edit>; files?: Record<string, WaitingFile[]>; lists?: Record<string, number>; threads?: Record<string, string>; also?: string[]; name: string; newTitle?: string; icon?: string; step: number
  collapsed?: boolean; names?: Record<string, string>
  appearance?: Appearance; sound?: Sound
  /** The last emoji chosen from all of them, the color of skin, and how wide a thread is. */
  emoji?: string[]; tone?: number; threadWidth?: number
  /** A new name of yours, not used yet. */
  myName?: string
}
