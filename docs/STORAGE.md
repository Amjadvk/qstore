# Storage: where the .zip archives live

The store site is tiny — around 350 KB including fonts and the logo. The app
archives are the only thing that grows, and they are the only thing that runs
into a limit.

## The limit you will actually hit

**Cloudflare Pages rejects any single file over 25 MiB.** From their docs: *"The
maximum file size for a single Cloudflare Pages site asset is 25 MiB."*

Most real `.app` bundles are 20–150 MB, so this bites on your first real app,
not later. There is no total-storage cap to worry about — Pages does not publish
one, and the file *count* cap (20,000 on the free plan) is thousands of releases
away.

There is a second, independent ceiling: `artifacts/` is committed to git, and
**GitHub hard-rejects any file over 100 MB**, with repo size warnings past 1 GB.

`qstore publish` warns as soon as an archive crosses 25 MiB, rather than letting
you discover it as an opaque deploy failure.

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

### 1. Backblaze B2 — recommended

10 GB always free, and **unlimited free egress through Cloudflare**, because B2
is in the Bandwidth Alliance. Since the store already sits on Cloudflare, that
makes downloads unmetered — the only real limit is the 10 GB of storage, about
100 releases of a 100 MB app.

**You have to do these two steps** — creating accounts and handling API keys are
not things this tooling does for you:

1. Sign up at [backblaze.com](https://www.backblaze.com/sign-up/cloud-storage)
   and create a **public** bucket, e.g. `qstore-artifacts`.
   Public matters: Sparkle and the `curl` installer fetch anonymously.
2. **App Keys → Add a New Application Key**, restricted to that bucket, with
   *Read and Write* access. Note the `keyID` and `applicationKey` — the secret
   is shown only once.

B2 then displays an **Endpoint** like `s3.us-west-004.backblazeb2.com`. The
`us-west-004` part is the region. Put both in `config.json`:

```json
{
  "artifactBaseUrl": "https://f004.backblazeb2.com/file/qstore-artifacts",
  "artifactStore": {
    "backend": "s3",
    "bucket": "qstore-artifacts",
    "endpoint": "https://s3.us-west-004.backblazeb2.com",
    "region": "us-west-004"
  }
}
```

The friendly download URL for a public B2 bucket is
`https://f<NNN>.backblazeb2.com/file/<bucket>` — B2 shows it on any uploaded
file's detail page. Use whatever it shows you rather than assembling it by hand.

Credentials go in the **environment, never in `config.json`** — that file is
committed, and a bucket key in git is a bucket key in everyone's clone:

```bash
export QSTORE_S3_KEY_ID=...
export QSTORE_S3_APP_KEY=...
```

Then check the whole setup before trusting it with a release:

```bash
./bin/qstore storage
```

That prints the resolved config, confirms the credentials reach the bucket, and
separately confirms **anonymous** reads work — which is a different question,
and the one that breaks installs and Sparkle updates if you get it wrong.

Finally:

```bash
./bin/qstore upload && ./bin/qstore deploy
```

`upload` skips objects already in the bucket, so re-running it after one new
release does not re-send the back catalogue.

### 2. Cloudflare R2

Same 10 GB free and zero egress, same CLI you already use for deploys. The
catch for a strictly-no-cost setup: R2 has to be enabled once in the dashboard,
and that runs through a checkout flow which generally wants a card on file —
even though usage inside the free tier is not billed.

Two ways to use it:

- **`backend: "r2-wrangler"`** — uploads through your existing `wrangler` OAuth
  session, so there are no keys to manage at all.
- **`backend: "s3"`** — R2 also speaks the S3 API. Endpoint is
  `https://<account-id>.r2.cloudflarestorage.com` and region is `auto`.

### 3. GitHub Releases — free, but read the caveat

Release assets allow up to 2 GB per file and do not count against repo size.
The catch is decisive: **private-repo release assets are served through
short-lived signed URLs**, which cannot be baked into a static appcast. So
either the repo is public — anyone with the URL can download your internal
apps — or in-app updates break. For internal tools that is usually the
dealbreaker.

### 4. A Mac or NAS on the office network

Free and effectively unlimited. But it only works on the office Wi-Fi, which is
the constraint that moved the store to Cloudflare in the first place. Reasonable
as a large-file overflow if most people are in the office.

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
