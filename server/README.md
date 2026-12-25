# <picture><source media="(prefers-color-scheme: dark)" srcset="../brand/headers/server-dark.svg"><img src="../brand/headers/server-light.svg" alt="Reference server" width="830"></picture><rp>Reference server</rp>

A complete local homeserver for tests: Synapse, PostgreSQL and the mautrix bridges for WhatsApp, Signal, Telegram, Messenger, Instagram, LinkedIn and Discord, with the settings that section 3a of the [plan](../docs/PLAN.md) requires. Images are pinned by digest. Every port is bound to `127.0.0.1`; there is no federation. It is not meant to be put on the internet as it is.

```sh
./setup.py                      # once: secrets and configuration into .env and data/
                                # or only some: ./setup.py whatsapp simulated
docker compose up -d --wait     # ready in about 15 seconds
docker compose down             # stop, keep everything
docker compose down -v && rm -rf data .env    # start over
```

Needs Docker with Compose, Python 3 and `openssl`. `.env` and `data/` hold secrets and are ignored by Git; the files in `config/` contain placeholders only.

| Service | Address on this machine | Provisioning API |
|---|---|---|
| Synapse | `http://127.0.0.1:18008` | |
| WhatsApp | `http://127.0.0.1:18318` | `/_matrix/provision/v3/...` |
| Signal | `http://127.0.0.1:18328` | same |
| Telegram | `http://127.0.0.1:18317` | same |
| Messenger (`meta`) | `http://127.0.0.1:18319` | same |
| Instagram | `http://127.0.0.1:18320` | same |
| LinkedIn | `http://127.0.0.1:18321` | same |
| Discord | `http://127.0.0.1:18322` | an older one of its own |
| Simulated | `http://127.0.0.1:18323` | as WhatsApp |

The server name is `matrix.test`. Create a user:

```sh
docker compose exec synapse register_new_matrix_user -c /data/homeserver.yaml http://127.0.0.1:8008
```

## Simulated bridge

`simulated/` is a bridge to an invented service called Example, built on the same framework as the real ones, so its bot (`@examplebot:matrix.test`, prefix `!ex`) says the same sentences. It needs no account anywhere and is set up only on request: `./setup.py simulated`. `simulated/bridge/main.go` lists its ways to sign in and what it accepts: the code `12345` and the password `right horse`. A person called `nobody` does not exist, `broken` fails, and `expire` ends the session.

What all bots say is recorded and compared by [`dialogues/`](dialogues/README.md).

## Good to know

- **Meta is two bridges.** The project ships Messenger and Instagram as two programs with a bot, database and registration each.
- **OpenID tokens.** A bridge checks them at `https://matrix.test:8448`, found and verified like any federated server. Therefore Synapse has a TLS listener that offers only this endpoint, its self-signed certificate is added to the bridges' trusted roots, and the Docker network uses a documentation range (`198.51.100.0/24`): the bridges refuse private addresses. A real homeserver needs a public address and a valid certificate as seen from the bridges.
- **Discord** still has an older framework: another configuration file, other commands, and a device that it cannot sign itself.
- **Telegram** starts with placeholder API keys and lists its login flows. A real login needs keys from <https://my.telegram.org/apps> in `data/telegram/config.yaml`.
- **Rate limits** for signing in are raised, because all test clients share one address. Do not copy that to a real server.
- **HTTPS** for the provisioning API needs a reverse proxy, which is not part of this setup.
- The bridges run with `-n`: they do not rewrite `config.yaml`. After an update of an image compare the new defaults.
