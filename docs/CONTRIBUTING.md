# Publishing your app to QStore

For QBurst developers who have built a Mac app and want colleagues to install it.

## First time

```bash
git clone <qstore-repo>
cd QStore
python3 -m pip install --user cryptography
```

You need the store's signing key at `keys/sparkle_ed_private_key` — ask whoever
administers QStore. You also need push access to the repo, since publishing goes
live immediately.

Set your git identity if you have not already. This is how the store credits
you — there is no separate signup:

```bash
git config --global user.name "Your Name"
git config --global user.email "you@qburst.com"
```

`ship` refuses to run without a name, and warns without an email (colleagues
would have no way to contact you from the store page).

## Publishing

One command, pointed at your built `.app`:

```bash
./bin/qstore ship ~/path/to/My\ App.app
```

The first time you publish a given app it asks two things: a **description**
(what it does, when someone would want it) and a **category**. The one-liner on
the store card is derived from the description's first sentence, and you get a
chance to change it.

Every release after that is the same command — it recognises the app by its
bundle id and only asks **what changed**, for the release notes.

Then it packages, signs, credits you, pushes and deploys. **Your app is live
immediately**, usually within a minute. There is no approval step, which also
means nothing catches a bad build but you — test before you ship.

Useful flags:

| | |
|---|---|
| `--notes "..."` or `--notes FILE` | Release notes, skipping the prompt |
| `--description` / `--tagline` / `--category` | Answer the first-time questions inline |
| `--no-submit` | Package and register locally; publish nothing |
| `--pr` | Open a pull request for review instead of going live |
| `--force` | Replace a release you already shipped |

To change the store copy later without cutting a release:

```bash
./bin/qstore describe --app my-app --file STORE.md
```

## Before your first release: wire up updates

Add Sparkle so you never have to ask people to reinstall — about ten lines, no
Apple account needed. See [SPARKLE.md](SPARKLE.md). Skipping this means every
future version needs a manual reinstall by every user, so it is worth the ten
minutes.

## Two files worth keeping next to your app

Both are optional, and both mean you stop retyping things at a prompt.

**`STORE.md`** — the store description. `ship` re-reads it every release, so the
copy stays current, and the card's one-liner is derived from its first sentence.

If you would rather not keep files, both prompts open your `$EDITOR` (the same
one `git commit` uses), so paragraphs are easy to type. Save an empty file to
skip.

**`CHANGELOG.md`** — release notes. `ship` looks for the section matching the
version being published:

```markdown
# Changelog

## 1.3
- Adds dark mode
- Fixes a crash on launch

## 1.2
- Signing fix
```

Shipping 1.3 picks up those two bullets automatically. If there is no matching
section it falls back to an `## Unreleased` heading, and if there is neither it
asks you at the terminal.

Version matching is exact, so a `## 1.2` section is not used for 1.2.1.

## Where release notes show up

Two places, which is why they are worth writing:

- **The update prompt**, when Sparkle offers the new version. This is the only
  information someone has when deciding whether to update.
- **Version history** on the app's store page.

With no notes at all, the update prompt shows only a version number.

## Rules that will save you a bad afternoon

**`--force` is not how you publish an update.** It replaces the files of a
release that already exists. New installs get the new bytes, but **anyone
already running that build is never offered it**, because Sparkle compares
`CFBundleVersion` and it did not change. Use `--force` only to fix a release
nobody has installed yet.

To ship an update, raise the version in the app's own `Info.plist` (or wherever
your build sets it) and ship again. `ship` tells you the exact file and number
when it refuses.

**Two version numbers, and they do different jobs.**

- `CFBundleShortVersionString` — `1.3`. What people see.
- `CFBundleVersion` — a counter that must always increase. **This is the one
  Sparkle compares**, and it is not shown to users.

Ship `2.0.0` with `CFBundleVersion` still at `1` and nobody is offered the
update — with no error, just silence.

The reliable way to avoid tracking that counter is to derive it from the clock,
since time only moves forward:

```sh
APP_BUILD="${APP_BUILD:-$(date +%y%m%d%H%M)}"
```

Both example apps in this org do that, so releasing is just:

```bash
APP_VERSION=1.3 ./build.sh
./bin/qstore ship ~/path/to/My\ App.app
```

One number to decide, and it is the human-facing one.

**Test the install command before telling people.** Run it yourself on a second
Mac, or at least a second user account:

```bash
curl -fsSL http://<store>/i/my-app | sh
```

**Set `LSMinimumSystemVersion`** in your `Info.plist` if you use recent APIs.
QStore surfaces it as "Requires macOS 14.0+" and Sparkle won't offer an update
to a Mac that can't run it.

**Ship an icon.** QStore pulls the `.icns` out of your bundle automatically. With
no icon you get coloured initials, which look like a placeholder because they
are one.

## Why the install command instead of a download link

macOS tags browser downloads with `com.apple.quarantine`, and Gatekeeper then
blocks apps Apple hasn't notarized — sending users to System Settings. `curl`
doesn't apply that tag, so the install command sidesteps it entirely. The
download button on your app's page still works; it just costs the user one trip
through Privacy & Security.

Your build is still signed and verified — ad-hoc signed by `codesign`,
checksummed with SHA-256, and Ed25519-signed with the store's key. It just isn't
signed by *Apple*, which is what the $99/year buys.

## Troubleshooting

| Symptom | Cause |
|---|---|
| `already published` | Bump `CFBundleVersion`, or pass `--force` to replace |
| App missing from the store | It was published unsigned — run `./bin/qstore sign` then `deploy` |
| `Set your git identity first` | Run the two `git config` commands above |
| Update never appears | `CFBundleVersion` didn't increase, or `SUFeedURL` is wrong |
| Sparkle: "update is improperly signed" | `SUPublicEDKey` doesn't match the store's key — check `./bin/qstore info` |
| Installer: "Checksum mismatch" | `dist/` is stale or half-deployed. Re-run `qstore build` and redeploy |
