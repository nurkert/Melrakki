# Prototype 11: playback and recording

**Verdict: go** for one small plugin of our own on the players of the operating system, plus the Opus library for recording. Proven by running on macOS and Linux. On Android and iOS it only builds, and for Windows nothing was built. WebM does not play on Apple systems.

**Corrected on 2026-12-24, while the package was built:** criterion 1 did not pass on macOS as it was tested here. AVFoundation writes the bytes it gets from us to temporary files that live for milliseconds, about 240 of them in one run of our tests, some with the title of the file. Looking several times a second missed them. The option `AVURLAssetUsesNoPersistentCacheKey` turns this off; it is not in Apple's headers. With it, a recorder inside the process sees no such file (`tool/test_player.sh`). The prototype's code is left as it was, without the option. iOS is not checked.

The same day a review found a second hole in criterion 1, on both systems: a QuickTime file can name another place, and the player then fetches that address or opens that file. The files tried here named none. `app_player` turns it off, limits the size of pictures, and plays such files in its tests. The prototype's code still lacks all of this.

The criteria below were written on 2026-12-23, before any test, and are unchanged.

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

## Recommendation

| Platform | Video | Sound | Own code reads the bytes through |
|---|---|---|---|
| macOS, iOS | AVPlayer | AVPlayer; Ogg/Opus from macOS 15.4 and iOS 18.4, before that through the Opus library | `AVAssetResourceLoader` |
| Linux | GStreamer, `playbin` | the same | `appsrc`, random access |
| Android | Media3 ExoPlayer | the same | a `DataSource` |
| Windows (not built) | Media Foundation, `IMFMediaEngineEx` | the same; Ogg/Opus through the Opus library | `IMFByteStream` |

- **One plugin, one interface.** Dart sees the same small player everywhere: open a source, play, pause, seek, speed, position. The source is a Dart callback `read(offset, length)`, which decrypts the chunks it needs.
- **Recording:** the package `record` delivers samples as a stream, and libopusenc with libopus writes Ogg/Opus into memory. Both only on a background isolate.
- **Opus library:** libopus, libogg, libopusenc and opusfile, together 0.6 MB, called through Dart FFI. opusfile reads voice messages into samples for the waveform on every platform. The same samples, with a WAV header in front, are the voice message for a system player without Ogg.
- **WebM on Apple:** the player reports an error within 8 ms. The app then says that this system cannot play the format and offers to save the file. This is a limit we accept; libmpv could close it later at 20 MB and at our own expense for updates.

### Why not a ready-made package

No published Flutter package plays from a callback and keeps everything in memory:

| Package | Why it is out |
|---|---|
| media_kit 1.2.6 | `Media.memory` writes a temporary file; no access to libmpv's stream callback. Bundles libmpv from 2023 |
| audioplayers 6.8.1 | Writes bytes to a temporary file on iOS, macOS and Linux |
| just_audio 0.10.6 | Serves its own sources through an HTTP server on a local port |
| video_player 2.14.1 | No own source |
| fvp 0.41.0 | Built on an SDK whose source we did not find |
| flutter_soloud 5.6.1 | Sound only. From memory it writes AAC to a temporary file on Linux and Android, by its source. Version 5.5.2, tried on macOS, started all five sound files from memory in about 42 ms, survived 300 damaged files and adds 6.3 MB for two processors. It is the fallback for sound on macOS |

libmpv itself, through `stream_cb`, was tried as well: it plays every format including WebM and survived 300 damaged files. It adds about 20 MB for one processor, over the limit of 15, and brings FFmpeg, whose fixes we would have to ship. It stays the fallback.

## Libraries it needs

As of 2026-12-24. The Flutter part is our own code.

