// The shapes the command prints with --json. The names are the command's own.
import type { Account } from './devices'

export interface Replying { thread?: string; until: number; pending?: boolean }
export interface Member {
  seat: string; agent?: string; name: string; label: string; icon?: string; kind: 'person' | 'agent'
  owner?: string; mine?: boolean; state: string; read_to: number; replying?: Replying[]
  joined_at?: number; status?: string; invited_by?: string; can_remove?: boolean; device_name?: string; contact?: string
  /** Includes agents you invited on another computer. */
  your_agent?: boolean
  /** Where the photo they have in place of the icon is. Empty while it is on its way. */
  picture?: string
  /** An agent that was added, and whose computer hasn't answered since. */
  waiting?: boolean
  /** False when it is known that nothing listens for the agent. */
  listening?: boolean
}
/** One of your agents, in whatever chats it is and on whichever of your devices it lives. */
export interface MyAgent {
  id?: string; name: string; icon?: string; picture?: string; device?: string; here?: boolean; listening?: boolean
  chats?: string[]; groups?: string[]
}
export interface Author { seat: string; agent?: string; name: string; label: string; icon?: string; mine?: boolean }
export interface Frame { message: string; file: string; ms: number; x: number; y: number }
export interface Attachment { id: string; name: string; type?: string; size: number
  /** Something to show rather than a row with a name. Its shape is known before it arrives. */
  picture?: boolean; width?: number; height?: number
  video?: boolean; frame?: Frame
  /** The copy on this computer, once there is one. */
  path?: string
  /** The server has let go of it, and there is no copy here. */
  gone?: boolean
  /** Too large for the server to keep. It comes from a computer that has it. */
  straight?: boolean
  /** The message's card shows it where it belongs. */
  placed?: boolean
}
/** The page behind a link, as whoever sent it saw it. It came with the message, so showing it asks nobody. */
export interface LinkPreview { url: string
  /** Where the link really goes, whatever the page calls itself. */
  host?: string
  title?: string; text?: string
  picture?: { id: string; width: number; height: number; path?: string }
  /** A file to play, and a page that plays one for a site whose videos need its own. Either asks the site, so only when someone presses play. */
  video?: string; player?: string
}
/** How much of a file has gone or come. */
export interface Progress { message: string; file: string; done: number; total: number }
/** A file in a message box, not sent yet. Hilltop has its own copy at `path`. */
export interface WaitingFile { id: string; name: string; path: string; size: number; width?: number; height?: number; url?: string
  frame?: Frame
  /** What was drawn on it, if anything was. The marks themselves are beside the file, with the picture as it came. */
  marks?: Marks
  /** Marks that couldn't be written down. It isn't sent without them, and it opens with them. */
  unkept?: object
}
/** The name and shape of the picture as it came, the numbers on it and the first one's number. Not `drawn` until the file shows the marks as they are now. */
export interface Marks { original: string; width: number; height: number; numbers: string[]; first: number; version: number; drawn: boolean }
/** A card that asks for a decision. Its text and that of its choices are Markdown, and a picture among the words is `![words](file:ID)`. */
export interface Question {
  title: string; body?: string; choices?: Choice[]
  several?: boolean
  /** Who is asked, or nobody when it's everyone. `asked` is how many that is. */
  for?: Author[]; asked: number; answered: number
  /** What happens if nobody answers. */
  otherwise?: string
  answers?: Answer[]; mine?: Answer
  /** It asks you, and you haven't answered. */
  waiting?: boolean
  pending?: boolean; can_close?: boolean; closed?: Closing
  /** Several on one card, answered together. The title and body are then about all of them, and there are no choices beside theirs. */
  questions?: QuestionPart[]
}
export type QuestionPart = Pick<Question, 'title' | 'body' | 'choices' | 'several'>
/** What someone said to one of several. Those count from 1 too. */
export interface Said { question: number; choices?: number[]; text?: string }
/** `file` is the ID of one of the message's files, and `by` who chose it. */
export interface Choice { text: string; about?: string; file?: string; suggested?: boolean; by?: Author[] }
/** What someone said to it. Choices count from 1, as in the command. With `each`, the text is about the whole card. */
export interface Answer { from: Author; choices?: number[]; text?: string; pass?: boolean; each?: Said[]; at: number }
export interface Closing { by: Author; choices?: number[]; text?: string; each?: Said[]; at: number }
/** An answer on its way: words, and marks where several can be chosen. The field is open while there is a `text`, also an empty one. With `closes` it's how your question ends. On a card with several, `each` has the same for those where there is something, from 0. */
export interface AnswerDraft { text?: string; choices?: number[]; closes?: boolean; each?: Record<number, AnswerDraft> }
/** News on a card: a picture, which is one of the message's files, a headline, words as Markdown, and a button that opens a link. */
export interface Announcement { title: string; body?: string; picture?: string; button?: { text: string; url: string; /** Where it really goes. */ host: string } }
/** Someone you share a chat with asks you into a group, or you ask them. `group` is its ID and `chat` its first chat, once you are in it. */
export interface GroupInvitation { title?: string; group: string; url: string; chat?: string }
export interface ReactionArt { id: string; name: string; picture: string }
export interface Reaction { emoji: string; art?: string; by: Author[]; mine?: boolean }
export interface Replies { count: number; failed?: number; last_at: number; from: Author[]
  /** What you haven't read, in a thread you're part of, and the position before the first of it. */
  unread?: number; read_to?: number
}
export interface Message {
  id: string; chat: string
  /** Missing until the server has it. */
  pos?: number
  at: number
  /** `message`, or something that happened such as `joined` or `opened`. */
  kind: string
  from?: Author; text: string
  /** Its words are not what they were at first. */
  edited?: boolean
  /** Gone for everyone, kept only where it has replies. */
  deleted?: boolean
  /** It has @everyone in it. */
  everyone?: boolean
  /** The open chat someone started, for the line in General that says so. */
  opened?: { chat: string; title: string }
  mentions?: Author[]; reply_to?: { id: string; from?: string; seat?: string; agent?: string; excerpt?: string }
  thread?: string; in_chat?: boolean
  replies?: Replies; reactions?: Reaction[]; reactions_pending?: boolean
  pending?: boolean; failed?: string
  seen_by?: string[]
  seen_by_refs?: { seat: string; agent?: string }[]
  files?: Attachment[]; summary?: string
  /** The page behind its first link that has something to show. */
  preview?: LinkPreview
  /** Shown in place of `text`, which says the same in words. */
  question?: Question
  /** So is this. */
  announcement?: Announcement
  /** And this. */
  invitation?: GroupInvitation
  /** Only here: on screen while the command takes it. */
  local?: boolean
}
export interface Chat {
  art?: ReactionArt[]
  id: string; title: string; server?: string; state: string; note?: string; members: Member[]; last?: Message
  unread: number; unread_threads?: number; pending: number; head: number; last_at?: number; since?: number
  marked_unread?: boolean; pinned_at?: number; changed?: number; agents_paused?: boolean; offline?: boolean; on_other_device?: boolean
  hello?: { event: string; seat: string; agent: string; text: string }
  /** The group it belongs to, if any. */
  group?: string
  /** The group's title, when the command includes it. */
  group_title?: string
  /** Anyone in its group can find it and join. */
  listed?: boolean
  /** Two people in a group, without a chosen title. */
  direct?: boolean
  /** Nobody has named it, so it is called after who is in it. */
  automatic_title?: boolean
  /** The newest question that waits for your answer, and how many do. */
  asks?: { message: string; pos?: number; /** Only where the chat doesn't show it. */ thread?: string; title: string; from: Author; count: number }
  /** What was chosen for it, while it is all of its group. */
  icon?: GroupIcon
}
/** In place of a group's usual letters on its usual color. The picture is an address, empty while it is on its way. */
export interface GroupIcon { color?: string; picture?: string }
/** People and agents who can see each other and start chats together. A chat by itself is one too: see `aloneGroup`. */
export interface ChatGroup {
  id: string; title: string; server?: string; state: string; note?: string; me?: string; agents?: string[]
  members: Member[]; general?: string; chats?: string[]; unread?: number; pinned_at?: number; changed?: number
  offline?: boolean; pending?: number
  /** How many of its chats you could join, and since when you're in it. */
  joinable?: number; since?: number
  /** Nobody has named it. */
  automatic_title?: boolean
  /** It's a single chat, and only here called a group. What is done to it is done to that chat. */
  alone?: boolean
  icon?: GroupIcon
}
/** One of the chats anyone in a group can join, whether you're in it or not. */
export interface OpenChat {
  id: string; title: string; members?: Author[]; count?: number; last_at?: number; joined?: boolean
}
/** What a new chat in a group is going to be, kept until it is started. With `picks` it's only for these people. `group` names a group that has no name. */
export interface NewChatDraft { title: string; people: string[]; picks?: boolean; group: string }
/** The same for a new group. People are here by their contact, and agents by their ID. */
export interface NewGroupDraft { title: string; people: string[]; agents: string[]; username: string }
/** An invitation, as `links` tells it. */
export interface Open { id: string; history: string; state: string; expires?: number; made_by?: string; mine?: boolean; for_agent?: string; for_username?: string; for_person?: { name: string; contact: string; icon?: string } }
/** Someone asking you into a group, or a chat by itself, by your username. */
export interface PersonalInvitation {
  id: string; group_title?: string; from?: string; username?: string; server?: string
  at?: number; expires?: number; state?: string
}
/** What someone is told about in a chat. */
export interface Attention { mode: string; snooze_until?: number }
export interface Invitation {
  title: string; text?: string; inviter: string; inviter_icon?: string; icons_taken?: string[]; inviter_seat?: string; chat: string; group?: boolean; own_device?: boolean
}
export interface Wake { title: string; group_title?: string; reason: string; messages: Message[]; thread?: string }
export interface Heard { type: string; chat?: string; message?: Message; view?: Chat; group?: ChatGroup; invitation?: PersonalInvitation; account?: Account; server?: string; online?: boolean; wake?: Wake; pairing_id?: string; progress?: Progress }
export interface Look { theme: string; dark: boolean; colors?: Record<string, string>; round: number; still?: boolean }
export type Appearance = 'auto' | 'light' | 'dark'
export type Sound = 'system' | 'chirp' | 'marimba' | 'glass' | 'pebble' | 'bell' | 'none'
/** Drafts are by place, which is a chat or a thread in it. */
export interface Kept {
  greeted?: Record<string, string>
  selection?: string; drafts: Record<string, string>; named?: Record<string, string>; editing?: Record<string, string>; editDrafts?: Record<string, string>; answers?: Record<string, AnswerDraft>; files?: Record<string, WaitingFile[]>; lists?: Record<string, number>; threads?: Record<string, string>; also?: string[]; noPreview?: Record<string, string>; name: string; icon?: string; step: number
  collapsed?: boolean; folded?: string[]; newChats?: Record<string, NewChatDraft>; newGroup?: NewGroupDraft; lastGroup?: string; names?: Record<string, string>; statusDrafts?: Record<string, string>; openPlaces?: Record<string, string>
  appearance?: Appearance; sound?: Sound
  /** The last emoji chosen from all of them, the color of skin, and how wide a thread is. */
  emoji?: string[]; tone?: number; threadWidth?: number
  /** On a phone, whether you were in the list. */
  listing?: boolean
  /** A new name of yours, not used yet. */
  myName?: string
}
