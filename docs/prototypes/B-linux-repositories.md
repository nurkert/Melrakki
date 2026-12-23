# Check B: hosting of the Linux repositories

**Question.** Is there a place for a signed apt and Flatpak repository that allows the expected size and traffic, at no or named cost, with rules quoted from its documentation, and that can run on a neutral domain?

**Verdict: go.** Host the signed repository data on **Cloudflare Pages** under a subdomain of the neutral domain. Leave the `.deb` files on **GitHub Releases** and reach them through one redirect rule. Expected cost: nothing beyond the domain.

All quotes were read on 2026-12-23.

## Expected size and traffic

- apt: 2 suites × 2 architectures × 40 to 60 MB = 160 to 240 MB for one version each. 1,000 downloads are 40 to 60 GB.
- Upper reference: the two `.deb` files of LocalSend v1.18.2, another Flutter app (24.7 MB each), were downloaded 147,985 times by today according to the GitHub API. That is about 3.6 TB for one version, most of it probably within the three months until the next one.

## Hosts compared

| Host | Limits, quoted | Fits? |
|---|---|---|
| [GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases) | "Each file included in a release must be under 2 GiB. There is no limit on the total size of a release, nor bandwidth usage." The [acceptable use policy](https://docs.github.com/en/site-policy/acceptable-use-policies/github-acceptable-use-policies) still allows throttling "significantly excessive" use | **Yes, for the `.deb` files.** No own domain |
| [GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits) | "no larger than 1 GB", "*soft* bandwidth limit of 100 GB per month" | Size yes, traffic no: about 2,000 downloads of 50 MB a month. We found no documented way to send an HTTP redirect, so the `.deb` files would have to be stored there |
| [Cloudflare Pages](https://developers.cloudflare.com/pages/platform/limits/) | "up to 20,000 files on the Free plan", "maximum file size for a single Cloudflare Pages site asset is 25 MiB", 2,000 static and 100 dynamic redirects; [requests to static assets](https://developers.cloudflare.com/pages/functions/pricing/) "are free and unlimited" | **Yes, for everything except the `.deb` files,** which are too large |
| [Cloudflare R2](https://developers.cloudflare.com/r2/pricing/) | Free: 10 GB-month, 1 million writes, 10 million reads a month; "There are no charges for egress". Above that, $0.0185 per GB-month for subscriptions from 2027-01-01 (until then $0.015) | Yes. Needs a [checkout](https://developers.cloudflare.com/r2/get-started/), and the domain must be a Cloudflare zone. `r2.dev` is "not intended for production usage" |
| [GitLab Pages](https://docs.gitlab.com/user/project/pages/) | "On GitLab.com, the maximum size is 1 GB" | Size yes; no traffic figure found |
| [Codeberg](https://docs.codeberg.org/getting-started/faq/) | More than "750 MiB for Git storage" or "1.5 GiB of packages, LFS and attachments" should be requested first | Too tight, and carried by donations |
| [Cloudsmith](https://docs.cloudsmith.com/open-source-hosting-policy) | Open source: "50GB of artifact data + 200GB of package delivery for free", attribution required | About 4,000 downloads of 50 MB. Flatpak and own domain on this plan not checked |
| [Hetzner Object Storage](https://www.hetzner.com/storage/object-storage/) | € 6.49 a month without VAT, including 1 TB storage and 1 TB egress; € 1.00 per further TB | Yes, paid. The paid way out |
| [Backblaze B2](https://www.backblaze.com/cloud-storage/pricing) | First 10 GB free; free egress up to 3 × stored data, then $0.01 per GB | Poor fit: little storage, much traffic |

**Why Pages and not R2 now:** a subdomain on Pages needs only a CNAME record: "it is not necessary for your site to be a Cloudflare zone" ([source](https://developers.cloudflare.com/pages/configuration/custom-domains/)). R2 needs the whole zone at Cloudflare, because the CNAME setup is ["only available to customers on a Business or Enterprise plan"](https://developers.cloudflare.com/dns/zone-setups/partial-setup/). Pages also publishes a complete site per deployment. R2 is the next step if a Flatpak object exceeds 25 MiB or Pages is refused.

**Risk:** Cloudflare's [service terms](https://www.cloudflare.com/service-specific-terms-application-services/) reserve the right to limit CDN use for "a disproportionate percentage of pictures, audio files, or other large files" without a paid service. The `.deb` files never pass through Cloudflare, but Flatpak objects do. The way out is to repoint the CNAME; installed clients notice nothing.

## Test

Apple M1 Max, macOS 27.0.1, colima with 4 CPUs (arm64), Docker 29.5.2. Images: `debian:trixie-20261123-slim`, `ubuntu:noble-20261120.1`, `ubuntu:resolute-20261123`, `node:26.14.0-trixie-slim`. Built with apt-utils 3.0.4 and GnuPG 2.4.7. Served by wrangler 4.172.1 (`pages dev`), Cloudflare's local emulation, over plain HTTP. As stand-in packages we used the public `gh` 2.59.0 and 2.60.0 `.deb` files on GitHub Releases, signed with a throwaway Ed25519 key.

| Step | Debian 13 (apt 3.0.4) | Ubuntu 24.04 (2.8.4) | Ubuntu 26.04 (3.2.1) |
|---|---|---|---|
| `apt update`, install arm64 through the redirect to GitHub | pass | pass | pass |
| Download the amd64 package through the same repository | pass | pass | pass |
| Switch stable to beta, upgrade 2.59.0 to 2.60.0, purge | pass | pass | pass |
| Refuse a wrong key, a changed `InRelease`, a changed index | pass | pass | pass |
| Refuse a different `.deb` behind the redirect | pass | pass | pass |

Flatpak 1.16.6 with OSTree 2025.2 on Debian 13, using the files of LocalSend 1.18.2 (88 MB unpacked, arm64) as a stand-in: one version takes 33 MB with static deltas; stable and beta with nearly identical content take 35 MB in 133 files. The largest file is 15.3 MB, from the 43.9 MB `libflutter_linux_gtk.so`, so it is below 25 MiB. A download from a plain static server took 14 requests. A wrong key and damaged signature data were refused.

## Layout for release 0.1.0

```
https://packages.<neutral domain>/
  _redirects                      /apt/pool/:tag/:file https://github.com/OWNER/REPO/releases/download/:tag/:file 302
  _headers                        /apt/dists/*/InRelease  ->  Cache-Control: no-cache
  apt/archive-keyring.pgp         binary public key
  apt/dists/{stable,beta}/        InRelease, Release, Release.gpg
      main/binary-{amd64,arm64}/  Packages, Packages.gz, by-hash/{SHA256,SHA512}/
  flatpak/                        OSTree repository, later
```

`Filename` in the index is `pool/<tag>/<file>`. The rule covers every later release, and a moved GitHub repository changes only this line. Users set up:

```
# /etc/apt/sources.list.d/<name>.sources, key in /etc/apt/keyrings/<name>.pgp
Types: deb
URIs: https://packages.<neutral domain>/apt
Suites: stable
Components: main
Architectures: amd64 arm64
Signed-By: /etc/apt/keyrings/<name>.pgp
```

If the domain does not exist in time, 0.1.0 ships only the `.deb` files with checksums. Never publish a `github.io`, `pages.dev` or GitHub address as the apt source: installed systems would keep it.

## Build and signing

Use **apt-ftparchive**: it is stateless, comes from Debian, and the output depends only on the `.deb` files. reprepro and aptly keep a database and manage a pool, which we do not need because the pool is on GitHub; neither was tested. Steps for a protected tag, after the `.deb` files are uploaded:

1. Download the current stable and beta `.deb` files from GitHub Releases into `pool/<tag>/` and compare them with the checksums of the build.
2. Per suite and architecture: `apt-ftparchive --arch $a packages pool/<tag>` to `Packages`, then `gzip -9kn`, then copy both files to `by-hash/SHA256/<hash>` and `by-hash/SHA512/<hash>`.
3. `apt-ftparchive -o APT::FTPArchive::Release::{Origin,Label,Suite,Codename,Architectures,Components}=… -o APT::FTPArchive::Release::Acquire-By-Hash=yes release dists/$suite`. Write to a file outside the folder first, then move it in.
4. `gpg --clearsign` to `InRelease`, `gpg --armor --detach-sign` to `Release.gpg`, in the protected environment with manual approval.
5. Install, update and remove from the built folder in clean containers. Fail if a file exceeds 25 MiB or there are more than 20,000 files. Then `wrangler pages deploy`.
6. Flatpak: `flatpak build-export --gpg-sign` per architecture and branch, then `flatpak build-update-repo --generate-static-deltas --prune --gpg-sign`. The `.flatpakrepo` file contains the public key.

## What the maintainer must create personally

- The neutral domain, and one CNAME record for `packages`.
- A Cloudflare account with two-factor sign-in, a Pages project, and an API token limited to Pages.
- An OpenPGP key only for apt and a second one for Flatpak, created on their own machine: primary key and revocation certificate offline in two places, only the signing subkey in the GitHub environment. The fingerprint goes on the website and into the README.
- The GitHub environment with themselves as required reviewer.

## Not tested

- A real Cloudflare deployment, the custom domain, HTTPS to our host, and real traffic. No account was used.
- Installation on an amd64 system; only index, redirect and hashes were checked there. Our own package does not exist yet.
- Signing with a subkey, key rollover, and a Flatpak app that starts.
- Whether GitHub throttles many downloads from one project. Its documentation names no figure.

## What the next stage must know

- **by-hash needs SHA512.** With only SHA256, all three apt versions asked for `by-hash/SHA512/…`, got 404 and fell back to the plain file. This works, but loses the protection against mixed versions.
- **File names:** GitHub ["renames asset filenames that have special characters"](https://docs.github.com/en/rest/releases/assets). Use `_0.2.0-beta.1_amd64.deb` as the file name and `0.2.0~beta1` as the package version, so that beta sorts before the release.
- **Never replace a published `.deb`.** The signed index holds its hash; apt then reports "File has unexpected size". Publish the release before the index, and delete no release the index still names.
- **Key file:** binary content needs `.pgp` or `.gpg`. apt 3.2.1 ignored a binary key named `.asc`.
- The beta suite must also contain every stable release, or beta users get stuck on an old beta.
- **No `Valid-Until` at first:** it would need regular signing without approval. The price is that someone who controls the host can withhold updates unnoticed, but cannot forge them.
- A new deployment removes the previous by-hash files. A client that is updating at that moment gets a 404 and succeeds next time; keeping the previous index files avoids this.
- Pages answers range requests with a full 200 response, so interrupted downloads from it start again.
- GitHub and Cloudflare see the IP addresses of users; the privacy policy must name both.
- `npx wrangler` failed in the container without a useful message on some runs; `npm install wrangler@<version>` and calling the binary worked.
