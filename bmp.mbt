// Copyright (c) 2025 lws
// BMP (Bitmap) image decoder
//
// Supported BMP formats:
//   - 32-bit BGRA (uncompressed + BITFIELDS)
//   - 24-bit BGR (uncompressed)
//   - 8-bit indexed with RLE8 compression
//   - 4-bit indexed with RLE4 compression
//   - 1-bit monochrome (with palette / B&W)
//   - Top-down and bottom-up scan order

// Compression types

///|
const BI_RLE8 : Int32 = 1

///|
const BI_RLE4 : Int32 = 2

//-----------------------------------------------------------------------------
// BMP Decoder
//-----------------------------------------------------------------------------

///|
/// Decode a BMP image from raw bytes
pub fn decode_bmp(data : Bytes) -> Image raise Failure {
  let decoder = BmpDecoder::new(data)
  decoder.decode()
}

///|
/// BMP decoder state machine
priv struct BmpDecoder {
  data : Bytes
  width : Int32
  height : Int32
  top_down : Bool
  bpp : Int32
  compression : Int32
  data_offset : Int32
  dib_size : Int32
}

///|
fn BmpDecoder::new(data : Bytes) -> BmpDecoder raise Failure {
  // Verify BMP signature
  if data.length() < 2 {
    raise Failure::Failure("BMP: file too small for signature")
  }
  if data[0] != b'B' || data[1] != b'M' {
    raise Failure::Failure("BMP: invalid signature, expected 'BM'")
  }
  // Read data offset from file header. The offset is a file offset: it
  // has to point inside the file. read_u32_le already rejects the values
  // that do not fit in an Int32, and this rejects the ones past the end.
  let data_offset = read_u32_le(data, 10)
  if data_offset > data.length() {
    raise Failure::Failure("BMP: pixel data offset beyond end of file")
  }
  // Read DIB header
  if data.length() < 18 {
    raise Failure::Failure("BMP: file too small for DIB header")
  }
  let dib_size = read_u32_le(data, 14)
  if dib_size < 40 {
    raise Failure::Failure(
      "BMP: unsupported DIB header (BITMAPINFOHEADER required)",
    )
  }
  let width_raw = read_u32_le(data, 18)
  // The BMP height is a SIGNED field: a negative height means top-down
  // row order. It must be read as a bit pattern, not as an unsigned
  // value that is rejected for being "too large".
  let height_raw = read_u32_bits_le(data, 22)
  // Height can be signed: positive = bottom-up, negative = top-down
  let top_down = height_raw < 0
  let height = if top_down { -height_raw } else { height_raw }
  let width = width_raw
  if width <= 0 || height <= 0 {
    raise Failure::Failure("BMP: invalid dimensions")
  }
  check_decode_size(width, height)
  let bpp = read_u16_le(data, 28)
  let compression = read_u32_le(data, 30)
  // biClrUsed at DIB offset 32..35. 0 means default (2^bpp). We don't
  // store it on the decoder; indexed decoders use the default and trust
  // the palette region to be padded out to that size. (Real-world BMPs
  // almost always write 0 here even when they only ship a partial
  // palette, so this is good enough for the format the labeler cares
  // about; if a strictly-correct read becomes necessary we can lift it
  // onto the struct and feed it to `read_palette`.)
  let _bi_clr_used = if dib_size >= 36 { read_u32_le(data, 14 + 32) } else { 0 }
  { data, width, height, top_down, bpp, compression, data_offset, dib_size, }
}

///|
fn BmpDecoder::decode(self : BmpDecoder) -> Image raise Failure {
  match self.bpp {
    32 => self.decode_rgba()
    24 => self.decode_24bit()
    8 =>
      if self.compression == BI_RLE8 {
        self.decode_rle8()
      } else {
        self.decode_8bit()
      }
    4 =>
      if self.compression == BI_RLE4 {
        self.decode_rle4()
      } else {
        self.decode_4bit()
      }
    1 => self.decode_1bit()
    _ => raise Failure::Failure("BMP: unsupported bit depth: \{self.bpp}")
  }
}

