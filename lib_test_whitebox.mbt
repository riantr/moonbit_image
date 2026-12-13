// White-box tests: the package-private surface.
//
// This file is deliberately NOT named `*_test.mbt`.  A file with that
// suffix is compiled into the blackbox test package, where only the
// `pub` items of the package are visible; a file with any other name
// stays in the package itself and can reach the private helpers.  A
// white-box test needs the private ones -- the byte readers, the size
// checks, the codec internals -- so this file keeps the package's own
// name, and the black-box half of the suite lives in `blackbox_test.mbt`.
//
// `lib_test.mbt` reaches the codecs through the public API, and
// `lib_test_writers.mbt` checks the encoders through a round trip.  This
// file goes one level further down: it calls the package-private helpers
// directly, so that the parts of a codec the public API cannot reach --
// the byte readers, the size checks, the checksums, the DEFLATE bit
// reader, the PackBits and TIFF-LZW decoders, the GIF LZW codec -- are
// pinned by their own tests instead of only by the behaviour they happen
// to produce.
//
// Two kinds of test live here:
//
//   * REGRESSION tests for the negative-size guards.  A size that comes
//     from a file header and is negative is a crash, not a rejection, so
//     every allocation site checks it where the allocation happens.  The
//     guard is the contract; these tests are the contract's witnesses.
//
//   * SPEC tests for the tables and bit orders the formats pin down --
//     the DEFLATE length/distance tables, the PNG bit order and the
//     Paeth predictor, the PackBits run encoding, the TIFF LZW code
//     widths.  These are the places where "close enough" silently
//     corrupts a stream.

//-----------------------------------------------------------------------------
// Helpers
//-----------------------------------------------------------------------------

///|
/// Build a byte buffer from a list of byte values.
fn wb_bytes(ints : Array[Int32]) -> Bytes {
  let buf : Array[Byte] = []
  for i = 0; i < ints.length(); i = i + 1 {
    buf.push(ints[i].to_byte())
  }
  Bytes::from_array(buf)
}

///|
/// A 1x1 24bpp BMP: 14-byte file header + 40-byte DIB header + one
/// 4-byte-padded pixel row.  It is a valid file, so the decoder can be
/// built from it and its internals called directly.
fn wb_bmp_1x1() -> Bytes {
  wb_bytes([
    // file header
    0x42, 0x4D, 0x3A, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x36, 0x00, 0x00,
    0x00,
    // info header (BITMAPINFOHEADER)
     0x28, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x00, 0x18, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00,
    // pixel row: black, padded to 4 bytes
     0x00, 0x00, 0x00, 0x00,
  ])
}

//-----------------------------------------------------------------------------
// Byte readers
//-----------------------------------------------------------------------------

///|
test "whitebox: read_u16_le and read_u32_le read little-endian" {
  let data = wb_bytes([0x01, 0x02, 0x03, 0x04])
  assert_eq(read_u16_le(data, 0), 0x0201)
  assert_eq(read_u16_le(data, 2), 0x0403)
  assert_eq(read_u32_le(data, 0), 0x04030201)
}

///|
test "whitebox: read_u32_be reads big-endian" {
  let data = wb_bytes([0x01, 0x02, 0x03, 0x04])
  assert_eq(read_u32_be(data, 0), 0x01020304)
}

///|
test "whitebox: read_u32_le rejects a value that does not fit in an Int32" {
  // A u32 above 2^31 comes back as a NEGATIVE number, and a negative
  // offset silently defeats every bounds check that compares it with a
  // length.  No image this package can hold is 2 GB long, so such a
  // value is a malformed header, not a real one.
  let data = wb_bytes([0x00, 0x00, 0x00, 0x80])
  let res : Result[Int32, Failure] = Ok(read_u32_le(data, 0)) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(v) => fail("read_u32_le accepted 0x80000000 as " + v.to_string())
  }
}

