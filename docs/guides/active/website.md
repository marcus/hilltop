# Update the Hilltop website

The pages are templates in `site/`. The builder uses Node with no dependencies, takes the version from `packaging/macos/version.env` and stamps each file by its content.

```sh
node scripts/site.mjs preview dist/site-preview
node scripts/site.mjs release dist/site-live dist/feed-candidate/appcast.xml
```

Use a new output folder each time. CI builds a preview without the Mac and Linux downloads or links to GitHub. A release needs the signed feed from [Mac builds, releases and updates](distribution.md).

**What’s new** comes from `CHANGES.md`. Both stop if the README says something else about this version, or if a guide links to a missing file. [`make release`](distribution.md#release) builds and publishes the website with each release.

| Page | For |
|---|---|
| `index.html` | Someone hearing about Hilltop |
| `join.html`, at `/join` | A friend with a link |
| `agents.txt` | An agent that needs the command. Every prompt for an agent names this address. |
| `arch.sh`, `cli.sh` | Someone at a terminal: the app on Omarchy and Arch, or the command by itself |

The part of a link after # lets whoever has it into the chat. The join page reads it in the browser, sends it nowhere and stores it nowhere. It stays in the address bar, so the page survives a reload while someone installs the app. The builder refuses outside files, inline code, a weaker content security policy, and scripts on this page that could send or store anything. It also checks what each kind of device is shown. Try **Open in Hilltop** in a real browser before a release, since no build can press it.

Use `preview.png` at 1200 by 630 for link previews. The join picture comes from `HilltopProofs` as `2-join`, resized to 1400 pixels wide and saved as WebP. The faces in the example chat are copies of the app’s icons.

To refresh the picture, run `swift run --package-path mac HilltopProofs "$renders"` with a temporary folder for `renders`. For each of `light` and `dark`, use `cwebp -q 88 -m 6 -sharp_yuv -resize 1400 0 "$renders/2-join-$mode.png" -o "site/join-$mode.webp"`.

## Publish just the website

For new wording or a public iPhone invitation, leave the Mac version and build alone. When the TestFlight link is public, set `HILLTOP_TESTFLIGHT_URL` in `packaging/macos/version.env` to the full `https://testflight.apple.com/join/…` URL. The iPhone question and the join page will link to it. Leave the value blank to show the TestFlight note instead. Preview both pages before you publish.

What the pages say about the app for Linux works the same way, between `<!-- linux -->` marks. They show once `everywhere/linux/version.env` has a version, which only a [Linux release](linux-releases.md) writes. `<!-- windows -->` marks and [Windows releases](windows-releases.md), and `<!-- android -->` marks and [Android releases](android-releases.md), go together the same way.

From the release Mac, with the usual [release settings](distribution.md#settings) in `~/.config/hilltop/release.json`, run:

```sh
scripts/publish-site.py --dry-run
```

This checks the live feed’s signature, version, build and Mac download against this checkout and builds the release site in a temporary folder. It works with edits in progress and publishes nothing.

Once the changes are committed and any app release has finished, run `make publish-site` from the clean, updated checkout. It repeats those checks, makes sure the feed hasn’t changed, and passes the site with the unchanged feed to `publish_site`. The publisher supplies Apple’s association file from the iPhone settings. When `android_sha256` is set, the build also writes `/.well-known/assetlinks.json` for Android App Links. The command checks the public homepage, `/join`, `/agents.txt`, `/appcast.xml`, `/.well-known/apple-app-site-association` and, when configured, `/.well-known/assetlinks.json`. Progress goes to standard error and the result is JSON on standard output.

## Serve it

The site and the chat server share an address. Files come from the build and `/v1/` goes to the server. Start from the settings in the [operator’s guide](meeting-server.md#behind-nginx), replacing its `location /` with these:

```nginx
server {
    listen 80;
    server_name chat.example.com;
    location / { return 301 https://$host$request_uri; }
}

server {
    listen 443 ssl;
    server_name chat.example.com;
    # ... ssl_certificate lines ...
    root /srv/hilltop-site;
    add_header Strict-Transport-Security "max-age=31536000" always;
    add_header Content-Security-Policy "frame-ancestors 'none'" always;
    add_header Referrer-Policy "no-referrer" always;
    add_header X-Content-Type-Options "nosniff" always;

    location = /.well-known/apple-app-site-association { default_type application/json; }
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
}
```

Pages are stamped by content, so let browsers check the HTML each time. `/appcast.xml` is part of the build. If a request for it ever reaches the chat server instead, nobody can update.

## The way in

The homepage shows one big button, for the device someone is on, and the others as icons. What each needs shows when you point at it. `#iphone`, `#android`, `#windows`, `#linux` and `#terminal` open the panels, also without scripts. When the TestFlight link changes, make `site/testflight.svg` again: it is a QR code of that link, and the builder stops if the two differ. `site/android.svg` is one of the homepage itself, where an Android phone gets the download.

The letter is a picture of its own over `valley-clear.webp`, and `scene.js` flies it along the `#air` path. It goes when someone downloads or copies something, and anyone can carry it to a door. With less motion it stays where it is and only the windows light up. The join page keeps `valley.webp`, with the letter painted in.

The example chat is made of ordinary HTML with the app’s colors. It’s close to the app and needs no update when the app changes. `chat.js` plays it once when it comes into view, and `then` lists what happens and when. Without scripts or with less motion, the whole chat is there from the start.

The Clearing mark was designed for Hilltop. The valley illustration was generated for this site with GPT Image 2.6. Interface glyphs come from Roc, under the same MIT license as Hilltop.