| Library | Version | Licence | Who maintains it | Native code, how a fix arrives |
|---|---|---|---|---|
| AVFoundation, Media Foundation | system | system | Apple, Microsoft | none in the app; system updates |
| GStreamer | 1.26 in Debian trixie | LGPL-2.1+ | GStreamer project | none in the app; the distribution's updates. Its libav plugin uses FFmpeg |
| Media3 ExoPlayer | 1.11.1, 2026-09-11 | Apache-2.0 | Google | Java code only; the codecs belong to the system. Updates with our app |
| libopus | 1.6.1, January 2026 | BSD-3 | Xiph | in the app; we ship fixes |
| libogg | 1.3.6, June 2025 | BSD-3 | Xiph | in the app |
| libopusenc | 0.3, January 2026 | BSD-3 | Xiph | in the app; only writes |
| opusfile | commit `6dfd29e`, after 0.12 of 2020 | BSD-3 | Xiph | in the app; parses what others send |
| record | 7.2.0, 2026-11-11, with record_darwin 2.0.0 | BSD-3 | one main maintainer | small platform code. record_darwin 2.0.1 is of 2026-12-23 and too young before 2027-01-06 |

- **opusfile misses criterion 15:** its last release is of 2020 and has CVE-2022-47021, which is fixed only in later commits. So a commit is pinned. Speaking for it: commits until March 2026, it is part of OSS-Fuzz, and 20,000 damaged files with address and undefined-behaviour checks (libogg and opusfile checked, libopus not) found nothing.
- **Alternatives to opusfile:** libogg and libopus alone would leave the header and the skipped samples at the start to a parser of our own, which our rules forbid. The Dart package `ogg_caf_converter` 0.4.1 (BSD-2, one maintainer) repacks Ogg as CAF in memory in 41 ms per minute, and macOS 27 plays the result. It is the second choice: we found no reliable statement about which older systems play such CAF files, and it gives no samples for the waveform.
- **Our `.deb` must depend on** the GStreamer packages base, good and libav. GStreamer published many security advisories in 2026, so a Flatpak must follow its runtime closely.
- **App Store:** nothing in the Apple build is under GPL, LGPL or AGPL.

## Setup

- MacBook with Apple M1 Max, 32 GB, macOS 27.0.1, Xcode 27.3, Flutter 3.50.2. Release build, sandboxed, without the network right, muted.
- Linux: Debian trixie container (arm64), Xvfb, software rendering and decoding, sound into a null output.
- Android: release build for arm64. iOS: builds for simulator and device, unsigned. No simulator runtime was installed, so neither ran.
- Media: generated tones and test pictures. Recording: generated samples.
- Code: `prototypes/playback/`; how to rerun it is in its README.

## Results

| # | Criterion | macOS | Linux |
|---|---|---|---|
| 1 | Nothing leaves memory | **fails without an option**, see the correction above | **pass**, by `strace` |
| 2 | Source | **pass**, a 456 MB video in ranges | **pass** |
| 3 | Sound formats | **pass** on macOS 27; before 15.4 only through WAV | **pass**; ADTS reports no length |
| 4 | Video formats | **fails for WebM**; H.264 with the index at either end and HEVC pass | **pass**, all of them |
| 5 | Recording | **pass** | library not run there |
| 6 | Speed | **pass** | **pass** |
| 7 | Seeking | **pass** | sound and H.264 pass; **HEVC misses it slightly**, 0.31 s with software decoding |
| 8 | Changing the chat | **pass**: the player belongs to no widget, sound was measured without one | same |
| 9 | Waveform | **pass**, 102 ms | not run |
| 10 | Start | **pass** | **pass** |
| 11 | Load | **pass** | processor not measured; **memory over the limit**, see below |
| 12 | Package size | **pass**, 0.6 MB plus a small plugin | **pass**, players come from the system |
| 13 | Platforms | runs | runs. Android and iOS build; **Windows open** |
| 14 | Licence | **pass** | **pass** |
| 15 | Maintenance | **pass** except opusfile, see above | same |
| 16 | Broken files | **pass** | **pass**, through a time limit of our own |
| 17 | macOS sandbox | **pass** | |

### Numbers

| Measured | macOS | Linux container |
|---|---|---|
| Start, sound, median | 116 to 131 ms; the first one after the launch up to 255 ms | 17 to 58 ms |
| Start, video, median | 220 to 240 ms | 73 to 90 ms |
| Seek, sound, median | 125 to 139 ms, at most 156 | 5 to 15 ms |
| Seek, video, median | 172 to 228 ms, at most 268 | H.264 264 to 300 ms, at most 394; HEVC 311, at most 486; VP9 113 |
| Position after 24 seeks | Ogg within 0.07 s, M4A within 0.08 s, MP3 within 0.06 s | Ogg and M4A within 0.01 s, MP3 within 0.04 s |
| Speed 1, 1.5, 2 | 1.000, 1.500, 2.000; 440 Hz within 0.01 % | 0.999, 1.499, 1.999; 440 Hz within 0.02 % |
| Load | voice 0.6 % of a core, 1080p 5 % plus 2 % in the system's decoder | not measured |
| Memory, 456 MB video | one minute: from 95 to at most 164 MB, 160 MB read; no growth after the first 15 s | 40 s: from 241 to at most 411 MB, 33 MB read; no growth after the first 15 s |
| Damaged files | 270: no crash, slowest answer 0.7 s | 270: no crash, slowest answer 4.1 s; 7 WebM files were given up by our time limit |

