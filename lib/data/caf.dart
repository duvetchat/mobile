import 'dart:convert';
import 'dart:typed_data';

import 'ogg.dart' show opusSamples;

// iOS's player opens Opus only in Apple's own container, CAF: not in Ogg (Android's voice notes) before iOS 26, nor in
// WebM (the desktop's). So iOS plays such a note from a CAF copy of it, its packets moved over as they are: nothing is
// decoded or encoded again.

/// The Opus in [bytes] as CAF: the bytes as they are when they're CAF already (an iPhone's voice note from before it
/// recorded AAC), Ogg's or WebM's packets in a CAF of their own, and null for anything else.
Uint8List? opusAsCaf(Uint8List bytes) {
  if (_starts(bytes, const [0x63, 0x61, 0x66, 0x66])) return bytes; // "caff"
  final opus =
      _starts(bytes, const [0x4f, 0x67, 0x67, 0x53]) // "OggS"
      ? _oggPackets(bytes)
      : _starts(bytes, const [0x1a, 0x45, 0xdf, 0xa3]) // EBML
      ? _webmPackets(bytes)
      : null;
  if (opus == null || opus.packets.isEmpty) return null;
  return _caf(opus.head, opus.packets);
}

/// How long a voice note's audio plays, read from its bytes: the Opus packets of an Ogg or a WebM one, or what an MPEG-4
/// one (an iPhone's) says of itself. Null for anything else, or one that says nothing.
Duration? audioLength(Uint8List bytes) {
  final opus =
      _starts(bytes, const [0x4f, 0x67, 0x67, 0x53]) // "OggS"
      ? _oggPackets(bytes)
      : _starts(bytes, const [0x1a, 0x45, 0xdf, 0xa3]) // EBML
      ? _webmPackets(bytes)
      : null;
  if (opus == null) return _mpeg4Length(bytes);
  final samples = opus.packets.fold(0, (all, p) => all + opusSamples(p)) - (opus.head[10] | opus.head[11] << 8);
  return samples > 0 ? Duration(milliseconds: samples ~/ 48) : null;
}

/// An MPEG-4 file's length: its `moov` box's `mvhd`, a count of its own ticks a second.
Duration? _mpeg4Length(Uint8List data) {
  if (data.length < 8 || !_boxIs(data, 0, 'ftyp')) return null;
  final view = ByteData.sublistView(data);
  var pos = 0;
  while (pos + 8 <= data.length) {
    if (_boxIs(data, pos, 'moov')) {
      pos += 8;
      continue;
    }
    if (_boxIs(data, pos, 'mvhd')) {
      // Version 1 has its times, and its length, in 64 bits.
      final wide = pos + 8 < data.length && data[pos + 8] == 1;
      if (pos + (wide ? 40 : 28) > data.length) return null;
      final ticks = view.getUint32(pos + (wide ? 28 : 20));
      final length = wide ? view.getUint64(pos + 32) : view.getUint32(pos + 24);
      final ms = ticks == 0 ? 0 : length * 1000 ~/ ticks;
      return ms > 0 ? Duration(milliseconds: ms) : null;
    }
    // A size of 1 has the box's own in the 8 bytes after its type; 0 is the last box, to the end.
    final short = view.getUint32(pos);
    if (short == 1 && pos + 16 > data.length) return null;
    final size = short == 1 ? view.getUint64(pos + 8) : short;
    if (size < 8) return null;
    pos += size;
  }
  return null;
}

bool _boxIs(Uint8List data, int pos, String type) =>
    pos + 8 <= data.length && String.fromCharCodes(data, pos + 4, pos + 8) == type;

bool _starts(Uint8List bytes, List<int> magic) {
  if (bytes.length < magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return false;
  }
  return true;
}

typedef _Opus = ({Uint8List head, List<Uint8List> packets});

bool _isHead(Uint8List packet) =>
    packet.length >= 19 && ascii.decode(packet.sublist(0, 8), allowInvalid: true) == 'OpusHead';

/// An Ogg Opus stream's OpusHead and audio packets: the first page's stream only.
_Opus? _oggPackets(Uint8List data) {
  final view = ByteData.sublistView(data);
  final packets = <Uint8List>[];
  final packet = BytesBuilder(copy: false);
  int? serial;
  var pos = 0;
  while (pos + 27 <= data.length && view.getUint32(pos, Endian.little) == 0x5367674f) {
    final segments = data[pos + 26];
    var body = pos + 27 + segments;
    if (body > data.length) break;
    final ours = (serial ??= view.getUint32(pos + 14, Endian.little)) == view.getUint32(pos + 14, Endian.little);
    for (var i = 0; i < segments; i++) {
      final size = data[pos + 27 + i];
      if (body + size > data.length) return _split(packets);
      if (ours) {
        packet.add(Uint8List.sublistView(data, body, body + size));
        if (size < 255) packets.add(packet.takeBytes());
      }
      body += size;
    }
    pos = body;
  }
  return _split(packets);
}

/// The OpusHead first, then OpusTags, then audio.
_Opus? _split(List<Uint8List> packets) {
  if (packets.length < 2 || !_isHead(packets[0])) return null;
  return (
    head: packets[0],
    packets: [
      for (final p in packets.skip(2))
        if (p.isNotEmpty) p,
    ],
  );
}

