# Storage: where the .zip archives live

**App archives live on GitHub Releases, in this repo**, on a release tagged
`app-files`. The store site itself stays on Cloudflare Pages. It is free, needs
no card, and takes files up to 2 GB.

- `qstore ship` uploads the new archive and checks its SHA-256 *before* pushing,
  so the store never lists a download that is not there.
- Each release in `registry/` records where its archive went as `assetTag`.
- A Mac with no GitHub sign-in that can upload sends the archive through git
  instead, and CI uploads it. That route is limited to 100 MB.
- A file already on GitHub is never replaced. Republishing a version with
  different contents uploads it under a new name.
- One GitHub release holds 1,000 files. When it is full, `app-files-2` is started
  automatically. Nothing already published moves.
- Old `/downloads/...` links redirect to the new address.

This only works while the repo is **public**. Making it private would break
every install and update, because GitHub serves private files through links that
expire.

```bash
./bin/qstore storage          # what is configured, and does it work
./bin/qstore upload           # send anything not uploaded yet
./bin/qstore verify --remote  # download every archive and check it
```

The rest of this page is background: the limits, and the alternatives.

## Why not Cloudflare Pages alone

Cloudflare Pages rejects any single file over 25 MiB, and one oversized file
fails the deploy for the whole store. Separately, anything committed to git is
capped at 100 MB by GitHub.

## The fix: one config key

Artifact URLs are decoupled from the site URL. Set `artifactBaseUrl` in
`config.json` and archives are served from there instead:

```json
{
  "baseUrl": "https://qstore.pages.dev",
  "artifactBaseUrl": "https://artifacts.example.com/qstore"
}
```

That single key changes four things at once, all generated:

| | points at |
|---|---|
| Store download button | `artifactBaseUrl` |
| Sparkle appcast enclosure | `artifactBaseUrl` |
| `curl` installer's `URL=` | `artifactBaseUrl` |
| The installer script itself | still `baseUrl` — it is 3 KB |

It also stops copying the archives into `dist/`, so **the site host never sees a
file it would reject.** Nothing else in the pipeline changes: signing, checksums
and verification are identical.

`QSTORE_ARTIFACT_BASE_URL` overrides it, so CI can retarget without a commit.

## What a host has to provide

Only three things, but all three are non-negotiable:

1. **A stable, direct HTTPS URL to the raw file.** Not a preview page.
2. **No authentication and no expiring signed URLs.** Sparkle's updater and the
   `curl` installer fetch unattended, with no browser session and no cookie. A
   URL that expires works once and then silently stops delivering updates.
3. **Correct bytes, no HTML interstitial.**

That third point is what disqualifies most consumer file-sharing services.

## Options, ranked for this store

### 0. Cloudflare Pages alone, free, no card

Where the store was until December 2026. Free, no payment method, works from anywhere over
HTTPS. The only constraint is 25 MiB per file.

### 1. GitHub Releases on a public repo — in use

The only option that is genuinely free with **no payment method at all** and
still meets all three requirements above.

Release assets on a **public** repo are served from a permanent CDN URL with no
auth and no expiry — exactly what Sparkle needs. Up to 2 GB per file, and they
do not count against repo size.

```json
{
  "artifactStore": {
    "backend": "gh-release",
    "repo": "Amjadvk/qstore",
    "tag": "app-files"
  }
}
```

`artifactBaseUrl` is derived automatically from `repo` + `tag`, so there is
nothing else to fill in. All archives live as assets on one rolling release,
which keeps URLs in the `<base>/<filename>` shape the rest of the pipeline
expects.

```bash
./bin/qstore storage        # confirms the repo is public and reads work
./bin/qstore upload
./bin/qstore deploy
```

**The trade-off: anyone can download the archives.** That was already true, since
this repo and the site are both public. Never build secrets, credentials or
customer data into an app.

`qstore upload` and `qstore storage` both **refuse to run if the repo is not
public**, because assets on a private repo are served through expiring signed
URLs — installs and Sparkle updates would break in a way that looks fine from
the publisher's side.

### 2. Backblaze B2 — free tier, but needs a card

10 GB always free with unlimited free egress through Cloudflare. The blocker for
a strictly-no-payment setup: **making a bucket public requires a payment method
on file**, even though free-tier usage is not billed.

If a card is ever acceptable, this is the best option — no publicness trade-off
and a bigger ceiling. Config:

```json
{
  "artifactBaseUrl": "https://f005.backblazeb2.com/file/qstore-artifacts",
  "artifactStore": {
    "backend": "s3",
    "bucket": "qstore-artifacts",
    "endpoint": "https://s3.us-east-005.backblazeb2.com",
    "region": "us-east-005"
  }
}
```

Credentials go in the environment, **never** in `config.json`, which is
committed:

```bash
export QSTORE_S3_KEY_ID=...
export QSTORE_S3_APP_KEY=...
```

Restrict the application key to that one bucket with Read and Write only. Never
use the Master Application Key — it can delete every bucket in the account.

### 3. Cloudflare R2 — also needs a card

Same 10 GB free and zero egress, same CLI as deploys. R2 must be enabled once in
the dashboard, which runs through a checkout flow that wants a card on file.

- `backend: "r2-wrangler"` uses your existing wrangler OAuth session, no keys.
- `backend: "s3"` also works: endpoint
  `https://<account-id>.r2.cloudflarestorage.com`, region `auto`.

### 4. A Mac or NAS on the office network

Free, no card, effectively unlimited. But office Wi-Fi only, which is the
constraint that moved the store to Cloudflare in the first place.

### Not viable

Google Drive, Dropbox, OneDrive and similar consumer services fail requirement
1 or 2 above: virus-scan interstitials on large files, HTML wrapper pages,
expiring links, or rate limits that surface as random install failures. Do not
use them as the artifact host.

## Once storage is live: take artifacts out of git

Committing binaries *and* storing them in a bucket means every release is kept
twice, and the repo grows forever. Add this to `.gitignore`:

```
artifacts/*.zip
```

Nothing is lost. The registry JSON is the source of truth and records the
SHA-256 of every artifact, so `qstore verify` still proves integrity — it just
checks the bytes wherever they actually live.

No history rewrite is needed, and this is worth being clear about because it is
the usual reason people rush this decision. The expensive migration is *purging*
old blobs from history. We only need to stop **adding** new ones. Whatever is
already committed is small and can stay.

### Why not Git LFS

LFS looks like the obvious answer and is the wrong tool here, for three reasons
specific to this project:

1. **`git-lfs` is not installed on macOS by default** — not with the OS, not
   with Xcode Command Line Tools. Every contributor would need
   `brew install git-lfs` before they could publish.
2. **The failure mode if they forget is actively misleading.** Without git-lfs, a
   clone gets ~130-byte *pointer files* where the archives should be. `qstore
   verify` then hashes the pointer, the hash does not match, and it reports
   `sha256 MISMATCH - artifact was modified` — which reads as a tampering alert
   and sends someone hunting for a security incident that does not exist. CI
   hits the same wall: `actions/checkout` defaults to `lfs: false`.
3. **Bandwidth is metered on exactly the operations this workflow performs.**
   The free quota is 10 GiB storage and 10 GiB bandwidth per month, and
   bandwidth is consumed by *every clone and every CI checkout* that pulls LFS
   objects. On overage without a payment method, LFS is disabled until the next
   calendar month — so publishing stops mid-month.

The deeper problem is that LFS would have you paying bandwidth for the same
bytes twice: once out of LFS to sign in CI, once out of the CDN to users. Object
storage serves both from one place.

Keep running `./bin/qstore verify` wherever the artifacts live — it re-checks
every hash and signature.