macOS mixes all sound in `coreaudiod`, which used 8 to 11 % of a core for all programs together; our part of it is unknown and not counted. The Linux times come from a container without a sound card and must not be compared with the Mac.

**Recording and Opus**, on the Mac: one minute of samples becomes 189 KB of Ogg/Opus, mono, in 0.25 s from 24 kHz and 0.2 to 0.75 s from 48 kHz. FFmpeg reads it without a warning at 60.0065 s, and AVPlayer plays it. The waveform of one minute takes 98 to 102 ms on an isolate. Of 3,000 damaged files 1,486 were read and 1,514 refused, the slowest in 246 ms.

The route for systems without Ogg, samples with a WAV header in memory, plays on macOS 27 with the right length.

In the position test, the first 0.1 s after a jump into MP3 (macOS) and M4A (Linux) is distorted and cannot tell the position; the numbers there come from the sound right after it.

### How "no file, no port" was checked

- **macOS:** the app has no network right. Its open files and sockets were read several times a second (165 to 913 looks per run): never a socket, and no file except the masked test media, a window state file and Metal's caches. Then its container, the user's temporary and cache folders and `/private/tmp` were searched for pieces of the media: nothing. Two files planted on purpose were found every time, so the search works.
- **Not covered on macOS:** a file that lives for less than the time between two looks, which is how AVFoundation's temporary files were missed, and swap, which macOS encrypts.
- **Linux:** `strace` watched the calls that open a file or a socket, for Ogg, M4A, H.264, WebM and the 456 MB video. No port was bound, nobody listened, and the only connections were the local sockets of the window system and the session bus. Written were only the shader cache of the graphics driver and `orcexec` files, machine code that GStreamer's ORC library makes for itself. No changed file held content of the media; a file planted on purpose was found every time. The two memory files per run also appear in a program that plays nothing.

## Faults found on the way

- **Apple, our race:** 11 of 12,600 starts failed at once. The error, caught in one of them, was "unsupported URL": the player got the item before our loader was attached, and rejected the unknown address. Now the loader comes first. After that, 3,600 starts had no failure and the slowest took 226 ms.
- **Apple, a lost piece:** with pieces of 256 KB, a few starts took 9 s, because AVFoundation asked for the second piece only then. Now a piece is 4 MB, so a voice message fits into one, and it was not seen again. For video this cause is not removed.
- **Linux, exact amounts:** the MP4 reader hangs or fails unless `appsrc` gets exactly as many bytes as it asked for.
- **Linux, a hang with a damaged WebM:** GStreamer reads the file inside a seek. On the main thread that waits for itself, because the bytes come from there. All such calls now run on a thread of their own.
- **Files that never load:** some damaged WebM files leave GStreamer waiting for ever. A file now counts as failed when the player is neither ready nor reading for 4 s, on every platform.
- **Linux, `playbin` instead of `playbin3`:** the check was made with `playbin3`. Tens of thousands of damaged files showed `playbin` to be far more reliable in the versions of GStreamer that we support, so the app uses that one. 270 damaged files, as in the table above, were too few to see the difference.

- **Linux, films that fill the memory (2026-12-25):** pictures of 9600 x 9600 pixels were refused by their format, but a film can say another size, and then the size is known only after decoding. See the next section.

## Memory for hostile films on Linux

Measured in a container with GStreamer 1.24.1 and FFmpeg 6.1, arm64, with the plugin of `app_player` outside of Flutter. The number of processors was pretended. All numbers are the most that the process needed beyond its start, in MB.

