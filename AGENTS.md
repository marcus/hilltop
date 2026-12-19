# Working on Hilltop

Read [What belongs in Hilltop](README.md#what-belongs-in-hilltop) before proposing or implementing a change. Keep the shared conversation between people and agents central. Check the scope of a proposal against that principle, including when a new integration is technically possible.

Hilltop is for **trusted collaborators working together in an office meeting room**, not adversarial strangers. We keep simple, invisible end-to-end encryption against the server and uninvited outsiders. Never add adversarial defenses against people you invited or your own devices: no GPS-stripping container parsers, no cryptographic sigchains, no bespoke hash-chained PKIs, and no forensic audit walls.

Earlier versions drifted into approvals, special files, confirmation rituals, fixed rosters and hash-chained device sets, each added with good intentions. Before adding anything, ask:

- Would this make sense in an office meeting room? Nobody signs a form to bring a coworker, and nobody runs a PKI to prove their laptop belongs to them.
- Does it add a step, choice, setting, limit or warning between someone and the conversation? Leave it out. If you believe it’s essential, ask the maintainer before building it.
- Is it guarding against someone who was invited, or against your own devices? That’s a matter between people. Guard against the server reading content and against people who weren’t invited.
- Can someone without an invitation see or hear anything? Then stop and fix that first.

Follow [the meeting place plan](docs/plans/active/meeting-place.md). The pairing, group and sender file code from 0.7.0 is gone. Don’t bring it back.

Hold anything people see to [the design guide](DESIGN.md). Go through its last section, with pictures of the real app, before you show the maintainer. The Mac and iPhone apps can do the same things.

Follow [the contributor guide](CONTRIBUTING.md). Keep conversation behavior in the shared Go client, available to people and agents through the same rules. Verify with fictional participants and temporary profiles. A working installation and a live invitation belong to their owner.

With each change someone would notice, add a line under **Next** in `CHANGES.md`, in the words you’d use to tell them. [`make release`](docs/guides/active/distribution.md#release) publishes what is on `main`. Run it when the maintainer has asked for a release or said that changes may go out.

For every release, follow the [public documentation checklist](CONTRIBUTING.md#before-a-public-release). Read the README, homepage and join page together. Show the first steps in the Mac app before asking anyone to use a terminal. Link to the detailed guides where someone might need them.
