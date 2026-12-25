// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// The event that carries [content], without what every message says. Each kind
/// adds one branch here, which calls the file of its own.
({String type, Map<String, Object?> content}) eventFor(NewContent content) =>
    switch (content) {};