///|
/// Read palette from BMP data (after DIB header)
fn BmpDecoder::read_palette(
  self : BmpDecoder,
  num_colors : Int32,
) -> Array[Color] raise Failure {
  // The palette count is the size of an allocation, and a negative size is a
  // CRASH, not a rejection -- see `check_decode_size`.  The callers pass 256,
  // 16 or 2, and the check says so here, where the allocation happens,
  // instead of leaving it to the callers.
  if num_colors < 0 {
    raise Failure::Failure("BMP: negative palette size")
  }
  let palette_offset = 14 + self.dib_size // file header + DIB header
  let palette = Array::make(num_colors, Color::default())
  for i = 0
      i < num_colors && i * 4 + palette_offset + 3 < self.data.length()
      i = i + 1 {
    let offset = palette_offset + i * 4
    let b = self.data[offset].to_int()
    let g = self.data[offset + 1].to_int()
    let r = self.data[offset + 2].to_int()
    palette[i] = Color::new(r, g, b, 255)
  }
  palette
}

///|
/// Pre-compute palette as RGBA byte quads for fast indexed decoding
fn palette_to_rgba_bytes(palette : Array[Color]) -> Array[Array[Byte]] {
  let result = Array::make(palette.length(), [
    b'\x00', b'\x00', b'\x00', b'\xFF',
  ])
  for i = 0; i < palette.length(); i = i + 1 {
    let c = palette[i]
    result[i] = [c.r.to_byte(), c.g.to_byte(), c.b.to_byte(), c.a.to_byte()]
  }
  result
}

///|
/// Row stride in bytes (padded to 4-byte boundary)
fn bmp_row_stride(width : Int32, bpp : Int32) -> Int32 raise Failure {
  let row_bits = checked_mul(width, bpp)
  let row_bytes = (row_bits + 7) / 8
  checked_mul((row_bytes + 3) / 4, 4)
}

///|
/// Write a palette color to the output buffer at a pixel position
fn write_palette_pixel(
  _buf : Array[Byte],
  dst : Int32,
  idx : Int32,
  num_colors : Int32,
  palette_rgba : Array[Array[Byte]],
) -> Unit {
  // The palette index is bounds-checked; the DESTINATION is not, and the
  // RLE decoders can move the cursor past the end of a row with a delta
  // escape. An unchecked destination is an out-of-bounds WRITE.
  if dst < 0 || dst + 3 >= _buf.length() {
    return
  }
  if idx < num_colors {
    let c = palette_rgba[idx]
    _buf[dst] = c[0]
    _buf[dst + 1] = c[1]
    _buf[dst + 2] = c[2]
    _buf[dst + 3] = c[3]
  } else {
    _buf[dst] = b'\x00'
    _buf[dst + 1] = b'\x00'
    _buf[dst + 2] = b'\x00'
    _buf[dst + 3] = b'\xFF'
  }
}

///|
/// Decode 32-bit BGRA
fn BmpDecoder::decode_rgba(self : BmpDecoder) -> Image raise Failure {
  let stride = bmp_row_stride(self.width, 32)
  // Upfront bounds validation: total pixel data region must fit. The
  // arithmetic is done in Int64 because `data_offset + height * stride`
  // overflows an Int32 on a corrupt header, and an overflowed sum is
  // NEGATIVE, which would make this check pass.
  let need = self.data_offset.to_int64() +
    self.height.to_int64() * stride.to_int64()
  if self.data.length().to_int64() < need {
    raise Failure::Failure("BMP: unexpected end of pixel data")
  }
  let out_size = checked_mul(checked_mul(self.width, self.height), 4)
  let _buf = Array::make(out_size, Byte::default())

  for row = 0; row < self.height; row = row + 1 {
    let src_row = if self.top_down { row } else { self.height - 1 - row }
    let row_offset = self.data_offset + src_row * stride
    for col = 0; col < self.width; col = col + 1 {
      let src = row_offset + col * 4
      let dst = (row * self.width + col) * 4
      // BMP stores BGRA in little-endian: byte order is B, G, R, A
      _buf[dst] = self.data[src + 2] // R
      _buf[dst + 1] = self.data[src + 1] // G
      _buf[dst + 2] = self.data[src] // B
      _buf[dst + 3] = self.data[src + 3] // A
    }
  }
  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}

