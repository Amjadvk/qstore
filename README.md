# QStore

An internal Mac app store for QBurst. Colleagues publish the apps they build;
everyone else installs them and gets in-app updates afterwards.

Runs on **zero paid services**. No Apple Developer Program membership, no
hosting bill, no login system to operate.

```
npx wrangler login && ./bin/qstore deploy
```

---

## The one thing worth understanding

macOS will normally refuse to open an app that Apple has not notarized, sending
the user to **System Settings › Privacy & Security › Open Anyway**. Notarization
needs a $99/year Developer ID.

That refusal is not triggered by the app being unsigned. It is triggered by the
`com.apple.quarantine` attribute, which macOS attaches to files downloaded **by
a browser**. `curl` does not attach it.

So QStore gives every app a `curl`-based install command. The app arrives
without the quarantine tag, and macOS opens it on the first double-click with no
prompt at all. Verified on this machine:

```
spctl -a -vv HelloQStore.app   ->  rejected        (not notarized, as expected)
open HelloQStore.app           ->  launches        (no prompt, no Settings trip)
```

Security is not skipped, just relocated. Every release is signed with the
store's own **Ed25519** key and pinned by SHA-256:

- the installer verifies the checksum before writing to `/Applications`
- Sparkle verifies the Ed25519 signature before applying any in-app update

A tampered artifact is rejected in both paths.

---

## Setup, once for the whole store

```bash
./bin/qstore keygen
```

This writes `keys/sparkle_ed_private_key` (mode 600, gitignored) and prints the
public key. Put that public key in every app's `Info.plist` as `SUPublicEDKey`.

**Back the private key up in a shared password manager.** If it is lost, every
already-installed app stops accepting updates and needs a manual reinstall.

Then deploy, and set `baseUrl` in [`config.json`](config.json) to whatever URL
Cloudflare hands back:

```bash
npx wrangler login      # once, opens a browser
./bin/qstore deploy     # prints the live URL
```

`baseUrl` is compiled into every install command and appcast URL, so it has to
match the real address before you share the store. `QSTORE_BASE_URL` overrides
it, letting CI retarget without a commit. See
[docs/HOSTING.md](docs/HOSTING.md).

---

## Publishing an app

One command, pointed at a built `.app`:

```bash
./bin/qstore ship ~/build/QB\ Notes.app
```

It reads the name, version and bundle id out of the bundle, asks two questions
the first time (tagline, category), then does the whole chain:

| Step | What happens | Why |
|---|---|---|
| Ad-hoc sign | `codesign --sign -` with hardened runtime | Free, never expires, and **required** for arm64 code to execute at all |
| Archive | `ditto -c -k --sequesterRsrc --keepParent` | The only archiver that preserves symlinks and signatures inside a `.app` |
| Checksum | SHA-256 | Pinned into the installer |
| Sign | Ed25519 over the archive | What Sparkle checks; replaces Apple notarization as the trust anchor |
| Icon | Extracts `.icns`, renders a 256px PNG | Store listing artwork, best effort |
| Credit | Records your git identity as publisher | Attribution without a signup form |
| Submit | Opens a pull request | Review before a binary reaches anyone's Mac |

Shipping a later version is the same command — it recognises the app and skips
the questions. Add `--no-submit` to stop before the pull request, or `--notes
CHANGELOG.md` to attach release notes.

If you do not have the signing key, `ship` records the release unsigned and CI
signs it on merge. That is the normal path for contributors: **the key lives in
one place, not on every laptop.**

## Commands

| | |
|---|---|
| `qstore keygen` | Create the signing keypair. Once, ever. |
| `qstore ship <bundle>` | **The one you want.** Package, register, credit, open a PR. |
| `qstore sign` | Sign releases still awaiting a signature (maintainer/CI). |
| `qstore new <id>` | Scaffold a registry entry by hand. |
| `qstore publish` | Package and register without submitting. |
| `qstore submit` | Open a pull request for an already-published release. |
| `qstore upload` | Push archives to the bucket serving them. |
| `qstore storage` | Check artifact store config, keys and public reads. |
| `qstore deploy` | Build and deploy to Cloudflare Pages. |
| `qstore build` | Regenerate `dist/`. |
| `qstore serve --lan` | Serve locally on this Mac's Wi-Fi address, for testing. |
| `qstore verify` | Re-check every artifact's hash and signature. |
| `qstore info` | Show config, public key, registry summary. |

---

## How colleagues contribute

Anyone can publish, and there is no account system to run — identity comes from
git and GitHub, which everyone already has. Each contributor, once:

