# <picture><source media="(prefers-color-scheme: dark)" srcset="brand/headers/product-dark.svg"><img src="brand/headers/product-light.svg" alt="Product" width="830"></picture><rp>Product</rp>

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Stack
Flutter, native on macOS, Windows, Linux, iPhone, iPad and Android. Priority platforms: iOS, macOS, Linux desktop.

## Users
People who run Matrix with bridges such as mautrix and want all their private communication in one app, including on computers they do not fully trust.

## Product Purpose
A full Matrix client and a full email client in one calm interface. Chats from other services join in through bridges. Success means "it just works": start conversations, join groups and connect services without ever writing to a bridge bot.

## Positioning
Every message, email included, lands in a conversation with a person or a thing. Recurring mails condense, by rules the user confirms, into one object, such as an order with item, picture and status. The full mail always stays reachable.

## Capabilities and Constraints
- Native Matrix chats are the normal case and work without any bridge.
- Bridges are loosely coupled and individually adaptable; mautrix first, others equally possible. A bridge is described by data, not by code for one service.
- First supported: WhatsApp, Telegram, Signal, Instagram, Discord, LinkedIn and Messenger. Melrakki offers only what a bridge can do.
- Connecting needs no change on the server: Melrakki talks to the bridge's bot in the background and shows native screens. The user chooses and confirms the bot once.
- Private chats look like private chats; the bridge bot is not shown as a participant.
- Senders can be assigned to topics and to any number of groups; Melrakki suggests rules after several similar mails.
- No home-made cryptography, only established, reviewed libraries.
- Local data is encrypted and locked, released through Face ID, Touch ID, strong biometrics on Android, Windows Hello, a passphrase or the recovery key.
- A complete email client with OpenPGP through established tools.
- Secure by default: encryption is on for every new chat.
- English and German from the start; further languages need no code changes.
- Test and build pipeline with clean releases from day one.

## Brand Commitments
- Name: Melrakki Messenger. Under the app icon and in running text: Melrakki.
- Minimal, at first glance as calm as Signal; modern, responsive, beautiful. Explicitly not shadcn-looking.
- Apple apps are a model for clarity and care. Melrakki stays cross-platform with an identity of its own.

## Evidence on Hand
No user numbers, quotes or product photos. Names, mails and prices in drafts are examples.

## Open
Decisions and open points live in docs/PLAN.md.
