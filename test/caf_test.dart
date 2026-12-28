import 'dart:convert';
import 'dart:typed_data';

import 'package:duvet/data/caf.dart';
import 'package:duvet/data/ogg.dart' show oggCrc;
import 'package:flutter_test/flutter_test.dart';

// OpusHead: version 1, mono, 312 samples of pre-skip, 48 kHz, no gain, mapping family 0.
final _head = [...ascii.encode('OpusHead'), 1, 1, 0x38, 0x01, 0x80, 0xbb, 0, 0, 0, 0, 0];
final _tags = [...ascii.encode('OpusTags'), 4, 0, 0, 0, ...ascii.encode('test'), 0, 0, 0, 0];
// 20 ms CELT fullband packets (TOC config 31, one frame): 960 samples each.
const _frames = [
  [0xf8, 1, 2, 3],
  [0xf8, 4, 5],
  [0xf8, 6],
];

/// An Ogg page of whole packets.
Uint8List _page(int flags, int seq, List<List<int>> packets) {
  final segments = [
    for (final p in packets) ...[...List.filled(p.length ~/ 255, 255), p.length % 255],
  ];
  final body = [for (final p in packets) ...p];
  final bytes = Uint8List(27 + segments.length + body.length);
  final view = ByteData.sublistView(bytes);
  bytes.setAll(0, ascii.encode('OggS'));
  bytes[5] = flags;
  view.setUint32(14, 0x4244293a, Endian.little);
  view.setUint32(18, seq, Endian.little);
  bytes[26] = segments.length;
  bytes.setAll(27, segments);
  bytes.setAll(27 + segments.length, body);
  view.setUint32(22, oggCrc(bytes), Endian.little);
  return bytes;
}

/// An EBML element: its ID's bytes, then its size (an eight-byte one, or unknown), then its body.
List<int> _element(List<int> id, List<int> body, {bool unknownSize = false}) => [
  ...id,
  if (unknownSize) ...[0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff] else ...[0x01, 0, 0, 0, 0, 0, 0, body.length],
  ...body,
];

/// A WebM as MediaRecorder writes it: the Segment and its Cluster of unknown size, a frame a SimpleBlock.
Uint8List _webm() => Uint8List.fromList([
  ..._element([0x1a, 0x45, 0xdf, 0xa3], _element([0x42, 0x82], ascii.encode('webm'))),
  ..._element(
    [0x18, 0x53, 0x80, 0x67],
    unknownSize: true,
    [
      ..._element([0x15, 0x49, 0xa9, 0x66], _element([0x2a, 0xd7, 0xb1], [0x0f, 0x42, 0x40])),
      ..._element(
        [0x16, 0x54, 0xae, 0x6b],
        [
          ..._element(
            [0xae],
            [
              ..._element([0xd7], [1]),
              ..._element([0x86], ascii.encode('A_OPUS')),
              ..._element([0x63, 0xa2], _head),
            ],
          ),
        ],
      ),
      ..._element(
        [0x1f, 0x43, 0xb6, 0x75],
        unknownSize: true,
        [
          ..._element([0xe7], [0]),
          for (final (i, f) in _frames.indexed) ..._element([0xa3], [0x81, 0, i * 20, 0x80, ...f]),
        ],
      ),
    ],
  ),
]);

/// A CAF's chunks, by type.
Map<String, Uint8List> _chunks(Uint8List caf) {
  expect(ascii.decode(caf.sublist(0, 4)), 'caff');
  final view = ByteData.sublistView(caf);
  final chunks = <String, Uint8List>{};
  for (var pos = 8; pos < caf.length;) {
    final size = view.getInt64(pos + 4);
    chunks[ascii.decode(caf.sublist(pos, pos + 4))] = caf.sublist(pos + 12, pos + 12 + size);
    pos += 12 + size;
  }
  return chunks;
}