```bash
git config --global user.name "Their Name"
git config --global user.email "them@qburst.com"
```

Then, per release:

```bash
./bin/qstore ship ~/build/Their\ App.app
```

`ship` reads that git identity, so names are captured without anyone typing them
into a form. Every release records its publisher, and the store shows the author
on each app plus the publisher against each version in its history.

Submission is a pull request rather than an upload button, and that is a
deliberate security choice — the reasoning, including why the signing key must
never sit on an upload endpoint, is in
[docs/SUBMITTING.md](docs/SUBMITTING.md).

## Layout

```
config.json            store name, base URL, categories
registry/<id>.json     source of truth: app metadata + release history
artifacts/             published .zip archives
keys/                  Ed25519 signing key            (gitignored)
site/                  store front end (vanilla HTML/CSS/JS)
templates/install.sh   the curl-able installer template
dist/                  generated output - deploy this  (gitignored)
examples/HelloQStore/  minimal AppKit app that exercises the pipeline
docs/                  Sparkle integration, hosting, contributing
```

`dist/` is a plain static directory. Nothing server-side, no database. It
deploys unchanged to a Mac on the LAN, GitHub Pages, Cloudflare Pages, or R2 —
so the hosting choice stays reversible.

---

## Next steps

1. **[docs/SPARKLE.md](docs/SPARKLE.md)** — wire in-app updates into an app.
   Roughly ten lines, no Apple account.
2. **[docs/HOSTING.md](docs/HOSTING.md)** — Cloudflare Pages, R2, and the
   trade-offs of each alternative.
3. **[docs/STORAGE.md](docs/STORAGE.md)** — the 25 MiB per-file limit that real
   apps hit, and how to serve archives from object storage instead.
4. **[docs/SUBMITTING.md](docs/SUBMITTING.md)** — how contribution and identity
   work, and why there is no upload button.
5. **[docs/CONTRIBUTING.md](docs/CONTRIBUTING.md)** — hand this to colleagues
   who want to publish.

## Theming

The palette lives in `config.json` under `theme` and is compiled to
`dist/theme.css` on every build. `store.css` carries the same values as
fallbacks, so the page still renders if `theme.css` is missing.

**The store is dark only.** It deliberately does not follow the viewer's system
appearance, and `color-scheme: dark` is set so native chrome matches.

Colours are derived from `Logo/Dark.png` — the brand red sampled out of the
artwork is `#F81D21`, with `#CC0D14` as its darker gradient stop.

Three notes on why particular values were picked, so a future edit does not
quietly break accessibility:

- **`accentFill` (`#E8171B`) is slightly darker than the brand red.** White on
  the true `#F81D21` is 4.05:1 and fails WCAG AA; at `#E8171B` it reaches
  4.60:1. The logo mark itself still uses the exact brand red, since it carries
  no text.
- **`accent` (`#FA3F3F`) is lighter than the brand red.** It is used for link
  and label *text*, where the brand red only manages 4.42:1 against a panel.
- **`accentBright` (`#F81D21`) is decorative only** — gradients and glows,
  never behind text.

Every foreground/background pair in the UI has been checked; all 12 pass AA.

### Type

Inter and JetBrains Mono, both variable, both **self-hosted** in
`site/assets/fonts` (~86 KB total) so the store still makes zero third-party
requests at runtime. Inter is tracked in at display sizes (`-.022em`) and out on
uppercase labels (`.105em`) — untracked Inter is what reads as a default.

### Assets and caching

`site/assets` is copied to `dist` on build. `store.css`, `theme.css` and
`store.js` are referenced with a content-hash query (`?v=…`), so a redeploy can
never leave a colleague on a stale cached script, while unchanged files stay
cached.

## Requirements

macOS, Python 3.9+, and the `cryptography` package:

```bash
python3 -m pip install --user cryptography
```

Xcode Command Line Tools supply `codesign`, `ditto` and `sips`.

## The limits of not paying Apple

Being honest about what the $99 would have bought:

- **Entitlements needing a real Team ID are unavailable**: iCloud/CloudKit, Push
  Notifications, App Groups, keychain sharing between apps, Sign in with Apple,
  Network Extensions, DriverKit. Everything local — files, networking,
  `UserDefaults`, an app's own keychain items — works fine. If one app needs
  iCloud sync, that app is the exception, not the store.
- **Direct browser downloads still prompt once.** The store shows a Download
  button next to the install command; only the command avoids the prompt.
- **These apps cannot credibly be distributed outside QBurst.** Which is the
  point.
