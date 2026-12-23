// SPDX-License-Identifier: AGPL-3.0-or-later
// Runs before everything else: with script, the three mails are shown first and not yet the card.
import { $ } from './dom.js';

$('#pile').classList.add('open');
