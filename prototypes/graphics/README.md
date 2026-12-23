# Prototypes 8 and 9: glass and lanes

A chat screen with a floating glass header and composer, and lanes painted row by row in a virtualized list. Results: `docs/prototypes/08-glass.md` and `09-lanes.md`. All messages are invented.

Needs Flutter 3.50.2 and, for the times on the graphics card, Xcode.

```sh
flutter test                       # lanes, geometry, scrolling, tokens
flutter run --profile -d macos     # look at it
tool/measure.sh lanes              # or glass; frame times and screenshots, profile mode
tool/measure_gpu.sh                # time on the graphics card per glass level; fails on an empty trace
python3 tool/gpu_time_test.py      # test of its evaluation
tool/measure_linux.sh lanes        # or glass; Docker, virtual X server, software OpenGL
python3 tool/results.py build/results/lanes.json
```

Results and screenshots land in `build/results*/`. Keep the window visible while measuring.

| Folder | Content |
|---|---|
| `lib/src/lanes/model.dart`, `lane_map.dart`, `row_graph.dart`, `timeline.dart` | Pure Dart: which lane runs where, what each row draws |
| `lib/src/lanes/lane_geometry.dart`, `lane_painter.dart`, `lane_row.dart`, `lane_overlay.dart`, `lane_motion.dart` | Measures, painting and motion |
| `lib/src/lanes/timeline_view.dart` | The list that does not jump |
| `lib/src/glass/`, `shaders/glass.frag` | `GlassSurface` with its three levels |
