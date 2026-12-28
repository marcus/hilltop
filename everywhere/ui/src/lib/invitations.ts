import type { PersonalInvitation } from './types'

// Personal invitations by username, matching PersonalInvitation.swift and Invitations.swift.

export const isInvitationGone = (i: PersonalInvitation) => i.state === 'gone'
export const invitationTitle = (i: PersonalInvitation) => i.group_title?.trim() || 'A chat'

/** Anyone can call themselves Robin. The username is only theirs. */
export function invitationLine(i: PersonalInvitation): string {
  const handle = i.username ? `@${i.username}` : ''
  const who = [i.from, i.from ? (handle ? `(${handle})` : '') : handle].filter(Boolean).join(' ')
  return `${who || 'Someone'} invited you`
}

/** As people write them: " @sam ". */
export const cleanUsername = (typed: string) => typed.trim().replace(/^@+/, '')
