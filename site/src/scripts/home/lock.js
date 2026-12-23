// SPDX-License-Identifier: AGPL-3.0-or-later
import { $, play } from './dom.js';

/* The lock */
const lockbox = $('#lockbox'),
  side = $('#side'),
  locked = $('#locked');
side.inert = true;
$('#open').onclick = () => {
  lockbox.classList.add('free');
  locked.inert = true;
  side.inert = false;
  play(side, [{ transform: 'scale(.985)' }, { transform: 'none' }]);
  $('#lock').focus({ preventScroll: true });
};
$('#lock').onclick = () => {
  lockbox.classList.remove('free');
  locked.inert = false;
  side.inert = true;
  $('#open').focus({ preventScroll: true });
};
