# 5 OpenID token with the bridges

**Question:** Do the WhatsApp, Signal, Telegram and Meta bridges accept a Matrix OpenID token at `whoami`, refuse wrong and expired ones, and list their login flows?

**Verdict: go**, with one correction to the plan: Meta is two bridges.

## Setup

`server/` (see its README) in colima on the development Mac: Synapse 1.167.1, PostgreSQL 17.11, mautrix bridges v0.2611.0 of 2026-11-16 (mautrix-go v0.33.0). Images pinned by digest. Synapse 1.167.1 is only six days old; 1.167.0 lacks fixes for five critical vulnerabilities. The bridges of December (v0.2612.0) were seven days old and announce no security fix, so November's are pinned.

## Measurements

`prototypes/server/test_openid.py`, 7 tests, all pass on a freshly created server. Every bridge is a subtest of its own, so a failure at one does not hide the others (`test_openid_reporting.py` checks this without a server). No account of any service was used.

| Criterion | WhatsApp | Signal | Telegram | Messenger | Instagram |
|---|---|---|---|---|---|
| Accepts `openid:` token at `whoami` | yes | yes | yes | yes | yes |
| Refuses a wrong token (401 `M_UNKNOWN_TOKEN`) | yes | yes | yes | yes | yes |
| Refuses another user's token | yes | yes | yes | yes | yes |
| Refuses an expired token it has not seen | yes | yes | yes | yes | yes |
| Login flows | `qr`, `phone` | `qr` | `phone`, `qr`, `bot`, `manual` | `facebook`, `messenger`, `messenger-lite`, `messenger-lite-android` | `android`, `instagram`, `instagram-password` |

Expiry was tested twice: automatically, by moving the end date in Synapse's database, and **once by hand**, with a token left alone for 62 minutes (Synapse issues them for 60). The manual check is not in the test file and was not repeated.

**Limit of "refuses expired":** a bridge that has checked a token once accepts it for another hour without asking again, also after it has expired (`matrixAuthCache` in mautrix-go; a test records this). A leaked token is therefore usable at such a bridge for up to about two hours, not one.

The reference server also starts all bridges with the encryption settings of section 3a; each logs "Generated new recovery key and self-signed bot device". Synapse reports `org.matrix.msc4140` (scheduled messages).

## Not tested

- Real logins, bridged rooms, backfill, double puppeting and encryption of bridged messages.
- The provisioning API over HTTPS. The reference server offers it on loopback only, without a reverse proxy.
- The maintainer's existing server.

## For the next stage

- Request: `GET /_matrix/provision/v3/whoami?user_id=<own ID>` with `Authorization: Bearer openid:<token>`. The query parameter is required. The token comes from `POST /_matrix/client/v3/user/{userId}/openid/request_token`.
- **Only v3 exists in the pinned version.** v4 answers 404 `M_UNRECOGNIZED`; it appears in mautrix-go v0.34.0 (December). The fallback in section 3 of the plan is needed from day one.
- **The bridge must reach the homeserver at a public address with a valid certificate.** It resolves the server name like a federated server (`.well-known`, SRV, port 8448) and refuses private, loopback and link-local addresses: `refusing to connect to 10.213.77.3`, reproduced with a private Docker network. There is no setting for it. A home server whose name resolves to a private address inside the network will reject every OpenID token. To the client this looks like a wrong token, so setup should name this cause. **Check it on the existing server before stage 2.**
- The endpoint is `/_matrix/federation/v1/openid/userinfo`. Synapse offers it with the listener resource `openid`, without opening federation.
- **Bridges write the token into their log** when a check fails (it is part of the logged URL). Our own rule "nothing logged" cannot cover that.
- Instagram is a separate program with its own bot (`@instagrambot`), ghosts, database and registration, in the image tag `ig-v…`. The image `meta` lists no Instagram flow. The bridge calls itself `facebook` in its registration and network ID.
- Telegram refuses its own sample API keys at start; any other value starts and lists flows.
- `POST /v3/backfill/{roomID}` exists but, read from the source, answers `M_UNRECOGNIZED` unless the homeserver supports inserting history. It does not replace the planned `history` addition.
- Sign-in limits in the reference server are raised: Synapse's default stopped the tests after a few sign-ins from one address.
