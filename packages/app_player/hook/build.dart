// SPDX-License-Identifier: AGPL-3.0-or-later

/// Compiles libogg, libopus, libopusenc and opusfile into one library. Their
/// sources come from Xiph, each pinned by the checksum of its archive.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

typedef _Archive = ({
  /// The folder inside.
  String folder,
  List<String> addresses,

  /// SHA-256 of the unpacked .tar: a server may compress it anew.
  String checksum,
});

const _xiph = 'https://downloads.xiph.org/releases';
const _mirror = 'https://ftp.osuosl.org/pub/xiph/releases';
const _opusfileCommit = '6dfd29e7adb87f2e193575fc3fa88cbf1a0b27df';

const _ogg = 'libogg-1.3.6';
const _opus = 'opus-1.6.1';
const _opusenc = 'libopusenc-0.3';
const _opusfile = 'opusfile-$_opusfileCommit';

const List<_Archive> _archives = [
  (
    folder: _ogg,
    addresses: ['$_xiph/ogg/$_ogg.tar.gz', '$_mirror/ogg/$_ogg.tar.gz'],
    checksum:
        'cd52c5dfacc14379184d43453c1ae4a38a977c3787b252d732f02c836dec72de',
  ),
  (
    folder: _opus,
    addresses: ['$_xiph/opus/$_opus.tar.gz', '$_mirror/opus/$_opus.tar.gz'],
    checksum:
        '1088a24a88aa6215b7b66adcb81f6dfc000f5c127abbe37fe38c7d536d3e8834',
  ),
  (
    folder: _opusenc,
    addresses: [
      '$_xiph/opus/$_opusenc.tar.gz',
      '$_mirror/opus/$_opusenc.tar.gz',
    ],
    checksum:
        '6d83bb094ad35fde784d24421c3a86ba4b7d056afb4bec604dd0c4123553481f',
  ),
  // A commit: the last release, 0.12, has CVE-2022-47021.
  (
    folder: _opusfile,
    addresses: [
      'https://codeload.github.com/xiph/opusfile/tar.gz/$_opusfileCommit',
    ],
    checksum:
        '229c9259c82a5c8b7fb6ac9230fc1b770af3f22bb3b1855e3794c566c2ae43d0',
  ),
];

/// In their folders, without what is only for tests or special processors.
const _sourceFolders = [
  '$_ogg/src',
  '$_opus/src',
  '$_opus/celt',
  '$_opus/silk',
  '$_opus/silk/float',
  '$_opusenc/src',
  '$_opusfile/src',
];
const _leftOut = {
  // Programs.
  'mini_kfft.c', 'opus_compare.c', 'opus_custom_demo.c', 'opus_demo.c',
  'qext_compare.c', 'repacketizer_demo.c',
  // Reading from the network.
  'http.c', 'wincerts.c',
};

void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final sources = Directory.fromUri(
    input.outputDirectoryShared.resolve('sources/'),
  );
  for (final archive in _archives) {
    await _fetch(archive, sources);
  }
  String path(String name) => sources.uri.resolve(name).toFilePath();
  final system = input.config.code.targetOS;
  final isElf = system == OS.linux || system == OS.android;
  await CBuilder.library(
    name: 'voice',
    assetName: 'src/opus/library.dart',
    sources: [
      'native/exports.c',
      for (final folder in _sourceFolders) ..._sourcesIn(path(folder)),
    ],
    includes: [
      // First, because it has our config.h.
      'native',
      for (final folder in const [
        '$_ogg/include',
        '$_opus/include',
        _opus,
        '$_opus/celt',
        '$_opus/silk',
        '$_opus/silk/float',
        '$_opusenc/include',
        '$_opusfile/include',
      ])
        path(folder),
    ],
    defines: {'HAVE_CONFIG_H': null},
    linkModePreference: LinkModePreference.dynamic,
    flags: system == OS.windows
        ? const ['/nologo', '/w', '/GS', '/guard:cf']
        : [
            '-w',
            '-fvisibility=hidden',
            '-fstack-protector-strong',
            '-U_FORTIFY_SOURCE',
            '-D_FORTIFY_SOURCE=2',
            if (isElf) ...[
              // Linux may have another libopus in the same process.
              '-Wl,-Bsymbolic',
              '-Wl,-z,relro,-z,now',
            ],
          ],
    libraries: [if (isElf) 'm'],
  ).run(input: input, output: output);
});

/// Sorted, so that the same sources give the same library.
List<String> _sourcesIn(String folder) => [
  for (final file in Directory(folder).listSync())
    if (file is File &&
        file.path.endsWith('.c') &&
        !_leftOut.contains(file.uri.pathSegments.last))
      file.path,
]..sort();

Future<void> _fetch(_Archive archive, Directory sources) async {
  final target = Directory.fromUri(sources.uri.resolve('${archive.folder}/'));
  if (target.existsSync()) return;
  sources.createSync(recursive: true);
  // Each build has its own folder: several can run at the same time.
  final work = sources.createTempSync('unpack-');
  try {
    final tar = File.fromUri(work.uri.resolve('sources.tar'));
    tar.writeAsBytesSync(await _download(archive));
    // Without a full path, which some versions take for another computer.
    final unpacked = await Process.run('tar', [
      '-xf',
      'sources.tar',
    ], workingDirectory: work.path);
    if (unpacked.exitCode != 0) {
      throw InfraError(message: 'tar failed: ${unpacked.stderr}');
    }
    try {
      Directory.fromUri(work.uri.resolve(archive.folder))
          .renameSync(target.path);
    } on FileSystemException {
      // Another build was faster.
      if (!target.existsSync()) rethrow;
    }
  } finally {
    work.deleteSync(recursive: true);
  }
}

Future<List<int>> _download(_Archive archive) async {
  final problems = <String>[];
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    for (final address in [...archive.addresses, ...archive.addresses]) {
      try {
        final response = await (await client.getUrl(Uri.parse(address)))
            .close();
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('answer ${response.statusCode}');
        }
        final packed = BytesBuilder(copy: false);
        await response.timeout(const Duration(seconds: 60)).forEach(packed.add);
        final tar = gzip.decode(packed.takeBytes());
        if ('${sha256.convert(tar)}' == archive.checksum) return tar;
        problems.add('$address: wrong checksum');
      } on Exception catch (e) {
        problems.add('$address: $e');
      }
    }
  } finally {
    client.close(force: true);
  }
  throw InfraError(
    message: '${archive.folder} was not loaded:\n${problems.join('\n')}',
  );
}