///|
test "whitebox: read_u32_bits_le reads the same bytes as a bit pattern" {
  // The BMP height is a SIGNED field and a PNG chunk CRC is an arbitrary
  // 32-bit value, so those fields must be read as bits -- not as a
  // number that is rejected for being "too large".
  let data = wb_bytes([0x00, 0x00, 0x00, 0x80])
  assert_eq(read_u32_bits_le(data, 0), -2147483648)
  let be = wb_bytes([0x80, 0x00, 0x00, 0x00])
  assert_eq(read_u32_bits_be(be, 0), -2147483648)
}

///|
test "whitebox: the byte readers refuse a position outside the buffer" {
  // The bound is written as a difference (`pos > length - n`) so that a
  // huge position cannot overflow the sum into a negative one and pass
  // the check.
  let data = wb_bytes([0x01, 0x02, 0x03, 0x04])
  let past : Result[Int32, Failure] = Ok(read_u32_le(data, 1)) catch {
    e => Err(e)
  }
  match past {
    Err(_) => assert_true(true)
    Ok(_) => fail("read_u32_le read past the end of the buffer")
  }
  let negative : Result[Int32, Failure] = Ok(read_u32_le(data, -1)) catch {
    e => Err(e)
  }
  match negative {
    Err(_) => assert_true(true)
    Ok(_) => fail("read_u32_le accepted a negative position")
  }
}

//-----------------------------------------------------------------------------
// Size checks
//-----------------------------------------------------------------------------

///|
test "whitebox: checked_mul refuses a negative factor and an overflowing product" {
  assert_eq(checked_mul(3, 4), 12)
  assert_eq(checked_mul(0, 2147483647), 0)
  let negative : Result[Int32, Failure] = Ok(checked_mul(-1, 4)) catch {
    e => Err(e)
  }
  match negative {
    Err(_) => assert_true(true)
    Ok(_) => fail("checked_mul accepted a negative factor")
  }
  let overflow : Result[Int32, Failure] = Ok(checked_mul(65536, 65536)) catch {
    e => Err(e)
  }
  match overflow {
    Err(_) => assert_true(true)
    Ok(_) => fail("checked_mul accepted an overflowing product")
  }
}

///|
test "whitebox: check_decode_size rejects the sizes that would overflow an allocation" {
  // A zero or negative dimension is not an image.
  let zero : Result[Unit, Failure] = Ok(check_decode_size(0, 1)) catch {
    e => Err(e)
  }
  match zero {
    Err(_) => assert_true(true)
    Ok(_) => fail("check_decode_size accepted a zero width")
  }
  let negative : Result[Unit, Failure] = Ok(check_decode_size(1, -1)) catch {
    e => Err(e)
  }
  match negative {
    Err(_) => assert_true(true)
    Ok(_) => fail("check_decode_size accepted a negative height")
  }
  // The width cap keeps `width * bytes_per_pixel` inside an Int32.
  let wide : Result[Unit, Failure] = Ok(check_decode_size(16777217, 1)) catch {
    e => Err(e)
  }
  match wide {
    Err(_) => assert_true(true)
    Ok(_) => fail("check_decode_size accepted an over-wide image")
  }
  // The pixel cap: 16777216 * 8 is exactly the limit, and one row more
  // is one pixel too many.
  let at_limit : Result[Unit, Failure] = Ok(check_decode_size(16777216, 8)) catch {
    e => Err(e)
  }
  match at_limit {
    Ok(_) => assert_true(true)
    Err(_) => fail("check_decode_size rejected the pixel cap boundary")
  }
  let over : Result[Unit, Failure] = Ok(check_decode_size(16777216, 9)) catch {
    e => Err(e)
  }
  match over {
    Err(_) => assert_true(true)
    Ok(_) => fail("check_decode_size accepted an image over the pixel cap")
  }
}

//-----------------------------------------------------------------------------
// Checksums
//-----------------------------------------------------------------------------

