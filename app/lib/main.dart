// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'src/app.dart';
import 'src/start/quiet.dart';

void main() => runQuietly(() => runApp(const ProviderScope(child: App())));
