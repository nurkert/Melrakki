<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/title-dark.svg">
    <img src="brand/title-light.svg" alt="Melrakki" width="480">
  </picture>
</p>

<p align="center">
  A calm, open-source Matrix messenger that brings<br>
  your bridged chats and email together in one place.
</p>

> **Early development.** There is nothing to install yet. This repository currently holds the plan and the design.

## The idea

- **One entry per person.** Messages from Matrix, WhatsApp, Signal, Telegram, Instagram and Messenger appear in one conversation. The bridges run on your own server.
- **Email that reads like chat.** Mails are grouped by sender, and related mails, such as those about one order, become a single card. A full mail client with OpenPGP is part of the plan.
- **Lanes show where a message came from.** Each service has its own coloured line. Lines branch and run side by side, like a git graph.
- **Private by default.** New chats are encrypted, and local data is encrypted and locked.
- **Made for the keyboard, too.** Every command can have its own shortcut.

Planned first for iPhone, iPad, macOS and Linux, then for Windows and Android. English and German from the start.

## Read more

- [Implementation plan](docs/PLAN.md)
- [Design system](DESIGN.md)
- [Product overview](PRODUCT.md)

## The name

*Melrakki* is Icelandic for arctic fox. In Finnish folklore, a fox sweeps its tail across the snow and throws the northern lights into the sky. Ours paints the lanes.

## License

See [LICENSE](LICENSE). A move to AGPL-3.0-or-later is planned before the first code is added.
