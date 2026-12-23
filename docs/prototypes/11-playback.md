# Prototype 11: playback and recording

**Verdict: open.** The criteria below were written on 2026-12-23, before any test. They are not changed afterwards; if one turns out to be wrong, the result says so and gives the reason.

## Question

Which libraries play video and sound and record voice messages on iOS, macOS, Linux, Windows and Android, while everything decrypted stays in memory?

## Pass criteria

| # | Criterion | Passes when |
|---|---|---|
| 1 | Nothing leaves memory | During playback and recording the process creates no file with content, opens no listening port and connects nowhere. Checked by polling its open files and sockets, by `strace` on Linux, by a sandboxed run without network rights on macOS, and by searching the disk for a marker that stands in the media. Hard rule: a candidate that fails is out |
| 2 | Source | The player reads ranges through a callback from our code. Loading a whole file into memory is enough for sound and for short video, up to a stated limit |
| 3 | Sound formats | Ogg/Opus as sent by Element, WhatsApp and Signal bridges, AAC in MP4 (M4A) and as ADTS, MP3 |
| 4 | Video formats | MP4 with H.264 and AAC, also with the index at the end; WebM with VP9 and Opus; HEVC where the system can decode it |
| 5 | Recording | Samples arrive as a stream and are encoded in memory to Ogg/Opus, mono, 24 to 48 kHz. Another decoder reads the result without a warning, and its length is right within 0.1 s |
| 6 | Speed | 1x, 1.5x and 2x. A 440 Hz tone stays within 1 % of 440 Hz, and the time taken is within 3 % of the expected one |
| 7 | Seeking | At most 0.3 s until playback goes on in a file in memory; the position is right within 0.1 s for sound |
| 8 | Changing the chat | Sound goes on when the widget that started it is gone |
| 9 | Waveform | Can be computed from the bytes in memory; one minute of Opus takes at most 0.3 s on the Mac, away from the interface isolate |
| 10 | Start | From bytes in memory to the first sound at most 0.2 s, to the first picture at most 0.5 s, median of at least five runs |
| 11 | Load | On the Mac, a voice message uses at most 5 % of one core and a 1080p video at most 40 %. A video read in ranges adds at most 150 MB to the process, whatever its length |
| 12 | Package size | At most 15 MB more per platform and processor, uncompressed |
| 13 | Platforms | Builds for all five; anything not run is named |
| 14 | Licence | Fits AGPL-3.0. In App Store builds no GPL, LGPL or AGPL without an exception or a recorded reason, as section 9 of the plan demands |
| 15 | Maintenance | It is known who fixes the parsers and how a fix reaches our users. Latest version at least 14 days old, a release within 12 months, a way to report security problems. Preferred: parsers that the operating system updates |
| 16 | Broken files | Cut, bit-flipped, random and empty input: an error or an early end, never a crash or a hang over 5 s, at least 200 damaged files |
| 17 | macOS sandbox | Works in a sandboxed app without extra rights, apart from the microphone |

Test media are made with `ffmpeg` from generated tones and pictures. No sound is played aloud and no microphone is opened: recording is fed by generated samples.
