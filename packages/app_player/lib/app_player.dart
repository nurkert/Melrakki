// SPDX-License-Identifier: AGPL-3.0-or-later

/// Plays and records sound and video. Everything stays in memory: no file is
/// written and no port is opened.
library;

export 'src/app_player.dart';
export 'src/media_picture.dart';
export 'src/media_player.dart';
export 'src/media_source.dart' show MediaSource;
export 'src/voice/loudness.dart' show loudest;
export 'src/voice/sample_source.dart' show SampleSource;
export 'src/voice/voice_recorder.dart';
