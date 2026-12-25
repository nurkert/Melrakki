// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

/// Files without a sound or a picture, which name [address] as the place where
/// it is. By their kind.
Map<String, Uint8List> filesLeadingTo(String address) => {
  'reference movie to $address': referenceMovie(address),
  for (final MapEntry(:key, :value) in {
    'HLS':
        '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:3\n'
        '#EXTINF:3,\n$address\n#EXT-X-ENDLIST\n',
    'HLS with qualities':
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000\n$address\n',
    'DASH':
        '<?xml version="1.0"?><MPD xmlns="urn:mpeg:dash:schema:mpd:2011" '
        'type="static" mediaPresentationDuration="PT3S" minBufferTime="PT1S" '
        'profiles="urn:mpeg:dash:profile:isoff-on-demand:2011"><Period>'
        '<AdaptationSet mimeType="video/mp4"><Representation id="1" '
        'bandwidth="100000"><BaseURL>$address</BaseURL></Representation>'
        '</AdaptationSet></Period></MPD>',
    'list of files': 'ffconcat version 1.0\nfile $address\n',
    'list of addresses': '$address\n',
  }.entries)
    '$key to $address': utf8.encode(value),
};

/// A QuickTime file that says no more than that another one is meant.
Uint8List referenceMovie(String address) {
  final name = [...utf8.encode(address), 0];
  return Uint8List.fromList([
    ..._box('ftyp', [
      ...ascii.encode('qt  '),
      0,
      0,
      0,
      0,
      ...ascii.encode('qt  '),
    ]),
    ..._box(
      'moov',
      _box(
        'rmra',
        _box(
          'rmda',
          _box('rdrf', [
            0, 0, 0, 0, //
            ...ascii.encode('url '),
            0, 0, name.length >> 8, name.length & 255,
            ...name,
          ]),
        ),
      ),
    ),
  ]);
}

List<int> _box(String kind, List<int> content) {
  final length = 8 + content.length;
  return [
    0, 0, length >> 8, length & 255, //
    ...ascii.encode(kind),
    ...content,
  ];
}
