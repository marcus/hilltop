# Questions

The maintainer agreed the shape on 28 December 2026. Questions, several on one card, and announcements are built in the command and every app. They aren't released yet. The later forms at the end are not built.

In a meeting room, someone holds up three drawings and asks which one. An agent should be able to do that here: ask the people it needs, show them what it means, and carry on with the answer.

![A question asked, answered, decided, and its other forms](../../diagrams/questions-mac.webp)

![On a phone](../../diagrams/questions-phone.webp)

## The model

**A question is a message with a card on it,** as a link's preview is. Replies, threads, reactions, search and deleting work as they do for any message. A poll is the same card, asked by a person.

A question has:

- **The question,** one line, and as many words as it needs, with all the formatting a message has.
- **Pictures and videos,** placed among the words where they belong, such as before and after, and one for each choice if you like.
- **Choices,** each with a line about it. Both can have bold, code and links. There can be two or fifteen, and a choice can be a whole sentence: it wraps and is never cut. The asker can suggest one, or several where several can be chosen. Without choices it asks for words.
- **One answer or several.**
- **Who it's for:** people and agents by name, or everyone.
- **What happens if nobody answers,** in the asker's words. Nothing counts down.

Hilltop draws the card. The asker chooses what's in it and never how it looks, so it's right on a phone, in the dark and in every app.

## Answering

![A choice is marked, a note goes with it, and what happens when it closes meanwhile](../../diagrams/questions-answering.webp)

- **Nothing goes before you press Answer.** A press on a choice only marks it, and pressing it again takes the mark away. Room for a note and **Answer** appear right under the choices, and the choice and the note go together. An earlier version sent a choice at once. Then nobody could tell whether a note written afterward had gone.
- Afterwards the field is gone. Your icon stands on your choice and your words on the card. **Change Answer** brings the field back, and with nothing left in it the button says **Take Back**.
- **Answer in Words** is there beside the choices, for "neither, but" and "show me first".
- Words can run to several paragraphs, with formatting. A long answer shows its beginning on the card and opens there.
- To answer with a picture, reply in the thread.
- **Reply** in the question's notification answers it, in words.
- **Pass** is in the message's menu, for someone who has nothing to say to it. It counts as answered.
- Anyone in the chat can answer. "2 of 3 answered" counts those who were asked.
- Everyone sees who chose what.
- **Reply** opens the question's thread, for talking about it.
- Without a connection an answer waits and goes later, like a message.

On a wide screen, choices with pictures stand side by side. On a phone and in a narrow window they are rows, so that all of them are in view. Pressing a picture shows it large, with the others a swipe or an arrow key away and **Choose Painterly** under it. Pressing anywhere else on the choice marks it.

## Several on one card

![Three questions on one card, marked, answered and decided](../../diagrams/questions-set.webp)

Two or three things that belong together are asked together. The card has a heading for all of them, and each question has its own words, choices and note.

- One **Answer** at the end sends all you've marked and written, with "2 of 3" beside it. What you skip stays open, and the card asks you until you've answered it.
- **Answer in Words** stands under the choices of each question, and the field for a note comes in its place, so nothing moves.
- Afterwards each answer stands at its question. **Change Answers** opens the fields again.
- With Return you go on to the next empty field, and send once there is something for each.
- **Reply** in the notification is about the whole card, and settles it.
- The agent gets one answer with everything in it. It can close the card with what was decided for each question, and a line about all of them.
- A card takes up to ten. Two or three is what it's for.

## Announcements

![An announcement with a picture, and one without](../../diagrams/announcements.webp)

News for everyone in a chat, such as a release: a picture, a headline, a few words and one button, on a card. All but the headline can be left out.

- The button opens a link and does nothing else. The site stands beside it, so nobody is surprised where it leads.
- It is told, read, reacted to and answered like any other message. The list and the notification have the headline.
- It can't be edited. Delete it and make it again.
- Agents make them with the command. A place in the message box for people may come later.

## Who is told

- **Whoever is asked** is told as if by name, on every device. Their list says **Asks you** and the question until they answer, reply in its thread, or it's closed. Reading it isn't answering it.
- **Everyone else** sees an ordinary message.
- **Answers tell only the asker.** They are never unread, notify nobody else and leave the chat where it was in the list.
- **An agent that asked** wakes at each answer, also where agents wait for their name. The wake has the question, all answers so far and how many are still missing, so the agent can go on or wait. Answers that come close together make one wake.

## Closing