// The Matroska elements a WebM voice note's Opus is found by.
const _segment = 0x18538067;
const _cluster = 0x1f43b675;
const _tracks = 0x1654ae6b;
const _trackEntry = 0xae;
const _trackNumber = 0xd7;
const _codecId = 0x86;
const _codecPrivate = 0x63a2;
const _blockGroup = 0xa0;
const _block = 0xa1;
const _simpleBlock = 0xa3;

/// A WebM's Opus track: its CodecPrivate (an OpusHead) and its frames, in order. Read flat: the elements a frame is in
/// are entered, whatever their size says (MediaRecorder leaves the Segment's and each Cluster's unknown), and every
/// other one is stepped over. Laced blocks aren't read: MediaRecorder doesn't write them.
_Opus? _webmPackets(Uint8List data) {
  Uint8List? head;
  int? opusTrack;
  int? track;
  final packets = <Uint8List>[];
  var pos = 0;
  while (pos < data.length) {
    final id = _vint(data, pos, keepMarker: true);
    if (id == null) break;
    final size = _vint(data, pos + id.length);
    if (size == null) break;
    final body = pos + id.length + size.length;
    if (const {_segment, _cluster, _tracks, _trackEntry, _blockGroup}.contains(id.value)) {
      pos = body;
      continue;
    }
    // Only a container may go on to the end unsized; anything else that does is the file cut short.
    final unknown = size.value == (1 << (7 * size.length)) - 1;
    if (unknown || body + size.value > data.length) break;
    final end = body + size.value;
    switch (id.value) {
      case _trackNumber:
        track = _uint(data, body, size.value);
      case _codecId:
        if (ascii.decode(data.sublist(body, end), allowInvalid: true) == 'A_OPUS') opusTrack = track;
      case _codecPrivate:
        final private = Uint8List.sublistView(data, body, end);
        if (_isHead(private)) head = private;
      case _block || _simpleBlock:
        final number = _vint(data, body);
        if (number == null || body + number.length + 3 > end) break;
        final laced = data[body + number.length + 2] & 0x06 != 0;
        final frame = body + number.length + 3;
        if (!laced && frame < end && (opusTrack == null || number.value == opusTrack)) {
          packets.add(Uint8List.sublistView(data, frame, end));
        }
    }
    pos = end;
  }
  return head == null ? null : (head: head, packets: packets);
}

/// An EBML variable-length integer at [pos]: an element's ID with its length marker kept, or a size or a track number
/// without it.
({int value, int length})? _vint(Uint8List data, int pos, {bool keepMarker = false}) {
  if (pos >= data.length || data[pos] == 0) return null;
  var length = 1;
  while (data[pos] & (0x80 >> (length - 1)) == 0) {
    length++;
  }
  if (pos + length > data.length) return null;
  var value = keepMarker ? data[pos] : data[pos] & (0xff >> length);
  for (var i = 1; i < length; i++) {
    value = (value << 8) | data[pos + i];
  }
  return (value: value, length: length);
}

int _uint(Uint8List data, int pos, int length) {
  var value = 0;
  for (var i = 0; i < length; i++) {
    value = (value << 8) | data[pos + i];
  }
  return value;
}

/// A CAF file of Opus [packets], each with its own frame count (a variable framesPerPacket of 0), the OpusHead's
/// channel count, and its pre-skip as the priming frames.
Uint8List _caf(Uint8List head, List<Uint8List> packets) {
  final channels = head[9];
  final preSkip = head[10] | head[11] << 8;
  var frames = 0;
  final table = BytesBuilder(copy: false);
  for (final p in packets) {
    final n = opusSamples(p);
    frames += n;
    table
      ..add(_vlq(p.length))
      ..add(_vlq(n));
  }
  final out = BytesBuilder(copy: false);
  void chunk(String type, List<Uint8List> body) {
    out
      ..add(ascii.encode(type))
      ..add(_int64(body.fold(0, (n, b) => n + b.length)));
    body.forEach(out.add);
  }

  out
    ..add(ascii.encode('caff'))
    ..add(const [0, 1, 0, 0]);
  chunk('desc', [
    (ByteData(32)
          ..setFloat64(0, 48000)
          ..setUint32(8, 0x6f707573) // 'opus'; no flags, and bytes and frames per packet each packet's own
          ..setUint32(24, channels))
        .buffer
        .asUint8List(),
  ]);
  chunk('pakt', [
    (ByteData(24)
          ..setInt64(0, packets.length)
          ..setInt64(8, frames > preSkip ? frames - preSkip : 0)
          ..setInt32(16, preSkip))
        .buffer
        .asUint8List(),
    table.takeBytes(),
  ]);
  // The data chunk's edit count, then the packets.
  chunk('data', [Uint8List(4), ...packets]);
  return out.takeBytes();
}

Uint8List _int64(int value) => (ByteData(8)..setInt64(0, value)).buffer.asUint8List();

/// CAF's variable-length integer: seven bits a byte, the most significant first, the high bit set on all but the last.
Uint8List _vlq(int value) {
  final bytes = <int>[value & 0x7f];
  for (var v = value >> 7; v > 0; v >>= 7) {
    bytes.insert(0, 0x80 | (v & 0x7f));
  }
  return Uint8List.fromList(bytes);
}