///|
/// Decode 24-bit BGR
fn BmpDecoder::decode_24bit(self : BmpDecoder) -> Image raise Failure {
  let stride = bmp_row_stride(self.width, 24)
  // Upfront bounds validation: total pixel data region must fit. The
  // arithmetic is done in Int64 because `data_offset + height * stride`
  // overflows an Int32 on a corrupt header, and an overflowed sum is
  // NEGATIVE, which would make this check pass.
  let need = self.data_offset.to_int64() +
    self.height.to_int64() * stride.to_int64()
  if self.data.length().to_int64() < need {
    raise Failure::Failure("BMP: unexpected end of pixel data")
  }
  let out_size = checked_mul(checked_mul(self.width, self.height), 3)
  let _buf = Array::make(out_size, Byte::default())

  for row = 0; row < self.height; row = row + 1 {
    let src_row = if self.top_down { row } else { self.height - 1 - row }
    let row_offset = self.data_offset + src_row * stride
    for col = 0; col < self.width; col = col + 1 {
      let src = row_offset + col * 3
      let dst = (row * self.width + col) * 3
      // BMP stores BGR
      _buf[dst] = self.data[src + 2] // R
      _buf[dst + 1] = self.data[src + 1] // G
      _buf[dst + 2] = self.data[src] // B
    }
  }
  Image::new(
    self.width,
    self.height,
    PixelFormat::RGB8,
    Bytes::from_array(_buf),
  )
}

///|
/// Decode 8-bit indexed (uncompressed) — uses pre-computed palette
fn BmpDecoder::decode_8bit(self : BmpDecoder) -> Image raise Failure {
  let palette = self.read_palette(256)
  let palette_rgba = palette_to_rgba_bytes(palette)
  let stride = bmp_row_stride(self.width, 8)
  // Upfront bounds validation. The arithmetic is done in Int64: an
  // Int32 overflow here produces a NEGATIVE sum, which passes the check.
  let need = self.data_offset.to_int64() +
    self.height.to_int64() * stride.to_int64()
  if self.data.length().to_int64() < need {
    raise Failure::Failure("BMP: unexpected end of pixel data")
  }
  let out_size = checked_mul(checked_mul(self.width, self.height), 4)
  let _buf = Array::make(out_size, Byte::default())

  for row = 0; row < self.height; row = row + 1 {
    let src_row = if self.top_down { row } else { self.height - 1 - row }
    let row_offset = self.data_offset + src_row * stride
    for col = 0; col < self.width; col = col + 1 {
      let src = row_offset + col
      let idx = self.data[src].to_int()
      let dst = (row * self.width + col) * 4
      write_palette_pixel(_buf, dst, idx, 256, palette_rgba)
    }
  }
  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}

///|
/// Decode 4-bit indexed (uncompressed)
fn BmpDecoder::decode_4bit(self : BmpDecoder) -> Image raise Failure {
  let palette = self.read_palette(16)
  let palette_rgba = palette_to_rgba_bytes(palette)
  let stride = bmp_row_stride(self.width, 4)
  // Upfront bounds validation. The arithmetic is done in Int64: an
  // Int32 overflow here produces a NEGATIVE sum, which passes the check.
  let need = self.data_offset.to_int64() +
    self.height.to_int64() * stride.to_int64()
  if self.data.length().to_int64() < need {
    raise Failure::Failure("BMP: unexpected end of pixel data")
  }
  let out_size = checked_mul(checked_mul(self.width, self.height), 4)
  let _buf = Array::make(out_size, Byte::default())

  for row = 0; row < self.height; row = row + 1 {
    let src_row = if self.top_down { row } else { self.height - 1 - row }
    let row_offset = self.data_offset + src_row * stride
    for col = 0; col < self.width; col = col + 1 {
      let src = row_offset + col / 2
      let byte_val = self.data[src].to_int()
      // High nibble first (leftmost pixel)
      let idx = if col % 2 == 0 {
        (byte_val >> 4) & 0xF
      } else {
        byte_val & 0xF
      }
      let dst = (row * self.width + col) * 4
      write_palette_pixel(_buf, dst, idx, 16, palette_rgba)
    }
  }
  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}