| Film, black pictures | Before: 1, 4, 16, 32 processors | Now, any number |
|---|---|---|
| H.264, says 160 pixels, holds 9600 | 394, 1059, 3713, 3714 | 74 to 114 |
| HEVC, the same | 415, 1121, 1391, 1391 | 80 to 145 |
| VP9, the same | 408, at times 972 | 137 |
| VP8, the same | 441 to 452 | 37 |
| H.264, small for a second, then 9600 | 396, 1061, 3716, 3716 | 77 to 152 |
| H.264, 6320 x 6320, keeps 16 pictures, played | 2886, 3353, 5159, 5159 | refused at 2191 |
| the same, only the first picture | 2282 with 16 | refused at 583 |

- **A picture for each thread:** FFmpeg's decoder has a thread for each processor, at most 16, and each holds a picture of 138 MB and tables of 50 to 75 MB before the first one comes out and tells its size.
- **A format that is refused too late:** GStreamer keeps a dropped format on the pad, and a part that is linked at that moment takes it from there. The pictures then went on and were converted for the screen, 368 MB each. This depends on timing, not on processors. It is what made a run on GitHub need 951 MB instead of 270; beside busy processors 11 of 140 runs did the same here. After a refusal no picture goes on now.
- **Now** decoders get their memory from an allocator of ours, which gives none for a picture above the limit, nor when all pictures together pass 1.2 GB, or 512 MB for a preview. FFmpeg's own tables and our two copies for Flutter come on top, hence the 2191. VP8 is decoded by FFmpeg, because libvpx does not ask for memory there.
- **Threads:** at most four, one above 4K and for a preview. Pictures decoded in a second:

| Threads | 1080p H.264, 10 Mbit/s | 4K H.264, 45 Mbit/s | 1080p VP9 | 4K VP9 |
|---|---|---|---|---|
| M1 Max, 1 / 2 / 4 | 173 / 279 / 398 | 32 / 49 / 64 | 179 / 299 / 415 | 49 / 79 / 112 |
| M1 Max, 8 / 16 | 510 / 556 | 80 / 87 | 412 / 414 | 132 / 132 |
| container with 4 processors, 1 / 2 / 4 | 142 / 251 / 411 | 25 / 45 / 79 | 186 / 323 / 443 | 49 / 81 / 122 |

- **8K** still plays, with one thread, in 1.1 GB instead of 1.6 to 3.3. In the container it was too slow before as well: two seconds took 4.4 and now take 5.
- **Not measured:** decoders of a graphics card, which have memory of their own, and x86-64.

## What the next stage must know

- **Limit for samples in memory:** mono WAV needs 5.8 MB per minute, stereo 11.5. A voice message of 15 minutes, Element's limit, needs 86 MB. Above that the app should decode in ranges.
- **Memory on Linux:** a 1080p video adds about 170 MB in the container, with decoding in software, against a limit of 150. Measure again with a graphics card before changing anything.
- **Failures must be visible:** the app shows that a file cannot be played, with a second try and with saving.
- **Test on every platform:** a wrong answer of the callback shows only as a hang. The damaged files belong into the automatic tests.
- **Signal:** the bridge converts Ogg to AAC itself and needs `ffmpeg` on the server for it. This belongs into the server setup.
- **Android:** the size of the whole test app is 14.2 MB for one processor; the share of Media3 was not separated.
- **Playing on when the app is in the background** needs the audio mode on iOS and a media service on Android. Neither is part of this check.
- Nothing here contradicts section 12 of the plan.

## Not tested

- **Windows, entirely.** The table names the interfaces from Microsoft's documentation only.
- **iOS and Android were built, never started.**
- Real phones, an Intel Mac, Linux on x86-64, Linux with a real sound or graphics card.
- **macOS 12 to 15.3 and iOS 15 to 18.3.** That they lack Ogg/Opus is taken from WebKit's release notes; the WAV route was tried on macOS 27 only.
- **A real microphone.** `record` was read, not run: permission, interruption by a call, Bluetooth headsets and echo are open.
- `flutter_soloud` on Linux: it does not start without a sound device, so its temporary file is known from its source only.
- Audible sound: everything was muted, and nobody listened.
- Real voice messages from Element, WhatsApp or Signal; the files imitate their settings.
- Calls through the app's real encrypted storage; the prototype's source hides its bytes only with a fixed pattern.
