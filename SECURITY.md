# Reporting a problem privately

Use [GitHub’s private reporting form](https://github.com/marcus/hilltop/security/advisories/new) for issues involving access, message privacy or update integrity. Include the Hilltop version, your platform and what you expected to happen. Use a fresh synthetic conversation for examples.

What Hilltop doesn’t protect against is in [the privacy section of the guide](docs/guides/active/using-hilltop.md#privacy). One to know: when you invite someone by username, the server says which key belongs to that name. A dishonest server could give its own key, open the invitation and read that chat. A link you send privately doesn’t depend on the server for that, so it’s the stricter way in.

Keep private links, local state, message content and personal details out of reports and public issues.