///|
test "whitebox: crc32_chunk computes the PNG chunk CRC" {
  // The CRC of the IEND chunk type is a fixed, published value: every
  // PNG file ends with it, so a wrong CRC shows up as "every PNG is
  // corrupt".
  assert_eq(
    crc32_chunk(Bytes::from_array([b'I', b'E', b'N', b'D']), b""),
    -1371381630,
  )
}

///|
test "whitebox: adler32 computes the zlib checksum" {
  // The Adler-32 of "abc" is pinned by RFC 1950.
  assert_eq(adler32(Bytes::from_array([b'a', b'b', b'c'])), 38600999)
}

//-----------------------------------------------------------------------------
// The negative-size guards
//
// A size that comes from a file header and is negative is a crash, not a
// rejection, so every allocation site checks it where the allocation
// happens.  These are the regression tests for those checks.
//-----------------------------------------------------------------------------

///|
test "whitebox: BMP read_palette refuses a negative palette size" {
  let decoder = BmpDecoder::new(wb_bmp_1x1()) catch {
    _ => fail("the BMP fixture must be a valid file")
  }
  let res : Result[Array[Color], Failure] = Ok(decoder.read_palette(-1)) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("read_palette accepted a negative palette size")
  }
}

///|
test "whitebox: GIF lzw_decompress refuses a negative pixel count" {
  let res : Result[Array[Byte], Failure] = Ok(
    lzw_decompress(Bytes::from_array([b'\x00']), 2, -1),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("lzw_decompress accepted a negative pixel count")
  }
}

///|
test "whitebox: GIF build_interlace_map refuses a negative height" {
  let res : Result[Array[Int32], Failure] = Ok(build_interlace_map(-1)) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("build_interlace_map accepted a negative height")
  }
}

///|
test "whitebox: PNG idx2rgba refuses a negative pixel count" {
  let res : Result[Bytes, Failure] = Ok(
    idx2rgba(Bytes::from_array([b'\x00']), 4, -1, 8, []),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("idx2rgba accepted a negative pixel count")
  }
}

///|
test "whitebox: TIFF unpack_subbyte_greyscale refuses a negative pixel count" {
  let res : Result[Bytes, Failure] = Ok(
    unpack_subbyte_greyscale(Bytes::from_array([b'\x00']), 4, -1, 8, 1),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("unpack_subbyte_greyscale accepted a negative pixel count")
  }
}

///|
test "whitebox: TIFF unpack_palette refuses a negative pixel count" {
  let res : Result[Bytes, Failure] = Ok(
    unpack_palette(Bytes::from_array([b'\x00']), 4, -1, 8, [
      Color::new(1, 2, 3, 4),
    ]),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("unpack_palette accepted a negative pixel count")
  }
}

//-----------------------------------------------------------------------------
// PNG internals
//-----------------------------------------------------------------------------

///|
test "whitebox: reverse_bits reverses the bottom n bits" {
  // The canonical Huffman code is transmitted most significant bit
  // first, so the code is reversed once at build time.
  assert_eq(reverse_bits(0b110, 3), 0b011)
  assert_eq(reverse_bits(0b1011, 4), 0b1101)
  assert_eq(reverse_bits(0, 8), 0)
  assert_eq(reverse_bits(0xFF, 8), 0xFF)
}

///|
test "whitebox: paeth picks the neighbour closest to a + b - c" {
  // The PNG predictor: a = left, b = up, c = upper-left.
  assert_eq(paeth(0, 0, 0), 0)
  assert_eq(paeth(1, 2, 3), 1) // the left neighbour is the closest
  assert_eq(paeth(5, 1, 5), 1) // the upper neighbour is the closest
  assert_eq(paeth(12, 4, 8), 8) // the upper-left neighbour is the closest
}

