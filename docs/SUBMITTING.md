# How colleagues add their apps, and how we know who they are

You asked whether in-store submission needs authentication, and how to capture
contributor names. Here is the reasoning and what was built.

## Short answer

**No new authentication system.** Identity comes from git and GitHub, which
everyone already has. Names are captured automatically from `git config`, so
nobody types their name into a form.

`./bin/qstore ship ~/build/My.app` does everything: packages the build, credits
the publisher, and opens a pull request. A maintainer merges it, CI signs and
redeploys, and the app appears in the store with its author credited.

Contributors never hold the signing key. That is the point of splitting `ship`
from `sign`: one copy of the key, in CI, instead of one per laptop.

---

## Why not an upload button in the store?

That was the obvious reading of "add apps through the store itself", and it is
worth being explicit about why it is the wrong shape here. Three problems, in
increasing order of seriousness.

**1. The store is a static site.** No server, no database — that is why it costs
nothing to run. Accepting uploads means adding a backend. Doable on free tiers
(a Cloudflare Worker plus R2), but it turns a thing you deploy into a thing you
operate.

**2. It needs an account system.** Who may upload? A Worker has no idea who is
calling unless you build login, or put Cloudflare Access in front of it, or hand
out a shared token. A shared token means you can never tell who published what,
which defeats the attribution you asked for.

**3. The serious one: something has to hold the signing key.** Every release is
Ed25519-signed, and that signature is what lets an un-notarized app accept
updates safely. If a server signs whatever gets uploaded, then the private key
lives on that server, and *any* colleague who can upload can get *any* binary
signed with the store's key. Sparkle would then push that binary to every Mac
that has the app installed, as a trusted update.

That is a worse security position than having no signature at all, because the
signature is exactly what everyone downstream is relying on.

So signing stays where a human is: on a publisher's machine, or in CI behind a
review gate. Never on an endpoint that accepts uploads.

## Why a pull request is a good fit anyway

- **Authentication already exists.** GitHub knows who everyone is. Nothing to
  build, nothing to run, no passwords to reset.
- **Attribution is trustworthy.** The commit carries a git identity and the PR
  carries a GitHub account. Compare that to a name typed into a web form.
- **Review is the real safeguard.** What is being distributed is a binary that
  colleagues will run on their own Macs. The signature only proves the file did
  not change after signing — it says nothing about whether the app is safe. A
  person reading the diff is the actual control, and a PR is what makes that
  happen naturally.
- **The history is the audit log.** `git log registry/` answers "who shipped
  this, and when" permanently.

The store still has a **Publish an app** button. It shows the single `ship`
command rather than a file picker — the walkthrough, not the upload.

---

## How names are captured

`qstore ship` reads the publisher's git identity:

```bash
git config user.name    #  ->  "Amjad VK"
git config user.email   #  ->  "amjadk@qburst.com"
```

and records it on the release:

```json
{
  "version": "1.1.0",
  "publishedBy": "Amjad VK",
  "publishedByEmail": "amjadk@qburst.com"
}
```

This is the one thing every colleague must set up, once:

```bash
git config --global user.name "Their Name"
git config --global user.email "them@qburst.com"
```

`publish` refuses to run without a name, and warns if the email is missing
(without an email, the store cannot offer a contact link).

The first person to publish an app also becomes its recorded `author`, unless
`registry/<id>.json` already names one. Later releases by other people are
credited individually — so an app can have one author and several publishers,
which is what happens when someone covers a release while the author is away.

## Where this shows up in the store

- **App detail → Details**: the app's author.
- **App detail → Version history**: every release with its date and publisher.
- **Footer → Built by**: everyone who has shipped a release, what they shipped,
  and how many releases. Aggregated from release history rather than a
  hand-maintained list, so it cannot go stale.

Contact links use the recorded email, so `mailto:` works from the store page.

---

## If you later want real in-browser uploads

The safe version, should the PR flow ever become the bottleneck:

1. A Cloudflare Worker accepts uploads behind Cloudflare Access, so the
   uploader's `@qburst.com` identity is known and logged.
2. It writes the archive to R2 as **pending** and signs nothing.
3. A maintainer approves. CI — holding the private key as an encrypted secret —
   signs, updates the registry, and deploys.

Note what is preserved: the key never sits on the upload endpoint, and a human
still approves before anything reaches a colleague's Mac. If you drop either of
those, the signature stops meaning anything. The current PR flow gets you the
same guarantees with no infrastructure, which is why it is what is built.
