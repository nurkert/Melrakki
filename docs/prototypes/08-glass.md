# Prototype 8: glass

**Verdict: go** on macOS with refraction, and on Linux with frosted glass, which the component chooses by itself. Refraction first failed the limit; the cause was found and removed. The frame cost on a real Linux graphics card is not tested.

## Question

Can one component draw refracting, frosted and solid glass, fall back by itself where Impeller does not run, and cost at most 4 ms per frame for a header and a composer?

## Setup

- MacBook with Apple M1 Max, 24 GPU cores, 32 GB, built-in 120 Hz display, macOS (Darwin 27.0.0), Xcode 27.3. Other agents were building at the same time.
- Flutter 3.44.8 (Dart 3.12.2) at first, then repeated on 3.50.2 (Dart 3.14.2); each number names its version. Profile mode, window 1440 × 900 at 2×. No third-party packages.
- Impeller is **off by default on macOS**; `FLTEnableImpeller` in `Info.plist` turns it on.
- Linux: Debian trixie container (arm64), Xvfb, Mesa 25.0.7 llvmpipe, 1×. Flutter 3.44.8 uses Skia there, 3.50.2 Impeller.
- Scene: the chat of prototype 9 scrolling at 1500 px/s, header and composer 1392 × 54 each, with messages running behind both.
- Code: `prototypes/graphics/lib/src/glass/` and `shaders/glass.frag`.

## Measurements

Flutter's frame timings end when the raster thread hands work to the graphics card. They miss the largest part of glass, so the time on the card was recorded separately with Xcode's "Metal System Trace".

Medians in ms per frame. Raster thread: three rounds per version. Graphics card on 3.44.8: three traces of about 4 s, plus those of the independent check (one each for no glass and frosted, three for refraction). On 3.50.2: three traces per level, all with work.

| Level | Raster, 3.44.8 | Card, 3.44.8 | Raster, 3.50.2 | Card, 3.50.2 | Extra, both added |
|---|---|---|---|---|---|
| No glass | 0.68 to 0.72 | 0.26 | 0.70 to 0.71 | 0.44 | |
| Solid | 0.74 to 0.75 | 0.33 | 0.71 to 0.74 | 0.69 | 0.1 to 0.3 |
| Frosted, shared backdrop | 0.79 to 0.82 | 0.83 | 0.77 to 0.82 | 1.17 to 1.21 | 0.7 to 0.9 |
| **Refraction, shared backdrop** | 0.79 to 0.81 | 0.97 to 1.17 | 0.77 to 0.79 | 1.25 to 1.27 | **0.8 to 1.0** |
| Refraction, first version | 0.92 to 0.95 | 5.62 to 5.95 | | | **5.6 to 5.9** |

The 99th percentile on the card reached 2.9 ms for refraction and 2.3 ms for frosted glass. All frames stayed within 8.3 ms on both threads. The card runs at a low clock under this load, so these times are longer than at full speed. Every level, also without glass, takes longer on the card with 3.50.2; whether that is the version or the clock was not examined.

**Why the first version failed.** It composed `ImageFilter.blur` with the shader. Flutter's own timings showed only 0.2 to 0.3 ms extra. The engine source (`runtime_effect_filter_contents.cc`) redraws a blurred backdrop into a new texture before a shader may read it, and a shader filter asks for the whole window as its input. The shader now does the light blur itself with 17 samples and only for the pixels of the surface. That cut the cost on the card from about 5.4 to 0.7 ms, which supports this explanation; the engine's passes were not examined one by one.

| Criterion | Result |
|---|---|
| Three levels behind one component on macOS | **Passed.** Seen in light and dark |
| Frosted on Linux without Impeller | **Passed** on 3.44.8. `GlassSurface` was asked for frosted glass and drew it. `isShaderFilterSupported` is false there, so refraction falls back to frosted |
| At most 4 ms extra at 1440 × 900 on the Mac | **Passed** with 0.8 to 1.0 ms |

On the software renderer in the container, frosted glass adds 22 to 36 ms per frame and solid 1 to 2 ms on 3.44.8 (30 to 41 and 8 to 26 ms on 3.50.2). Machines without a graphics card, such as many virtual ones, need the solid level.

## Open

1. **Refraction outside Apple systems.** With Flutter 3.50.2 `isShaderFilterSupported` is true on Linux too, but the shader's OpenGL branch draws the content of the other end of the window upside down. `resolveGlass` therefore allows refraction only on macOS and iOS, where the shader runs on Metal; a test covers every platform. The Linux run was repeated on 3.50.2 with refraction requested: the picture is identical to frosted glass. Android and Windows need their own check first.
2. **Design decision: header tint.** With the token `glass` at 50 %, a strongly coloured bubble behind the header shows through clearly and its text stays partly readable behind the title. Choose a stronger tint or a contrast rule before stage 1. Nothing was changed here.

## What the next stage must know

- **API:** `GlassSurface(level, radius, backdrop)`; `resolveGlass` picks the level. Load the shader once at start with `FragmentProgram.fromAsset`, guarded by `ImageFilter.isShaderFilterSupported`.
- **Never compose a blur below a shader filter.** Measure glass on the graphics card, never by frame timings alone: `tool/measure_gpu.sh` needs no administrator rights. A covered window does not draw, and its trace is empty; the script now fails then and names the trace. It keeps the numbers in `build/results/glass-gpu.txt`.
- **Uniforms:** the engine fills the first `vec2` and the first sampler. The shader works in physical pixels of the window, so it needs the position of the surface. A surface that moves without being repainted, for example inside a sliding layer, would refract the wrong place. Glass inside an opacity or transform layer is untested.
- **OpenGL:** the vertical axis is reversed; the shader has the branch from Flutter's documentation, which gives a wrong picture on Linux with 3.50.2 and is not used, see "Open".
- **Shared backdrop:** `BackdropKey` saves about 0.1 ms on the raster thread for frosted glass and nothing clear for refraction. Surfaces with the same key must not overlap.
- **Reduced transparency:** Flutter (3.44.8 and 3.50.2) reports high contrast but not the system's "reduce transparency". The app has to ask the system through a small native call. Until then only high contrast leads to solid glass.
- **Weak graphics:** nothing detects them yet. A simple way would be to step down one level after a run of slow frames.
- **Legibility:** the draft avoids the problem of the header tint at the composer by fading the messages out above it.
- **Xcode 27.3** refuses Flutter's template value for the deployment target (10.15). The app needs at least macOS 12.0.
- **Measuring:** macOS slows a covered window or a sleeping display to about five frames per second. One run was discarded for this; `missedVsyncs` in the results shows it.

## Not tested

- iPhone, Android and Windows; Linux with a real graphics card or on Wayland.
- Refraction with Impeller switched off on macOS; only the check for it is shared with Linux.
- Battery use, and other Macs, such as those with an Intel processor.
- Contrast by measurement, large text, and glass during transitions.
- The look on the display itself: screenshots come from Flutter's own renderer.
