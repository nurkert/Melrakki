// SPDX-License-Identifier: AGPL-3.0-or-later
// The other compilers follow the marks in the libraries' own headers.
#ifdef _MSC_VER
#pragma comment(linker, "/EXPORT:ope_comments_create")
#pragma comment(linker, "/EXPORT:ope_comments_destroy")
#pragma comment(linker, "/EXPORT:ope_encoder_create_pull")
#pragma comment(linker, "/EXPORT:ope_encoder_ctl")
#pragma comment(linker, "/EXPORT:ope_encoder_write")
#pragma comment(linker, "/EXPORT:ope_encoder_get_page")
#pragma comment(linker, "/EXPORT:ope_encoder_drain")
#pragma comment(linker, "/EXPORT:ope_encoder_destroy")
#pragma comment(linker, "/EXPORT:op_open_memory")
#pragma comment(linker, "/EXPORT:op_pcm_total")
#pragma comment(linker, "/EXPORT:op_pcm_seek")
#pragma comment(linker, "/EXPORT:op_pcm_tell")
#pragma comment(linker, "/EXPORT:op_read_stereo")
#pragma comment(linker, "/EXPORT:op_free")
#else
// A file without content is not valid C.
typedef int nothing_to_export;
#endif
