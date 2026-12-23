/// What the bytes of a picture say without decoding it: its size, its
/// orientation and whether it moves. The build reads it for `web/images/`,
/// the server for the pictures of other sites (`RemoteImages`).
library;

import 'dart:typed_data';

/// An image's intrinsic size, px.
typedef ImageSize = ({int width, int height});

/// The size [bytes] declare (PNG, JPEG, WebP, GIF headers), or `null` when
/// they are none of those or are cut short: the file is never decoded.
ImageSize? readImageSize(Uint8List bytes) {
  int u16be(int i) => bytes[i] << 8 | bytes[i + 1];
  int u16le(int i) => bytes[i] | bytes[i + 1] << 8;
  int u24le(int i) => bytes[i] | bytes[i + 1] << 8 | bytes[i + 2] << 16;
  int u32be(int i) =>
      bytes[i] << 24 | bytes[i + 1] << 16 | bytes[i + 2] << 8 | bytes[i + 3];
  bool at(int i, List<int> magic) {
    if (bytes.length < i + magic.length) return false;
    for (var k = 0; k < magic.length; k++) {
      if (bytes[i + k] != magic[k]) return false;
    }
    return true;
  }

  ImageSize? valid(int w, int h) =>
      w > 0 && h > 0 ? (width: w, height: h) : null;

  // PNG: signature, then IHDR (width, height as big-endian u32).
  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    if (bytes.length < 24 || !at(12, 'IHDR'.codeUnits)) return null;
    return valid(u32be(16), u32be(20));
  }
  // GIF: logical screen size (little-endian u16).
  if (at(0, 'GIF87a'.codeUnits) || at(0, 'GIF89a'.codeUnits)) {
    if (bytes.length < 10) return null;
    return valid(u16le(6), u16le(8));
  }
  // WebP: RIFF….WEBP, then a VP8 / VP8L / VP8X chunk.
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) {
    if (bytes.length < 30) return null;
    if (at(12, 'VP8 '.codeUnits)) {
      if (!at(23, const [0x9D, 0x01, 0x2A])) return null;
      return valid(u16le(26) & 0x3FFF, u16le(28) & 0x3FFF);
    }
    if (at(12, 'VP8L'.codeUnits)) {
      if (bytes[20] != 0x2F) return null;
      final b = bytes;
      final w = 1 + (b[21] | (b[22] & 0x3F) << 8);
      final h = 1 + ((b[22] >> 6) | b[23] << 2 | (b[24] & 0x0F) << 10);
      return valid(w, h);
    }
    if (at(12, 'VP8X'.codeUnits)) {
      return valid(1 + u24le(24), 1 + u24le(27));
    }
    return null;
  }
  // JPEG: walk the segments to the first start-of-frame.
  if (at(0, const [0xFF, 0xD8])) {
    var i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) return null;
      final marker = bytes[i + 1];
      if (marker == 0xFF) {
        i++; // fill byte
        continue;
      }
      // Standalone markers carry no length.
      if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      final length = u16be(i + 2);
      if (length < 2) return null;
      final isFrame =
          marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isFrame) {
        final w = u16be(i + 7), h = u16be(i + 5);
        // EXIF orientations 5-8 turn the picture a quarter: the displayed
        // width is the stored height.
        return jpegOrientation(bytes) >= 5 ? valid(h, w) : valid(w, h);
      }
      i += 2 + length;
    }
    return null;
  }
  return null;
}

/// The EXIF orientation (1-8) of a JPEG, `1` when it has none or [bytes]
/// are not a JPEG. 1 is upright; 2-4 mirror/rotate 180; 5-8 turn a quarter
/// (width and height swap on display).
int jpegOrientation(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return 1;
  var i = 2;
  while (i + 4 <= bytes.length) {
    if (bytes[i] != 0xFF) return 1;
    final marker = bytes[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    if (marker == 0xD8 || (marker >= 0xD0 && marker <= 0xD7)) {
      i += 2;
      continue;
    }
    // Start of scan or end of image: no metadata after it.
    if (marker == 0xDA || marker == 0xD9) return 1;
    final length = bytes[i + 2] << 8 | bytes[i + 3];
    if (length < 2) return 1;
    final end = i + 2 + length;
    if (marker == 0xE1) {
      final o = _exifOrientation(
        bytes,
        i + 4,
        end > bytes.length ? bytes.length : end,
      );
      if (o != null) return o;
    }
    i = end;
  }
  return 1;
}

/// The orientation in the APP1 payload `bytes[start, end)`, or `null` when
/// it is not an Exif block with one.
int? _exifOrientation(Uint8List bytes, int start, int end) {
  const exif = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif\0\0"
  if (end - start < 14) return null;
  for (var k = 0; k < exif.length; k++) {
    if (bytes[start + k] != exif[k]) return null;
  }
  final tiff = start + 6;
  final little = bytes[tiff] == 0x49 && bytes[tiff + 1] == 0x49;
  if (!little && !(bytes[tiff] == 0x4D && bytes[tiff + 1] == 0x4D)) {
    return null;
  }
  int u16(int i) =>
      little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1];
  int u32(int i) =>
      little ? u16(i) | u16(i + 2) << 16 : u16(i) << 16 | u16(i + 2);
  final ifd = tiff + u32(tiff + 4);
  if (ifd < tiff || ifd + 2 > end) return null;
  final count = u16(ifd);
  for (var n = 0; n < count; n++) {
    final entry = ifd + 2 + n * 12;
    if (entry + 12 > end) return null;
    if (u16(entry) == 0x0112) {
      final v = u16(entry + 8);
      return v >= 1 && v <= 8 ? v : null;
    }
  }
  return null;
}

/// Whether [bytes] are an animated WebP (VP8X with the animation flag) or
/// an APNG (an `acTL` chunk before the first `IDAT`): re-encoding either
/// loses its frames.
bool isAnimatedImage(Uint8List bytes) {
  bool at(int i, List<int> magic) {
    if (bytes.length < i + magic.length) return false;
    for (var k = 0; k < magic.length; k++) {
      if (bytes[i + k] != magic[k]) return false;
    }
    return true;
  }

  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) {
    return at(12, 'VP8X'.codeUnits) &&
        bytes.length > 20 &&
        bytes[20] & 0x02 != 0;
  }
  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    var i = 8;
    while (i + 8 <= bytes.length) {
      final length =
          bytes[i] << 24 |
          bytes[i + 1] << 16 |
          bytes[i + 2] << 8 |
          bytes[i + 3];
      if (at(i + 4, 'acTL'.codeUnits)) return true;
      if (at(i + 4, 'IDAT'.codeUnits)) return false;
      i += 12 + length;
    }
  }
  return false;
}
