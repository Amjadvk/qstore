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

### 1. Cloudflare R2 — recommended

10 GB free storage, and **egress is free**, which is the part that normally
costs money elsewhere. Plus 1M Class A and 10M Class B operations/month, which
an internal store will never approach. Same account and same CLI you already use.

R2 has to be switched on once in the dashboard (**R2 → Enable**). Note that this
runs through a checkout flow that generally wants a card on file, even though
usage inside the free tier is not billed. Then:

```bash
npx wrangler r2 bucket create qstore-artifacts
```

Enable public access on the bucket (**Settings → Public access**), point
`artifactBaseUrl` at the `r2.dev` URL it gives you, then:

```bash
./bin/qstore upload && ./bin/qstore deploy
```

`upload` only sends archives the bucket does not already have, so re-running it
after one new release does not re-send the back catalogue.

**Ceiling:** ~100 releases of a 100 MB app, or ~250 of a 40 MB one, inside the
free 10 GB. Pruning old releases — you only need the latest plus one rollback —
makes that effectively unlimited.

### 2. Backblaze B2

10 GB free, and B2 is in the Bandwidth Alliance with Cloudflare, so serving it
through a Cloudflare domain makes egress free too. A good option if you want
more headroom than R2's free tier, or would rather not enable R2.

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

## Also worth doing once artifacts get large

Take `artifacts/` out of git, or move it to Git LFS. Once binaries live in
object storage, committing them as well means every release is stored twice and
the repo grows forever. The registry JSON is the source of truth and records the
SHA-256 of every artifact, so integrity is still verifiable without the bytes in
git.

Keep running `./bin/qstore verify` wherever the artifacts do live — it re-checks
every hash and signature.
