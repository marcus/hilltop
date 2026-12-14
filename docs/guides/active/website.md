# Update the Hilltop website

The homepage and invitation page share the conversation, the five privacy questions and the setup steps. Edit the templates in `site/`. The Mac app also bundles `site/valley.webp` for its invitation sheet. The static builder uses Node with no dependencies. It takes the version from `packaging/macos/version.env` and stamps local assets by content.

```sh
node scripts/site.mjs preview dist/site-preview
open dist/site-preview/index.html
```

Use a new output directory for each build. Preview omits the download, cask, app launcher and source links. Check the invitation page, both appearances, the example replies and the copy controls. A visitor’s invitation never goes to the site. The release page can open Hilltop’s empty invitation sheet using `hilltop://open-invitation`. Users pick a file on their own Mac.

For a release, use the verified signed feed from [Mac builds and updates](distribution.md). For a copy-only change, use the current verified feed and leave the version alone.

```sh
node scripts/site.mjs release dist/site-live dist/feed-candidate/appcast.xml
```

Serve the complete output directory at the origin over HTTPS, including `/invite/` and the unchanged `/appcast.xml`. Keep the old directory for rollback. Verify both pages, the image used in link previews and the feed after switching. Check the direct GitHub download against the release checksum and cask before announcing it.

The Clearing mark and the Cedar Teal & Honey palette were designed for Hilltop. The valley illustration was generated for this site with GPT Image 2.6. Interface glyphs come from Roc, under the same MIT license as Hilltop.