///|
test "whitebox: build_huffman builds the canonical codes of RFC 1951" {
  // Four symbols of length 2: the canonical codes are 00, 01, 10, 11.
  // The lookup table is indexed by the code in STREAM order, and the
  // stream carries the canonical code least significant bit first, so
  // the table is the mirror of the canonical one: slot 1 holds the
  // symbol whose canonical code is 10, and slot 2 the one whose
  // canonical code is 01.
  let d = build_huffman([2, 2, 2, 2], 4)
  assert_eq(d.max_len, 2)
  assert_eq(d.tbl_bits, 2)
  assert_eq(d.table.length(), 4)
  assert_eq(d.table[0].symbol, 0)
  assert_eq(d.table[1].symbol, 2)
  assert_eq(d.table[2].symbol, 1)
  assert_eq(d.table[3].symbol, 3)
  assert_eq(d.table[0].length, 2)
  // The symbol list keeps the canonical order: the symbols of a length
  // are handed out in symbol order.
  assert_eq(d.symbol.length(), 4)
  assert_eq(d.symbol[0], 0)
  assert_eq(d.symbol[3], 3)
}

///|
test "whitebox: build_huffman with no code lengths returns the empty decoder" {
  // `build_huffman` is called from a global initializer, so it may not
  // raise: a table with no code lengths has to give the empty decoder
  // back instead of failing.
  let d = build_huffman(Array::make(0, 0), 0)
  assert_eq(d.max_len, 0)
  assert_eq(d.tbl_bits, 0)
  assert_eq(d.table.length(), 1)
  assert_eq(d.table[0].symbol, -1)
}

///|
test "whitebox: consume takes the bits off the bottom of the buffer" {
  // The DEFLATE bit buffer is filled LSB-first, so the value of the next
  // `n` bits is the low `n` bits of the buffer.
  let (nb, nc, v) = consume(0b1011, 4, 2)
  assert_eq(v, 0b11)
  assert_eq(nb, 0b10)
  assert_eq(nc, 2)
}

///|
test "whitebox: dflate_fill pulls bytes into the bit buffer, LSB first" {
  let (p, b, c) = dflate_fill(Bytes::from_array([b'\xAB', b'\xCD']), 0, 0, 0, 8)
  assert_eq(p, 1)
  assert_eq(b, 0xAB)
  assert_eq(c, 8)
  // The data may run out before the buffer is full: the refill then
  // stops instead of reading past the end.
  let (p2, b2, c2) = dflate_fill(Bytes::from_array([]), 0, 0, 0, 8)
  assert_eq(p2, 0)
  assert_eq(b2, 0)
  assert_eq(c2, 0)
}

///|
test "whitebox: the DEFLATE compressor and decompressor round-trip" {
  // The compressor and the decompressor have to agree on the Huffman
  // tables and on the bit order, and the only way to see that they do is
  // to push a stream through both.
  let data = Bytes::from_array([
    b'a', b'b', b'c', b'a', b'b', b'c', b'a', b'b', b'c', b'd', b'e', b'f', b'g',
    b'h', b'i', b'j', b'k', b'l', b'm', b'n', b'o', b'p', b'q', b'r', b's', b't',
    b'u', b'v', b'w', b'x', b'y', b'z',
  ])
  let packed = deflate_compress(data)
  let unpacked = deflate_decompress(packed)
  assert_eq(unpacked.length(), data.length())
  assert_eq(unpacked, data)
}

//-----------------------------------------------------------------------------
// DEFLATE tables (RFC 1951 section 3.2.5)
//-----------------------------------------------------------------------------

///|
test "whitebox: the DEFLATE length and distance tables follow RFC 1951" {
  let tables = DeflateTables::new()
  assert_eq(length_base(tables, 257), 3)
  assert_eq(length_base(tables, 258), 4)
  assert_eq(length_base(tables, 285), 258)
  assert_eq(length_extra(tables, 257), 0)
  assert_eq(length_extra(tables, 265), 1)
  assert_eq(distance_base(tables, 0), 1)
  assert_eq(distance_base(tables, 29), 24577)
  assert_eq(distance_extra(tables, 0), 0)
  assert_eq(distance_extra(tables, 29), 13)
}

