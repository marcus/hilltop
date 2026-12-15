# Update the Hilltop website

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
