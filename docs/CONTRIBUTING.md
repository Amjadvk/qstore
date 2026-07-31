# Publishing your app to QStore

For QBurst developers who have built a Mac app and want colleagues to install it.

## First time

```bash
git clone <qstore-repo>
cd QStore
python3 -m pip install --user cryptography
```

You do not need the store's signing key — releases are signed by CI on merge.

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

The first time, it asks two questions — a one-line tagline and a category — then
packages the build, credits you as the publisher, and opens a pull request. Once
a maintainer merges it, CI signs, rebuilds and deploys, and your app appears in
the store.

Every later version is the same command. It recognises the app by its bundle id
and skips the questions.

Useful flags:

| | |
|---|---|
| `--notes CHANGELOG.md` | Release notes for the store page and Sparkle's update dialog |
| `--no-submit` | Package and register, but stop before the pull request |
| `--tagline` / `--category` | Answer the first-time questions inline |
| `--force` | Replace a release you already shipped |

You do **not** need the signing key. `ship` records the release unsigned and CI
signs it on merge, which is why there is only ever one copy of that key.

To flesh out your listing, edit `description` in `registry/my-app.json` — blank
lines become paragraphs on the store page. Write it for a colleague who has never
heard of the app: what it does, and when they would want it.

## Before your first release: wire up updates

Add Sparkle so you never have to ask people to reinstall — about ten lines, no
Apple account needed. See [SPARKLE.md](SPARKLE.md). Skipping this means every
future version needs a manual reinstall by every user, so it is worth the ten
minutes.

## Two files worth keeping next to your app

Both are optional, and both mean you stop retyping things at a prompt.

**`STORE.md`** — the store description. `ship` re-reads it every release, so the
copy stays current, and the card's one-liner is derived from its first sentence.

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

**Bump `CFBundleVersion` on every single release.** Sparkle compares that
integer, not `CFBundleShortVersionString`. Ship `2.0.0` with `CFBundleVersion`
still at `1` and nobody is offered the update — and you will not get an error,
just silence.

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
| App missing from the store after merge | It was unsigned and CI could not sign it — check the `QSTORE_PRIVATE_KEY` secret |
| `Set your git identity first` | Run the two `git config` commands above |
| Update never appears | `CFBundleVersion` didn't increase, or `SUFeedURL` is wrong |
| Sparkle: "update is improperly signed" | `SUPublicEDKey` doesn't match the store's key — check `./bin/qstore info` |
| Installer: "Checksum mismatch" | `dist/` is stale or half-deployed. Re-run `qstore build` and redeploy |
