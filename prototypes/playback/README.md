# Prototype 11: playback and recording

Plays sound and video whose bytes come from a Dart callback, with the players of the operating system, and writes and reads Ogg/Opus in memory. Results: `docs/prototypes/11-playback.md`. All media are generated tones and test pictures.

```sh
bash tool/make_media.sh FOLDER [long]                  # test media; needs ffmpeg
bash tool/make_host.sh HOST FOLDER macos,ios,android   # a throw-away app around the prototype
PLAYBACK_RUN=formats HOST/.../playback_host            # also: starts,100  rates  broken,30  play,voice.ogg,25
python3 tool/watch.py PROGRAM FOLDER voice.ogg 25      # macOS: files, ports, load, search for the content
docker build --build-arg BASE=IMAGE_WITH_FLUTTER -f tool/linux.Dockerfile tool
bash /prototype/tool/linux_run.sh formats play,voice.ogg,20   # inside that container, with strace
OPUSFILE=COMMIT bash tool/build_opus.sh FOLDER         # the Opus library
dart run tool/opus_check.dart LIBRARY voice.ogg OUT    # recording, waveform, damaged files
```

Everything is muted or goes to a null output, and no microphone is opened.

| Path | Content |
|---|---|
| `lib/playback.dart` | `MediaPlayer` and `MediaSource`, the callback |
| `lib/opus.dart` | Recording, reading, waveform |
| `darwin/` | AVPlayer with a resource loader, for macOS and iOS |
| `linux/` | GStreamer with `appsrc` |
| `android/` | Media3 with its own data source |
| `tool/host/main.dart` | The measurements inside the test app |
