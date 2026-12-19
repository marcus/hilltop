# Update the Hilltop website

The pages are templates in `site/`. The builder uses Node with no dependencies, takes the version from `packaging/macos/version.env` and stamps each file by its content.

```sh
node scripts/site.mjs preview dist/site-preview
node scripts/site.mjs release dist/site-live dist/feed-candidate/appcast.xml
```

Use a new output folder each time. A preview has no downloads and no links to GitHub, and CI builds one. A release needs the signed feed from [Mac builds, releases and updates](distribution.md). For a change of words only, use the feed that is live now and leave the version alone.

**What’s new** comes from `CHANGES.md`. Both stop if the README says something else about this version, or if a guide links to a missing file. [`make release`](distribution.md#release) builds and publishes the website with each release.

| Page | For |
|---|---|
| `index.html` | Someone hearing about Hilltop |
| `join.html`, at `/join` | A friend with a link |
| `agents.txt` | An agent that needs the command. The prompt for an agent on another computer names this address. |
| `invite.html`, at `/invite/` | Someone opening a link from 0.7.0 |

The part of a link after # lets whoever has it into the chat. The join page reads it in the browser, sends it nowhere and stores it nowhere. It stays in the address bar, so the page survives a reload while someone installs the app. The builder refuses outside files, inline code, a weaker content security policy, and scripts on this page that could send or store anything. It also checks what each kind of device is shown. Try **Open in Hilltop** in a real browser before a release, since no build can press it.

Use `preview.png` at 1200 by 630 for link previews. The join picture comes from `HilltopProofs` as `2-join`, resized to 1400 pixels wide and saved as WebP. The faces in the example chat are copies of the app’s icons.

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

The Clearing mark was designed for Hilltop. The valley illustration was generated for this site with GPT Image 2.6. Interface glyphs come from Roc, under the same MIT license as Hilltop.
