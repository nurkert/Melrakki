// SPDX-License-Identifier: AGPL-3.0-or-later
// The settings that the configure scripts of the Opus libraries would write.
#ifndef CONFIG_H
#define CONFIG_H

#define OPUS_BUILD 1
#define OPE_BUILD 1
#define ENABLE_HARDENING 1
#define HAVE_LRINT 1
#define HAVE_LRINTF 1
#define HAVE_STDINT_H 1
#define OP_HAVE_LRINTF 1

#ifdef _MSC_VER
#define USE_ALLOCA 1
#else
#define VAR_ARRAYS 1
#endif

// For the resampler inside libopusenc.
#define OUTSIDE_SPEEX 1
#define RANDOM_PREFIX voice
#define FLOATING_POINT 1

// Written into every recording. A receiver does not need to know the version.
#define PACKAGE_NAME "libopusenc"
#define PACKAGE_VERSION "unknown"

#endif