///|
test "whitebox: length_symbol picks a symbol that can encode the length" {
  let tables = DeflateTables::new()
  assert_eq(length_symbol(tables, 3), 257)
  assert_eq(length_symbol(tables, 4), 258)
  assert_eq(length_symbol(tables, 11), 265)
  // The property the stream depends on: the symbol's base must not be
  // above the length, and the length must fit in the extra bits.
  // (The RFC gives the maximum length a code of its own, 285; this
  // encoder reaches 284 first, which is still a valid encoding -- 284
  // covers 227..257 plus the one value 285 would take -- so the
  // property is pinned rather than the choice.)
  for len = 3; len <= 258; len = len + 1 {
    let sym = length_symbol(tables, len)
    assert_true(sym >= 257 && sym <= 285)
    assert_true(length_base(tables, sym) <= len)
    assert_true(
      len < length_base(tables, sym) + (1 << length_extra(tables, sym)),
    )
  }
}

///|
test "whitebox: distance_symbol picks a symbol that can encode the distance" {
  let tables = DeflateTables::new()
  assert_eq(distance_symbol(tables, 1), 0)
  assert_eq(distance_symbol(tables, 2), 1)
  assert_eq(distance_symbol(tables, 3), 2)
  assert_eq(distance_symbol(tables, 5), 4)
  for dist = 1; dist <= 32768; dist = dist + 1 {
    let sym = distance_symbol(tables, dist)
    assert_true(sym >= 0 && sym <= 29)
    assert_true(distance_base(tables, sym) <= dist)
    assert_true(
      dist < distance_base(tables, sym) + (1 << distance_extra(tables, sym)),
    )
  }
}

///|
test "whitebox: fixed_lit_code follows the fixed Huffman table of RFC 1951" {
  let (c0, l0) = fixed_lit_code(0)
  assert_eq(c0, 0x30)
  assert_eq(l0, 8)
  let (c143, l143) = fixed_lit_code(143)
  assert_eq(c143, 0xBF)
  assert_eq(l143, 8)
  let (c144, l144) = fixed_lit_code(144)
  assert_eq(c144, 0x190)
  assert_eq(l144, 9)
  let (c255, l255) = fixed_lit_code(255)
  assert_eq(c255, 0x1FF)
  assert_eq(l255, 9)
  let (c256, l256) = fixed_lit_code(256)
  assert_eq(c256, 0)
  assert_eq(l256, 7)
  let (c279, l279) = fixed_lit_code(279)
  assert_eq(c279, 23)
  assert_eq(l279, 7)
  let (c280, l280) = fixed_lit_code(280)
  assert_eq(c280, 0xC0)
  assert_eq(l280, 8)
  let (c287, l287) = fixed_lit_code(287)
  assert_eq(c287, 0xC7)
  assert_eq(l287, 8)
}

//-----------------------------------------------------------------------------
// GIF internals
//-----------------------------------------------------------------------------

///|
test "whitebox: build_interlace_map produces the four-pass interlace order" {
  // The rows of an interlaced GIF are stored in the order 0, 8, 16, ...
  // then 4, 12, 20, ... then 2, 6, 10, ... then 1, 3, 5, ...
  let map = build_interlace_map(8)
  assert_eq(map.length(), 8)
  assert_eq(map[0], 0)
  assert_eq(map[1], 4)
  assert_eq(map[2], 2)
  assert_eq(map[3], 6)
  assert_eq(map[4], 1)
  assert_eq(map[5], 3)
  assert_eq(map[6], 5)
  assert_eq(map[7], 7)
}

///|
test "whitebox: read_sub_blocks concatenates the chain and stops at the terminator" {
  // Each sub-block is a count byte followed by that many bytes, and a
  // zero count ends the chain.
  let data = wb_bytes([0x03, 0x41, 0x42, 0x43, 0x02, 0x44, 0x45, 0x00, 0xFF])
  let (payload, pos) = read_sub_blocks(data, 0)
  assert_eq(payload, wb_bytes([0x41, 0x42, 0x43, 0x44, 0x45]))
  assert_eq(pos, 8)
}

