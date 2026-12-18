# Update the Hilltop website

Two editions live here until the meeting place release. `site/` is the 0.7.0 site, which is live. `site/next/` is the new one. `README.next.md` is the new README.

## The switch

On release day, after `packaging/macos/version.env` has the new version:

```sh
git mv -f README.next.md README.md
```

That’s the whole change. While `README.next.md` exists, the builder makes the 0.7.0 site. Once it’s gone, the same commands make the new site and apply every release check to it. The new README and homepage say 0.8.0. If the release gets another number, the build stops until `README.md` agrees with `version.env`.

Look at the new site before then by adding `--next`. Its release layout needs no feed and can’t be published.

```sh
node scripts/site.mjs preview dist/site-next-preview --next
node scripts/site.mjs release dist/site-next-release --next
```

The old templates, `docs/guides/active/` pages for 0.7.0 and this section can go with the old code.

## The new edition

| Page | For |
|---|---|
| `index.html` | Someone hearing about Hilltop |
| `join.html`, at `/join` | A friend with a link |
| `agents.txt` | An agent that needs the command. The prompt for an agent on another computer names this address. |
| `invite.html`, at `/invite/` | Someone opening a link from 0.7.0 |

The part of a link after # lets whoever has it into the chat. The join page reads it in the browser, sends it nowhere and stores it nowhere. It stays in the address bar, so the page survives a reload while someone installs the app. The builder refuses outside files, inline code, a weaker content security policy, and scripts on this page that could send or store anything. It also checks what each kind of device is shown. Try **Open in Hilltop** in a real browser before a release, since no build can press it.

Use `preview.png` at 1200 by 630 for link previews. The join picture comes from `HilltopProofs` as `2-join`, resized to 1400 pixels wide and saved as WebP. The faces in the example chat are copies of the app’s icons.

### Serve it

The site and the chat server share an address. Files come from the build and `/v1/` goes to the server. Start from the settings in the [operator’s guide](meeting-server.md#behind-nginx), replacing its `location /` with these:

```nginx
root /srv/hilltop-site;
add_header Content-Security-Policy "frame-ancestors 'none'" always;
add_header Referrer-Policy "no-referrer" always;
add_header X-Content-Type-Options "nosniff" always;

location = /join { try_files /join/index.html =404; }
location / { try_files $uri $uri/index.html =404; }
location /v1/ {
    proxy_pass http://127.0.0.1:7460;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_buffering off;
    proxy_read_timeout 90s;
}
```

Pages are stamped by content, so let browsers check the HTML each time. `/appcast.xml` stays where it is.

## The 0.7.0 site

The homepage and invitation page share the conversation, the five privacy questions and the setup steps. Edit the templates in `site/`. The Mac app also bundles `site/valley.webp` for its invitation sheet. The static builder uses Node with no dependencies. It takes the version from `packaging/macos/version.env` and stamps local assets by content.

```sh
node scripts/site.mjs preview dist/site-preview
open dist/site-preview/index.html
```

Follow the [release checklist](../../../CONTRIBUTING.md#before-a-public-release) even for a patch. The preview build runs in CI. It checks the release summaries on both pages and in the README, the README’s guide paths and release link, and the download examples in the Linux and distribution guides against `packaging/macos/version.env`. Keep the two summary headings in `README.md` and `site/steps.html` specific to the release. The rest of the site uses the version from the builder. The release build also checks the links to the guides and release notes on both pages.

Use a new output directory for each build. Preview omits the download, cask, app launcher and source links. Check the invitation page, both appearances, the example replies and the copy controls. The browser keeps the [private link](invitation-links.md) fragment out of the HTTP request. The invitation page removes it from the address bar, keeps it in memory and copies the link only when asked. Reloading requires reopening the original link. Browser history, clipboard tools and messaging services may retain a copy. Never include analytics or third-party scripts on this page. **Copy link & open Hilltop** copies the link on a click and opens an empty sheet using `hilltop://open-invitation`. The guest chooses **Paste Invitation Link** to review the names and deadline. The Mac or Linux client previews the invitation locally.

Test the release layout using a temporary feed and synthetic invitation. Check that **Copy guest instructions** copies the public guide, the exact release link and setup steps without the private link. Check that **Copy prompt for my agent** contains no private input and includes the Mac guide. Only **Copy link & open Hilltop** may copy a private link. Check that no requests contain the fragment, no clipboard change occurs before a click, denial shows the manual copy instructions, and switching links replaces the previous input. Verify that the Mac package, [Linux binary and checksum](linux.md) are downloadable before deploying.

For a release, use the verified signed feed from [Mac builds and updates](distribution.md). For a copy-only change, use the current verified feed and leave the version alone.

```sh
node scripts/site.mjs release dist/site-live dist/feed-candidate/appcast.xml
```

Serve the complete output directory at the origin over HTTPS, including `/invite/` and the unchanged `/appcast.xml`. Keep the old directory for rollback. Check the published README and follow its release notes link. Verify both pages, the image used in link previews and the feed after switching. Check the direct GitHub download against the release checksum and cask before announcing it.

The Clearing mark and the Cedar Teal & Honey palette were designed for Hilltop. The valley illustration was generated for this site with GPT Image 2.6. Interface glyphs come from Roc, under the same MIT license as Hilltop.
