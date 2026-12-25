// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';

/// Looks for files and pictures whenever something is pasted into the field
/// inside, by key or by its menu. Text goes into the field as always.
class PasteFiles extends StatelessWidget {
  const PasteFiles({super.key, required this.onPaste, required this.child});

  /// Whether there was something else than text, which is taken care of now.
  final Future<bool> Function() onPaste;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Actions(actions: {PasteTextIntent: _PasteAction(this)}, child: child);
}

class _PasteAction extends Action<PasteTextIntent> {
  _PasteAction(this._files);

  final PasteFiles _files;

  @override
  void invoke(PasteTextIntent intent) {
    // What the field would do itself. It is only known during this call.
    final paste = callingAction;
    unawaited(
      _files.onPaste().then((isTaken) {
        if (!isTaken) paste?.invoke(intent);
      }),
    );
  }
}