///|
test "whitebox: read_sub_blocks refuses a truncated chain" {
  // The count says there are more bytes than the file holds.
  let data = wb_bytes([0x08, 0x41, 0x42])
  let res : Result[(Bytes, Int32), Failure] = Ok(read_sub_blocks(data, 0)) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("read_sub_blocks accepted a truncated chain")
  }
}

///|
test "whitebox: ct_to_rgba expands a GIF colour table into RGBA quads" {
  let quads = ct_to_rgba([(0x11, 0x22, 0x33), (0x44, 0x55, 0x66)])
  assert_eq(quads.length(), 2)
  assert_eq(quads[0], [b'\x11', b'\x22', b'\x33', b'\xFF'])
  assert_eq(quads[1], [b'\x44', b'\x55', b'\x66', b'\xFF'])
}

///|
test "whitebox: the GIF LZW codec round-trips the palette indices" {
  // The encoder and the decoder have to agree on when the code width
  // grows, and a stream long enough to cross that boundary is the only
  // way to see that they do.
  let indices : Array[Int32] = []
  let mut i = 0
  while i < 1000 {
    indices.push((i * 7 + i / 13 * 3) % 251)
    i = i + 1
  }
  let compressed = gif_lzw_compress(indices, 8)
  let decoded = lzw_decompress(
    Bytes::from_array(compressed),
    8,
    indices.length(),
  )
  assert_eq(decoded.length(), indices.length())
  for j = 0; j < indices.length(); j = j + 1 {
    assert_eq(decoded[j].to_int(), indices[j])
  }
}

//-----------------------------------------------------------------------------
// BMP internals
//-----------------------------------------------------------------------------

///|
test "whitebox: bmp_row_stride pads every row to a 4-byte boundary" {
  assert_eq(bmp_row_stride(1, 24), 4)
  assert_eq(bmp_row_stride(2, 24), 8)
  assert_eq(bmp_row_stride(16, 8), 16)
  assert_eq(bmp_row_stride(16, 32), 64)
}

///|
test "whitebox: palette_to_rgba_bytes expands a BMP palette into RGBA quads" {
  let quads = palette_to_rgba_bytes([Color::new(1, 2, 3, 4), Color::default()])
  assert_eq(quads.length(), 2)
  assert_eq(quads[0], [b'\x01', b'\x02', b'\x03', b'\x04'])
  assert_eq(quads[1], [b'\x00', b'\x00', b'\x00', b'\xFF'])
}

//-----------------------------------------------------------------------------
// TIFF internals
//-----------------------------------------------------------------------------

///|
test "whitebox: undo_horizontal_predictor adds the left neighbour back" {
  // The TIFF predictor stores the difference to the sample on the left,
  // so the row is rebuilt by adding it back.  The addition is done IN
  // PLACE: the left neighbour is the value that was just rebuilt, not
  // the one that was stored, so 1, 2, 3 becomes 1, 3, 6.
  let out = undo_horizontal_predictor(wb_bytes([0x01, 0x02, 0x03]), 3, 1, 8)
  assert_eq(out, wb_bytes([0x01, 0x03, 0x06]))
}

///|
test "whitebox: undo_horizontal_predictor leaves other bit depths alone" {
  let data = wb_bytes([0x01, 0x02, 0x03])
  assert_eq(undo_horizontal_predictor(data, 3, 1, 4), data)
  assert_eq(undo_horizontal_predictor(data, 0, 1, 8), data)
}

///|
test "whitebox: tiff_packbits_decode reads the literal and the run form" {
  // A count below 128 is a literal group of count + 1 bytes; a count
  // above 128 is a run of 257 - count equal bytes.
  assert_eq(
    tiff_packbits_decode(wb_bytes([0x02, 0x41, 0x42, 0x43]), 3),
    wb_bytes([0x41, 0x42, 0x43]),
  )
  assert_eq(
    tiff_packbits_decode(wb_bytes([0xFE, 0x41]), 3),
    wb_bytes([0x41, 0x41, 0x41]),
  )
  // A count of 128 is a no-op.
  assert_eq(
    tiff_packbits_decode(wb_bytes([0x80, 0x02, 0x41, 0x42, 0x43]), 3),
    wb_bytes([0x41, 0x42, 0x43]),
  )
}