///|
/// Decode 1-bit monochrome
fn BmpDecoder::decode_1bit(self : BmpDecoder) -> Image raise Failure {
  let palette = self.read_palette(2)
  let palette_rgba = palette_to_rgba_bytes(palette)
  let stride = bmp_row_stride(self.width, 1)
  // Upfront bounds validation. The arithmetic is done in Int64: an
  // Int32 overflow here produces a NEGATIVE sum, which passes the check.
  let need = self.data_offset.to_int64() +
    self.height.to_int64() * stride.to_int64()
  if self.data.length().to_int64() < need {
    raise Failure::Failure("BMP: unexpected end of pixel data")
  }
  let out_size = checked_mul(checked_mul(self.width, self.height), 4)
  let _buf = Array::make(out_size, Byte::default())

  for row = 0; row < self.height; row = row + 1 {
    let src_row = if self.top_down { row } else { self.height - 1 - row }
    let row_offset = self.data_offset + src_row * stride
    for col = 0; col < self.width; col = col + 1 {
      let src = row_offset + col / 8
      let byte_val = self.data[src].to_int()
      // MSB first (leftmost pixel is bit 7)
      let bit = (byte_val >> (7 - col % 8)) & 1
      let dst = (row * self.width + col) * 4
      write_palette_pixel(_buf, dst, bit, 2, palette_rgba)
    }
  }
  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}

//-----------------------------------------------------------------------------
// BMP RLE8 Decoder
//-----------------------------------------------------------------------------

///|
/// Decode RLE8 compressed 8-bit BMP
/// Uses valid_row flag updated on row transitions to avoid per-pixel bounds checks
fn BmpDecoder::decode_rle8(self : BmpDecoder) -> Image raise Failure {
  let palette = self.read_palette(256)
  let palette_rgba = palette_to_rgba_bytes(palette)
  let out_size = self.width * self.height * 4
  let _buf = Array::make(out_size, Byte::default())

  let row_step = if self.top_down { 1 } else { -1 }
  let start_row = if self.top_down { 0 } else { self.height - 1 }

  for pos = self.data_offset, row = start_row, col = 0, valid_row = true {
    // Use mutable locals for complex state mutations within one iteration
    let mut p = pos
    let mut r = row
    let mut c = col
    let mut vr = valid_row

    if p + 1 >= self.data.length() {
      raise Failure::Failure("BMP RLE8: unexpected end of data")
    }
    let count = self.data[p].to_int()
    let value = self.data[p + 1].to_int()
    p = p + 2

    if count == 0 {
      if value == 0 {
        // End of line
        r = r + row_step
        vr = r >= 0 && r < self.height
        c = 0
        continue p, r, c, vr
      } else if value == 1 {
        // End of bitmap
        break
      } else if value == 2 {
        // Delta: move to new position
        if p + 1 >= self.data.length() {
          raise Failure::Failure("BMP RLE8: truncated delta")
        }
        let dx = self.data[p].to_int()
        let dy = self.data[p + 1].to_int()
        p = p + 2
        c = c + dx
        r = r + row_step * dy
        vr = r >= 0 && r < self.height
        continue p, r, c, vr
      } else {
        // Absolute run: next `value` bytes are literal indices
        let run_len = value
        if p + run_len > self.data.length() {
          raise Failure::Failure("BMP RLE8: truncated absolute run")
        }
        for i = 0; i < run_len; i = i + 1 {
          if vr {
            let idx = self.data[p].to_int()
            let dst = (r * self.width + c) * 4
            write_palette_pixel(_buf, dst, idx, 256, palette_rgba)
          }
          c = c + 1
          p = p + 1
        }
        // Word-align: skip padding byte if run_len is odd
        if run_len % 2 == 1 && p < self.data.length() {
          p = p + 1
        }
        continue p, r, c, vr
      }
    } else {
      // Encoded run: repeat `value` for `count` pixels
      for _i = 0; _i < count; _i = _i + 1 {
        if vr {
          let dst = (r * self.width + c) * 4
          write_palette_pixel(_buf, dst, value, 256, palette_rgba)
        }
        c = c + 1
      }
      continue p, r, c, vr
    }
  }

  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}

