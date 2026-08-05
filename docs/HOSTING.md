# Hosting

`dist/` is a plain static directory — no server, no database. Switching hosts
means changing `baseUrl` in `config.json` and rebuilding.

**Default: Cloudflare Pages.** Free, HTTPS included, unlimited bandwidth, and it
works from anywhere rather than only on the office Wi-Fi.

---

## Cloudflare Pages

One-time setup:

```bash
npx wrangler login
```

That opens a browser and asks you to authorise Wrangler against your Cloudflare
account. Then:

```bash
./bin/qstore deploy
```

which builds `dist/` and pushes it to a Pages project called `qstore`
(`--project qstore` to change it). It prints the live URLs and warns you if they
do not match `baseUrl`.

### Getting `baseUrl` right — do this before telling anyone

Pages appends a suffix if the project name is already taken, so the real URL is
not always `qstore.pages.dev`. It matters because `baseUrl` is compiled into
every install command and every appcast enclosure:

1. `./bin/qstore deploy`
2. Read the production URL it prints.
3. Put that in `config.json` as `baseUrl`.
4. `./bin/qstore deploy` again.

Skip this and the store loads fine while every install command points at the
wrong host — which looks like a broken store, not a config typo.

### The 25 MB limit

Pages rejects individual files over **25 MB**, and most `.app` archives exceed
that. Put the site on Pages and the binaries on **R2** (10 GB free, no egress
charges):

```bash
npx wrangler r2 bucket create qstore
```

Upload each artifact and point `baseUrl` at the bucket's public URL. The appcast
enclosures follow automatically, since they are generated from `baseUrl`.

Until an app crosses 25 MB, plain Pages is fine — the demo app is 11 KB.

### Access control

Cloudflare Access (Zero Trust, free up to 50 users) can gate the store on your
`@qburst.com` Google Workspace identity.

One caveat worth understanding before you turn it on: Access authenticates with a
**browser cookie**, and Sparkle's update downloader has no cookie. Gating
everything silently breaks in-app updates — apps will simply stop finding
updates, with no error anyone will notice for weeks.

The workable split is to gate the **store UI** and leave the artifact and appcast
URLs ungated but unguessable. Decide it deliberately.

### Download counts

The only part of the store that is not static. `functions/` holds two endpoints
backed by a Workers KV namespace, bound in `wrangler.toml`:

| | |
|---|---|
| `POST /count/<app-id>` | someone pressed a download button; returns the new total |
| `GET /counts` | `{"<app-id>": n}` for every app, for rendering |

Both the website and the QStore app call these. Free tier covers it many times
over — a namespace needs no payment method, unlike R2.

**What the number counts: button presses.** Not unique people, and not
successful installs. There is no per-machine identity, so a retry after a failed
download counts twice. That is a deliberate trade: the honest alternative needs a
machine id written to every user's disk, and this figure is not worth that.

Sparkle updates can never inflate it, since an update is a background download
with no button. The QStore app additionally checks the disk before counting, so
pressing *Update* is not recorded as a download.

The displayed figure is `downloadSeed + live count`:

```json
"downloadSeed": 12
```

Set that per app in `registry/<id>.json`. It exists because counting started long
after the store did — it is the pre-counter total, it lives in git so it is
editable and reviewable, and it means emptying the KV namespace loses only the
clicks since. Both halves are optional; an app with neither shows no number
rather than a zero.

Two consistency details worth knowing before you doubt the numbers:

- `GET /counts` lags a write by roughly 15 seconds, because KV's `list` is
  eventually consistent. Both clients bump their own display immediately so the
  press feels recorded, then reconcile.
- The increment is a read-modify-write, so two clicks in the same instant can
  lose one. At team scale that is cheaper than being correct.

---

## Alternative: GitHub Pages + Releases

Free HTTPS, and you already have the org.

The blocker: **private-repo release assets are served via short-lived signed
URLs**, which cannot be baked into a static appcast. So either the repo is
public — binaries readable by anyone with the URL — or in-app updates do not
work. For internal tools that is usually the dealbreaker.

Workable variant: public repo for the site and appcasts, R2 for the binaries.

---

## Alternative: a Mac on the office Wi-Fi

Still supported, and useful for testing before you deploy:

```bash
./bin/qstore serve --lan
```

Prints this Mac's LAN address and builds the install commands against it.

Good for a quick trial. Three things make it a poor permanent home:

- **DHCP will change the IP**, breaking every `SUFeedURL` already compiled into
  a shipped app. A DHCP reservation or an internal DNS name avoids this.
- **Nothing works off-site.** No VPN, no store, no updates.
- **Plain HTTP forces an App Transport Security exception** with a hard-coded IP
  into every app you build — see
  [SPARKLE.md](SPARKLE.md#notes-and-gotchas).

`python -m http.server` is also a development server: single-threaded, no TLS,
no logs. If you do keep a LAN host, put Caddy in front and get HTTPS for free:

```bash
caddy file-server --root dist --domain apps.qburst.internal
```

### Surviving a reboot

```xml
<!-- ~/Library/LaunchAgents/com.qburst.qstore.plist -->
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>            <string>com.qburst.qstore</string>
    <key>WorkingDirectory</key> <string>/Users/shared/QStore/dist</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/python3</string>
        <string>-m</string>
        <string>http.server</string>
        <string>8000</string>
    </array>
    <key>RunAtLoad</key> <true/>
    <key>KeepAlive</key> <true/>
</dict>
</plist>
```

```bash
launchctl load ~/Library/LaunchAgents/com.qburst.qstore.plist
```

---

## Comparison

| | Cloudflare Pages | Pages + R2 | GitHub Pages + Releases | LAN Mac |
|---|---|---|---|---|
| Cost | none | none | none | none |
| HTTPS | yes | yes | yes | manual (Caddy) |
| Works off-site | yes | yes | yes | no |
| Binaries stay private | unguessable URLs | unguessable URLs | public repo only | yes |
| Size limit | 25 MB/file | 10 GB free | 2 GB/asset | disk |
| Survives an IP change | yes | yes | yes | with DNS |
| Setup | minutes | ~an hour | ~an hour | minutes |

---

## Whichever you pick

- **Commit `registry/` and `artifacts/`.** The registry is the source of truth
  and its diffs are the record of who published what. Git LFS once artifacts
  pass a few hundred MB.
- **Never commit `keys/`.** Already gitignored. Back it up in a shared password
  manager.
- **Run `./bin/qstore verify` on a schedule.** It re-checks every artifact's
  hash and signature, catching a corrupted or swapped file before a colleague
  installs it.