///|
test "whitebox: tiff_lzw_decode reads the codes, including the KwKwK one" {
  // TIFF LZW packs the codes most significant bit first, starts at nine
  // bits, and uses 256 for the clear code and 257 for the end of
  // information.  The stream below is: clear, "A", and then the code
  // that is being created (the KwKwK case), which expands to "AA".
  let stream = wb_bytes([0x80, 0x10, 0x60, 0x40])
  assert_eq(tiff_lzw_decode(stream, 3), wb_bytes([0x41, 0x41, 0x41]))
}

///|
test "whitebox: tiff_lzw_decode refuses the old-style LSB-first stream" {
  // The old TIFF LZW dialect packs the codes least significant bit
  // first; this decoder does not implement it, and says so instead of
  // decoding garbage.
  let res : Result[Bytes, Failure] = Ok(
    tiff_lzw_decode(wb_bytes([0x00, 0x01, 0x00]), 4),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("tiff_lzw_decode accepted an old-style LZW stream")
  }
}

///|
test "whitebox: unpack_subbyte_greyscale expands the samples, and flips WhiteIsZero" {
  // BlackIsZero: the sample is the value itself.
  assert_eq(
    unpack_subbyte_greyscale(wb_bytes([0x05, 0x0A]), 2, 1, 8, 1),
    wb_bytes([0x05, 0x0A]),
  )
  // WhiteIsZero: a smaller value is brighter, so the sample is flipped.
  assert_eq(
    unpack_subbyte_greyscale(wb_bytes([0x05, 0x0A]), 2, 1, 8, 0),
    wb_bytes([0xFA, 0xF5]),
  )
}

///|
test "whitebox: unpack_palette looks the samples up, and falls back for a missing entry" {
  let palette = [Color::new(10, 20, 30, 40)]
  let out = unpack_palette(wb_bytes([0x00, 0x01]), 2, 1, 8, palette)
  assert_eq(out.length(), 8)
  assert_eq(out[0], b'\x0A')
  assert_eq(out[1], b'\x14')
  assert_eq(out[2], b'\x1E')
  assert_eq(out[3], b'\x28')
  // The second sample is not in the palette, so it takes the default.
  assert_eq(out[4], b'\x00')
  assert_eq(out[7], b'\xFF')
}

//-----------------------------------------------------------------------------
// GIF encoder internals
//-----------------------------------------------------------------------------

///|
test "whitebox: gif_hash is a pure function of the colour" {
  // The hash decides where a colour sits in the open-addressed table,
  // so it has to be deterministic and it has to stay inside its 16 bits.
  assert_eq(gif_hash(0), gif_hash(0))
  assert_eq(gif_hash(0xFF0000), gif_hash(0xFF0000))
  assert_true(gif_hash(0x123456) >= 0 && gif_hash(0x123456) <= 0xFFFF)
  // The high bits of the colour have to reach the low bits of the
  // hash, or every colour of a gradient lands in the same slot.
  assert_true(gif_hash(0xFF0000) != gif_hash(0x00FF00))
}

///|
test "whitebox: KdTree::new with an empty palette has no root" {
  // The palette of a GIF holds at most 256 colours, and an image with no
  // pixels has none; the tree must be empty rather than a crash.
  let tree = KdTree::new(Array::make(0, 0))
  assert_eq(tree.root, -1)
}

///|
test "whitebox: KdTree::new with one colour has that colour at the root" {
  let tree = KdTree::new([0xFF0000])
  assert_eq(tree.root, 0)
  assert_eq(tree.item[0], 0)
}