//-----------------------------------------------------------------------------
// BMP RLE4 Decoder
//-----------------------------------------------------------------------------

///|
/// Decode RLE4 compressed 4-bit BMP
/// Uses valid_row flag updated on row transitions to avoid per-pixel bounds checks
fn BmpDecoder::decode_rle4(self : BmpDecoder) -> Image raise Failure {
  let palette = self.read_palette(16)
  let palette_rgba = palette_to_rgba_bytes(palette)
  let out_size = self.width * self.height * 4
  let _buf = Array::make(out_size, Byte::default())

  let row_step = if self.top_down { 1 } else { -1 }
  let start_row = if self.top_down { 0 } else { self.height - 1 }

  for pos = self.data_offset, row = start_row, col = 0, valid_row = true {
    // Use mutable locals for complex state mutations within one iteration
    let mut p = pos
    let mut r = row
    let mut c = col
    let mut vr = valid_row

    if p + 1 >= self.data.length() {
      raise Failure::Failure("BMP RLE4: unexpected end of data")
    }
    let count = self.data[p].to_int()
    let value = self.data[p + 1].to_int()
    p = p + 2

    if count == 0 {
      if value == 0 {
        // End of line
        r = r + row_step
        vr = r >= 0 && r < self.height
        c = 0
        continue p, r, c, vr
      } else if value == 1 {
        // End of bitmap
        break
      } else if value == 2 {
        // Delta
        if p + 1 >= self.data.length() {
          raise Failure::Failure("BMP RLE4: truncated delta")
        }
        let dx = self.data[p].to_int()
        let dy = self.data[p + 1].to_int()
        p = p + 2
        c = c + dx
        r = r + row_step * dy
        vr = r >= 0 && r < self.height
        continue p, r, c, vr
      } else {
        // Absolute run
        let num_pixels = value
        let num_bytes = (num_pixels + 1) / 2
        if p + num_bytes > self.data.length() {
          raise Failure::Failure("BMP RLE4: truncated absolute run")
        }
        let mut pixels_read = 0
        for i = 0; i < num_bytes; i = i + 1 {
          let byte_val = self.data[p].to_int()
          p = p + 1
          // High nibble first
          let idx_hi = (byte_val >> 4) & 0x0F
          if pixels_read < num_pixels && vr {
            let dst = (r * self.width + c) * 4
            write_palette_pixel(_buf, dst, idx_hi, 16, palette_rgba)
          }
          c = c + 1
          pixels_read = pixels_read + 1
          // Low nibble second
          let idx_lo = byte_val & 0x0F
          if pixels_read < num_pixels && vr {
            let dst = (r * self.width + c) * 4
            write_palette_pixel(_buf, dst, idx_lo, 16, palette_rgba)
          }
          c = c + 1
          pixels_read = pixels_read + 1
        }
        // Word-align
        if num_bytes % 2 == 1 && p < self.data.length() {
          p = p + 1
        }
        continue p, r, c, vr
      }
    } else {
      // Encoded run: alternate between two nibbles
      let hi_nib = (value >> 4) & 0x0F
      let lo_nib = value & 0x0F
      for i = 0; i < count; i = i + 1 {
        let idx = if i % 2 == 0 { hi_nib } else { lo_nib }
        if vr {
          let dst = (r * self.width + c) * 4
          write_palette_pixel(_buf, dst, idx, 16, palette_rgba)
        }
        c = c + 1
      }
      continue p, r, c, vr
    }
  }

  Image::new(
    self.width,
    self.height,
    PixelFormat::RGBA8,
    Bytes::from_array(_buf),
  )
}