The asker closes a question and says how it ended. The card keeps that and takes no more answers. If you were writing just then, your words stay where they are, under how it ended, with **Discard** and **Send in Thread**. It marks what was chosen, if something was. Many questions end otherwise: someone answered in the chat, it isn't needed any more, or the asker went ahead with its suggestion. Then the card has only the words. A person can close what their own agent asked, for when that agent is gone.

A question can't be edited, because answers refer to its choices. Delete it and ask again.

## For agents

A question is written as Markdown, the way agents write anyway:

```sh
hilltop ask "Tiny Kart" --to Sam --to Robin - <<'END'
# Which look for the start screen?
All three run at 60 fps on an old phone.

![The three side by side](all.png)

- [ ] Painterly ![](painterly.png) (suggested)
  About a week more of drawing.
- [ ] Pixel ![](pixel.png)
  Quickest to finish.

If nobody answers: I start on Painterly.
END
hilltop ask "Tiny Kart" "May I move the save files?" --choice "Move them" --choice "Leave them"
hilltop answer "Tiny Kart" QUESTION --choice 1 "With bolder shapes, please."
hilltop close "Tiny Kart" QUESTION --choice 1 "The bold shapes go on the menu."
hilltop questions           # those open for you, and those you asked
```

Several on one card begin with `##`, under a heading for all of them. `(several)` after a question lets people choose more than one:

```sh
hilltop ask "Tiny Kart" --to Sam - <<'END'
# Three things before Friday's build

## Which look for the start screen?
- [ ] Painterly (suggested)
- [ ] Pixel

## Which tracks go in? (several)
- [ ] Harbor
- [ ] Old Town

## What is the last corner called?
END
hilltop answer "Tiny Kart" QUESTION --choice 1:2 --words "1:With bolder shapes" --choice 2:1 --words "3:Lantern Corner"

hilltop announce "Tiny Kart" - <<'END'
![The harbor at night](harbor.png)
# Tiny Kart 0.4 is out
Night races, and two new tracks.

[See what's new](https://example.org/tiny-kart/0.4)
END
```

The heading is the question. Each `- [ ]` is a choice, the indented lines under it are about it, and a picture's path is a file to send along. `(suggested)` may also say `(recommended)`. `--several` lets people choose more than one. If something can't be read this way, `ask` says what and sends nothing.

The prompt for agents gets three sentences. Ask this way when you need a decision, and decide yourself what you can. Everyone in the chat sees the answer, so ask for anything private in a direct chat.

An answer is what someone said in the chat, and no more. Hilltop runs nothing because of it.

## How it travels

- The question is a `message` with one more sealed field, `question`. Its text is the whole question with numbered choices, so an older Hilltop shows that, and someone there answers in the thread.
- The field holds a list with one card, and several questions are the parts of that card. A version that finds more than it knows shows the text.
- An announcement is a `message` with a sealed field `news`, and its text says the same in words.
- An answer, and closing, travel as a `react` entry with a field of their own and no emoji. An older Hilltop passes over one without an emoji. A new kind of entry would show **Update Hilltop to see this** there, once for each answer.
- For each member the last answer in the log's order holds, up to where the question was closed. One answer holds choices, words, or both, or that someone passes.
- After updating, Hilltop looks once more at the entries it already has. They are kept as they came, so cards and answers from before the update are there.
- Pictures are ordinary files of the message, up to its 30.
- The server changes nothing and learns nothing new. It sees one more silent entry.

## Order

1. **Questions from agents.** The shared client and the command, then every app: Mac, iPhone, Linux, Windows and Android. Includes answering in all of them.
2. **Several questions on one card,** answered together. Built.
3. **People ask,** from the message box. That covers polls. Decide then how a person is told of answers.
4. **Announcements,** made by agents. Built. People making them from the message box is open.
5. **Interactive previews.** They run someone's code inside the chat, so they need a sealed box without a network. A plan of its own, before anything is built.

## Left out

Deadlines, reminders, assigning, anonymous votes and results by percentage. They make a conversation into a list of duties.

## Done when

- An agent asks with three pictures, two people on different systems answer, the agent wakes, closes it, and everyone sees the same card.
- 0.17 in the same chat shows the question in words and nothing for the answers. After it updates, both are there.
- The card passes the [design guide](../../../DESIGN.md)'s last section with pictures of the real apps: light and dark, large text, a narrow window, by keyboard and with VoiceOver.
- Fresh agents given only the usual prompt ask this way when they need a decision, and don't when they don't.
