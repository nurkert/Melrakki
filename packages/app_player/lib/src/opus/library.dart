// SPDX-License-Identifier: AGPL-3.0-or-later

/// What is used of Xiph's libopusenc and opusfile. Compiled by hook/build.dart.
/// No call takes a path. Every call blocks.
library;

import 'dart:ffi';

typedef Handle = Pointer<Void>;

@Native<Handle Function()>(symbol: 'ope_comments_create')
external Handle commentsCreate();

@Native<Void Function(Handle)>(symbol: 'ope_comments_destroy')
external void commentsDestroy(Handle comments);

/// Rate, channels, and 0 for mono and stereo.
@Native<Handle Function(Handle, Int32, Int, Int, Pointer<Int>)>(
  symbol: 'ope_encoder_create_pull',
)
external Handle encoderCreate(
  Handle comments,
  int rate,
  int channels,
  int family,
  Pointer<Int> error,
);

@Native<Int Function(Handle, Int, VarArgs<(Int32,)>)>(symbol: 'ope_encoder_ctl')
external int encoderControl(Handle encoder, int request, int value);

@Native<Int Function(Handle, Pointer<Int16>, Int)>(symbol: 'ope_encoder_write')
external int encoderWrite(Handle encoder, Pointer<Int16> samples, int count);

@Native<Int Function(Handle, Pointer<Pointer<Uint8>>, Pointer<Int32>, Int)>(
  symbol: 'ope_encoder_get_page',
)
external int encoderGetPage(
  Handle encoder,
  Pointer<Pointer<Uint8>> page,
  Pointer<Int32> length,
  int flush,
);

@Native<Int Function(Handle)>(symbol: 'ope_encoder_drain')
external int encoderDrain(Handle encoder);

@Native<Void Function(Handle)>(symbol: 'ope_encoder_destroy')
external void encoderDestroy(Handle encoder);

/// Reads from [file] until [fileFree]; does not copy it.
@Native<Handle Function(Pointer<Uint8>, Size, Pointer<Int>)>(
  symbol: 'op_open_memory',
)
external Handle fileOpen(Pointer<Uint8> file, int length, Pointer<Int> error);

/// Samples of the whole file at 48 kHz; -1 for all links together.
@Native<Int64 Function(Handle, Int)>(symbol: 'op_pcm_total')
external int fileTotal(Handle file, int link);

@Native<Int Function(Handle, Int64)>(symbol: 'op_pcm_seek')
external int fileSeek(Handle file, int sample);

@Native<Int64 Function(Handle)>(symbol: 'op_pcm_tell')
external int fileTell(Handle file);

/// Left and right in turn. Returns the samples of one side.
@Native<Int Function(Handle, Pointer<Int16>, Int)>(symbol: 'op_read_stereo')
external int fileRead(Handle file, Pointer<Int16> samples, int room);

@Native<Void Function(Handle)>(symbol: 'op_free')
external void fileFree(Handle file);

final fileFreeAddress = Native.addressOf<NativeFunction<Void Function(Handle)>>(
  fileFree,
);
