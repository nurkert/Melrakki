# Dialogues with the bots

`record.py` starts a throwaway copy of the reference server, talks to every bot after the scripts in `scripts/` and compares the answers with those in `packages/app_bridges/test/data/dialogues`. The copy has no way to the internet and holds invented data only, so no real service is ever asked. It needs Docker and runs beside a reference server that is already there.

```sh
python3 server/dialogues/record.py            # fails if a bot says something else
python3 server/dialogues/record.py sign-in    # only some scripts
python3 server/dialogues/record.py --write    # records again
```

## A new version of a bridge

1. Put its tag and digest into `server/compose.yaml`. For the framework, change `server/simulated/go.mod`.
2. Run `record.py`. It prints every changed sentence.
3. Run it with `--write`. New sentences get `"is": "?"`, and the tests of `app_bridges` name what the profile makes of them.
4. Change the profile where that is wrong, and enter the right meaning. Never enter it without reading the sentence.

## Scripts

`common.txt` runs before the script of every real bridge except Discord, with `PREFIX` replaced.

| Line | Meaning |
|---|---|
| `invite` | a new encrypted chat with the bot |
| `invite-powerless` | the same, but the bot may not delete messages |
| `invite-plain` | the same without encryption |
| `group Name 1555… 1555…` | a new chat with the bot and these people of the simulated service |
| `> text` | sends it and waits for an answer |
| `>> text` | sends it without waiting |
| `~ text` | waits until the bot has said this; each answer counts once |
| `!plain text` | sends it without encryption |
| `sleep` | waits five seconds |

Without an account the real bots can be asked only for their first steps. Everything after that comes from the simulated bridge, or was written after the source: `packages/app_bridges/test/data/written.json`.