void _expectOpus(Uint8List caf) {
  final chunks = _chunks(caf);
  final desc = ByteData.sublistView(chunks['desc']!);
  expect(desc.getFloat64(0), 48000);
  expect(ascii.decode(chunks['desc']!.sublist(8, 12)), 'opus');
  expect(desc.getUint32(24), 1, reason: 'mono');
  final pakt = ByteData.sublistView(chunks['pakt']!);
  expect(pakt.getInt64(0), 3, reason: 'packets');
  expect(pakt.getInt64(8), 3 * 960 - 312, reason: 'valid frames');
  expect(pakt.getInt32(16), 312, reason: 'priming frames');
  // Each packet's size, then its frames: 960 takes two bytes.
  expect(chunks['pakt']!.sublist(24), [4, 0x87, 0x40, 3, 0x87, 0x40, 2, 0x87, 0x40]);
  expect(chunks['data'], [0, 0, 0, 0, for (final f in _frames) ...f]);
}

void main() {
  test("an Ogg voice note's packets go into a CAF as they are", () {
    final ogg = Uint8List.fromList([
      ..._page(2, 0, [_head]),
      ..._page(0, 1, [_tags]),
      // Two packets on a page, and the last on its own.
      ..._page(0, 2, _frames.sublist(0, 2)),
      ..._page(4, 3, _frames.sublist(2)),
    ]);
    _expectOpus(opusAsCaf(ogg)!);
  });

  test("a WebM voice note's frames go into a CAF, its Segment and Cluster unsized as MediaRecorder leaves them", () {
    _expectOpus(opusAsCaf(_webm())!);
  });

  group('how long a voice note plays', () {
    const played = Duration(milliseconds: (3 * 960 - 312) ~/ 48);

    test('an Ogg or a WebM: its packets, less the pre-skip', () {
      final ogg = Uint8List.fromList([
        ..._page(2, 0, [_head]),
        ..._page(0, 1, [_tags]),
        ..._page(4, 2, _frames),
      ]);
      expect(audioLength(ogg), played);
      expect(audioLength(_webm()), played);
    });

    List<int> u32(int n) => [n >> 24 & 0xff, n >> 16 & 0xff, n >> 8 & 0xff, n & 0xff];
    List<int> box(String type, List<int> body) => [...u32(8 + body.length), ...ascii.encode(type), ...body];
    List<int> m4a(List<int> mvhd) => [
      ...box('ftyp', ascii.encode('M4A ')),
      ...box('mdat', List.filled(20, 1)),
      ...box('moov', [...box('mvhd', mvhd), ...box('trak', const [])]),
    ];

    test('an m4a: what its movie header says, in 32 bits or 64', () {
      final short = [0, 0, 0, 0, ...u32(1), ...u32(1), ...u32(44100), ...u32(44100 * 5 ~/ 2), ...List.filled(80, 0)];
      expect(audioLength(Uint8List.fromList(m4a(short))), const Duration(milliseconds: 2500));
      final long = [1, 0, 0, 0, ...List.filled(16, 0), ...u32(1000), ...u32(0), ...u32(4200), ...List.filled(80, 0)];
      expect(audioLength(Uint8List.fromList(m4a(long))), const Duration(milliseconds: 4200));
    });

    test('null for one that says nothing, one cut short and anything else', () {
      expect(audioLength(Uint8List.fromList(m4a([0, 0, 0, 0, ...List.filled(96, 0)]))), isNull);
      final whole = m4a([0, 0, 0, 0, ...u32(1), ...u32(1), ...u32(1000), ...u32(2500), ...List.filled(80, 0)]);
      for (var end = 0; end < whole.length - 88; end++) {
        expect(audioLength(Uint8List.fromList(whole.sublist(0, end))), isNull, reason: 'cut at $end');
      }
      expect(audioLength(Uint8List.fromList(ascii.encode('RIFF....WAVEfmt '))), isNull);
      expect(audioLength(Uint8List(0)), isNull);
    });
  });

  test('a CAF stays as it is, and what is not Opus in Ogg or WebM is left alone', () {
    final caf = Uint8List.fromList([...ascii.encode('caff'), 0, 1, 0, 0]);
    expect(opusAsCaf(caf), same(caf));
    // An m4a, and Vorbis in Ogg.
    expect(opusAsCaf(Uint8List.fromList([0, 0, 0, 0x20, ...ascii.encode('ftypM4A ')])), isNull);
    final vorbis = _page(2, 0, [
      [1, ...ascii.encode('vorbis'), ...List.filled(23, 0)],
    ]);
    expect(opusAsCaf(vorbis), isNull);
  });
}
