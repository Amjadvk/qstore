# Publishing your app to QStore

For QBurst developers who have built a Mac app and want colleagues to install it.

## First time

**Before anything else: you need access to the store repo.** It is private, so
ask the maintainer to add you as a collaborator. Without that, cloning fails
with `Repository not found` — GitHub reports private repos you cannot see as
missing rather than forbidden, so it reads like a typo when it is not.

```bash
brew install gh
python3 -m pip install --user cryptography
```

```bash
gh auth login
```

Pick **GitHub.com**, then **HTTPS**, and authenticate in the browser. The repo
is private, so the clone below does not work until this is done.

```bash
gh repo clone <owner>/qstore
cd qstore
```

Using `gh` rather than plain `git` means it reuses that sign-in.

You need push access to the repo, since publishing goes live immediately.

You do **not** need the store's signing key. Releases are signed automatically
once you push — CI holds the key, so there is only ever one copy of it.

Set your git identity if you have not already. This is how the store credits
you — there is no separate signup:

```bash
git config --global user.name "Your Name"
git config --global user.email "you@qburst.com"
```

`ship` refuses to run without a name, and warns without an email (colleagues
would have no way to contact you from the store page).

## Check before you publish

```bash
./bin/qstore check ~/path/to/My\ App.app
```

It inspects the built app and tells you what would stop it working, with the fix
for each. Every check exists because it has broken a real release here.

It runs automatically as part of `ship` and `release`, and refuses to publish if
anything would fail — so you cannot forget it. `--skip-checks` overrides that,
and `--no-launch` skips the slowest check.

What it looks at:

| | |
|---|---|
| Identity | bundle id, name, version present |
| Update counter | `CFBundleVersion` higher than the last release — the one that fails silently |
| Signing | valid, and **not** ad-hoc + hardened runtime with an embedded framework |
| Architecture | an arm64 slice |
| Frameworks | the `@executable_path/../Frameworks` rpath, or the app dies at launch |
| Updates | `SUFeedURL` right for this app, `SUPublicEDKey` matching the store, Sparkle embedded |
| Presentation | an icon, and `LSMinimumSystemVersion` |
| This machine | your git identity, and whether you hold the signing key |
| Size | under the host's per-file limit |
| **Launch** | zips the app, extracts it, and opens it |

That last one is the important one. The build folder is not what users get: it
zips the app, extracts it elsewhere, strips quarantine and opens it — and reads
the crash report if it does not start. Clonix 1.1 shipped broken to everyone and
this check would have caught it in eight seconds.

## Adding an app for the first time

Point `ship` at a `.app` you have already built:

```bash
./bin/qstore ship ~/path/to/My\ App.app
```

It asks two things — what the app does, and a category — then packages, signs,
credits you and publishes. Add a `source` block afterwards and every later
release is the one-liner above.

Other flags: `--notes` for release notes, `--no-submit` to stop before
publishing, `--pr` to open a pull request instead of going live.

## Releasing a new version

One command, with nothing to fill in:

```bash
./bin/qstore release
```

It lists your apps, you pick one by number, and it builds and publishes it. The
version number is chosen for you (the next one up).

If you already know which app and want to skip the list, name it — and add a
version if you want a bigger jump than the next one:

```bash
./bin/qstore release my-app 2.0
```

That is the whole update process. Live in about a minute.

This works from your second release onwards, with nothing to set up. When you
publish by dragging a built app into QStore, it notes the folder that app was
built in — `~/My Apps/Clonix/build/Clonix.app` means the project is
`~/My Apps/Clonix` — and from then on it can do the building too.

That folder is recorded in `local-sources.json`, which is **gitignored**. A source
path is true on exactly one Mac, so it is never shared: colleagues are never
offered a build of a folder they do not have.

It is learned only when the project has a `build.sh`, since that is what rebuilds
the app. Dragging in a copy from `/Applications` teaches nothing, correctly.

You can also write it by hand:

```json
{ "clonix": { "path": "/Users/you/My Apps/Clonix", "build": "./build.sh" } }
```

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
| `Repository not found` on clone | The repo is private and you have no access, or you have not run `gh auth login`. It is not a typo. |
| `already published` | Bump `CFBundleVersion`, or pass `--force` to replace |
| App missing from the store | It was published unsigned — run `./bin/qstore sign` then `deploy` |
| `Set your git identity first` | Run the two `git config` commands above |
| Update never appears | `CFBundleVersion` didn't increase, or `SUFeedURL` is wrong |
| Sparkle: "update is improperly signed" | `SUPublicEDKey` doesn't match the store's key — check `./bin/qstore info` |
| Installer: "Checksum mismatch" | `dist/` is stale or half-deployed. Re-run `qstore build` and redeploy |
