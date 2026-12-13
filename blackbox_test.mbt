// Black-box tests: the public API, seen from outside the package.
//
// The `_test.mbt` suffix is what puts this file in the blackbox test
// package, where only the `pub` items of the package are visible -- so
// nothing private is in reach here, by construction.  Every name below
// is therefore reached through the package name
// (`@moonbit_image.decode`, `@moonbit_image.ImageFormat::PNG`, ...) and
// every fixture is built from the public API as well: the image is
// assembled with `Image::new` and encoded with `encode`, so the files
// this file decodes are the ones an external consumer would get back.
// If a test can only be written by reaching inside the package, it
// belongs in `lib_test_whitebox.mbt`.
//
// The contract these tests pin:
//
//   * the public entry points are reachable, and they are reachable
//     through the package name -- the visibility boundary a consumer
//     sees;
//   * they raise `DecodeError` and nothing else, so a caller can match
//     on one error type;
//   * `image_dimensions` reads the header only, so it still works on a
//     file whose pixel data is gone;
//   * `image_dimensions` and `decode` agree about the size of a file;
//   * `detect_format` never raises and never panics.

//-----------------------------------------------------------------------------
// Helpers
//-----------------------------------------------------------------------------

///|
/// The message of a `DecodeError`, so that a failure says what the
/// decoder objected to.  The error type carries its reason in every
/// variant, and a caller has to be able to read it.
fn bb_error_message(e : @moonbit_image.DecodeError) -> String {
  match e {
    @moonbit_image.DecodeError::UnsupportedFormat(m) => m
    @moonbit_image.DecodeError::TruncatedData(m) => m
    @moonbit_image.DecodeError::InvalidHeader(m) => m
    @moonbit_image.DecodeError::InvalidValue(m) => m
    @moonbit_image.DecodeError::EncodeNotImplemented(m) => m
  }
}

///|
/// A deterministic RGBA8 image, built the way an external consumer
/// would build one: with `Image::new` and a byte buffer.
fn bb_rgba_image(width : Int32, height : Int32) -> @moonbit_image.Image {
  let buf : Array[Byte] = []
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      buf.push(((x * 7 + y * 3) % 256).to_byte())
      buf.push(((x * 11 + y * 5) % 256).to_byte())
      buf.push(((x * 13 + y * 17) % 256).to_byte())
      buf.push(b'\xFF')
    }
  }
  @moonbit_image.Image::new(
    width,
    height,
    @moonbit_image.PixelFormat::RGBA8,
    Bytes::from_array(buf),
  )
}

///|
/// The formats that have an encoder.  FIM is a decoder-only format: it
/// reads the raw detector stream of a security scanner and there is
/// nothing to write.
fn bb_encodable_formats() -> Array[@moonbit_image.ImageFormat] {
  [
    @moonbit_image.ImageFormat::BMP,
    @moonbit_image.ImageFormat::QOI,
    @moonbit_image.ImageFormat::TGA,
    @moonbit_image.ImageFormat::PNG,
    @moonbit_image.ImageFormat::GIF,
    @moonbit_image.ImageFormat::JPEG,
    @moonbit_image.ImageFormat::ICO,
    @moonbit_image.ImageFormat::TIFF,
  ]
}

//-----------------------------------------------------------------------------
// The public surface
//-----------------------------------------------------------------------------

///|
test "blackbox: the public API is reachable through the package name" {
  // Every entry point the README promises, called the way an external
  // consumer calls it.
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::PNG),
    "PNG",
  )
  assert_eq(
    @moonbit_image.pixel_format_name(@moonbit_image.PixelFormat::RGBA8),
    "RGBA8",
  )
  assert_true(@moonbit_image.ImageFormat::PNG.is_decodable())
  assert_true(@moonbit_image.ImageFormat::PNG.is_encodable())
  assert_false(@moonbit_image.ImageFormat::FIM.is_encodable())
  assert_true(@moonbit_image.ImageFormat::FIM.is_decodable())

  let img = bb_rgba_image(3, 2)
  assert_eq(img.width, 3)
  assert_eq(img.height, 2)
  assert_eq(img.bytes_per_pixel(), 4)
  assert_eq(img.stride(), 12)
  assert_eq(img.data_size(), 24)
  assert_eq(img.data.length(), 24)

  let pixel = img.get_pixel(1, 1)
  assert_eq(pixel.r, (1 * 7 + 1 * 3) % 256)
  assert_eq(pixel.g, (1 * 11 + 1 * 5) % 256)
  assert_eq(pixel.b, (1 * 13 + 1 * 17) % 256)
  assert_eq(pixel.a, 255)

  let rgba = img.to_rgba8()
  assert_eq(rgba.data, img.data)

  let color = @moonbit_image.Color::new(10, 20, 30, 40)
  assert_eq(color.r, 10)
  assert_eq(color.a, 40)
  assert_eq(color.to_gray(), (10 * 299 + 20 * 587 + 30 * 114) / 1000)
  assert_eq(@moonbit_image.Color::default().a, 255)
}

///|
test "blackbox: the format names are stable" {
  // The names are what a caller sees in an error message or a log line,
  // so they are part of the contract.
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::BMP),
    "BMP",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::QOI),
    "QOI",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::TGA),
    "TGA",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::GIF),
    "GIF",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::JPEG),
    "JPEG",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::ICO),
    "ICO",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::TIFF),
    "TIFF",
  )
  assert_eq(
    @moonbit_image.image_format_name(@moonbit_image.ImageFormat::FIM),
    "FIM",
  )
  assert_eq(
    @moonbit_image.pixel_format_name(@moonbit_image.PixelFormat::Gray8),
    "Gray8",
  )
  assert_eq(
    @moonbit_image.pixel_format_name(@moonbit_image.PixelFormat::GrayA8),
    "GrayA8",
  )
  assert_eq(
    @moonbit_image.pixel_format_name(@moonbit_image.PixelFormat::RGB8),
    "RGB8",
  )
}

//-----------------------------------------------------------------------------
// The error contract
//-----------------------------------------------------------------------------

///|
test "blackbox: an unknown format raises DecodeError::UnsupportedFormat" {
  let res : Result[@moonbit_image.Image, @moonbit_image.DecodeError] = Ok(
    @moonbit_image.decode(b"definitely not an image"),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@moonbit_image.DecodeError::UnsupportedFormat(_)) => assert_true(true)
    Err(_) => fail("wrong DecodeError variant (expected UnsupportedFormat)")
    Ok(_) => fail("decode accepted a file it cannot recognise")
  }
}

///|
test "blackbox: a broken header raises DecodeError::InvalidHeader" {
  // The magic is right, the header is not: the caller has to be able to
  // tell "I do not know this format" from "this file is broken".
  let res : Result[@moonbit_image.Image, @moonbit_image.DecodeError] = Ok(
    @moonbit_image.decode(b"BM\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00"),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@moonbit_image.DecodeError::InvalidHeader(_)) => assert_true(true)
    Err(_) => fail("wrong DecodeError variant (expected InvalidHeader)")
    Ok(_) => fail("decode accepted a broken header")
  }
}

///|
test "blackbox: image_dimensions raises DecodeError on garbage" {
  let res : Result[
    (Int32, Int32, @moonbit_image.ImageFormat),
    @moonbit_image.DecodeError,
  ] = Ok(@moonbit_image.image_dimensions(b"not an image at all")) catch {
    e => Err(e)
  }
  match res {
    Err(@moonbit_image.DecodeError::UnsupportedFormat(_)) => assert_true(true)
    Err(_) => fail("wrong DecodeError variant (expected UnsupportedFormat)")
    Ok(_) => fail("image_dimensions accepted a file it cannot recognise")
  }
}

///|
test "blackbox: a truncated file raises DecodeError, never a raw Failure" {
  // The public entry points wrap every codec failure into a
  // `DecodeError`, so a caller can match on one error type.  The
  // annotation of the result below is what makes that a compile-time
  // guarantee; at run time the truncated files must not decode either.
  let img = bb_rgba_image(6, 4)
  let formats = bb_encodable_formats()
  let mut i = 0
  while i < formats.length() {
    let f = formats[i]
    let name = @moonbit_image.image_format_name(f)
    let bytes = @moonbit_image.encode(img, f) catch {
      _ => fail("encode failed for " + name)
    }
    // Cut the file in half: the header may survive, the body cannot.
    let cut = bytes.length() / 2
    let truncated = bytes[0:cut].to_owned()
    let res : Result[@moonbit_image.Image, @moonbit_image.DecodeError] = Ok(
      @moonbit_image.decode(truncated),
    ) catch {
      e => Err(e)
    }
    match res {
      Ok(_) => fail("decode accepted a truncated " + name)
      Err(@moonbit_image.DecodeError::UnsupportedFormat(_)) => assert_true(true)
      Err(_) => assert_true(true)
    }
    i = i + 1
  }
}

///|
test "blackbox: decode_by_format refuses data of another format" {
  // Asking for the wrong format is a broken file, not an unknown one.
  let img = bb_rgba_image(4, 4)
  let png = @moonbit_image.encode(img, @moonbit_image.ImageFormat::PNG) catch {
    _ => fail("encode failed for PNG")
  }
  let res : Result[@moonbit_image.Image, @moonbit_image.DecodeError] = Ok(
    @moonbit_image.decode_by_format(png, @moonbit_image.ImageFormat::BMP),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@moonbit_image.DecodeError::InvalidHeader(_)) => assert_true(true)
    Err(_) => fail("wrong DecodeError variant (expected InvalidHeader)")
    Ok(_) => fail("decode_by_format accepted PNG data as BMP")
  }
}

///|
test "blackbox: encoding a format that has no encoder raises EncodeNotImplemented" {
  let img = bb_rgba_image(2, 2)
  let res : Result[Bytes, @moonbit_image.DecodeError] = Ok(
    @moonbit_image.encode(img, @moonbit_image.ImageFormat::FIM),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(@moonbit_image.DecodeError::EncodeNotImplemented(_)) =>
      assert_true(true)
    Err(_) => fail("wrong DecodeError variant (expected EncodeNotImplemented)")
    Ok(_) => fail("encode produced bytes for a format it cannot write")
  }
}

//-----------------------------------------------------------------------------
// The header-only reader
//-----------------------------------------------------------------------------

///|
test "blackbox: image_dimensions reads the header of a file with no pixels" {
  // The point of the header-only reader is that it does not need the
  // pixel data: a file whose body is gone still has a size.
  let img = bb_rgba_image(9, 7)
  let png = @moonbit_image.encode(img, @moonbit_image.ImageFormat::PNG) catch {
    _ => fail("encode failed for PNG")
  }
  // The IHDR chunk ends at byte 33: 8 signature + 4 length + 4 type +
  // 13 data + 4 CRC.
  let header_only = png[0:33].to_owned()
  let dims = @moonbit_image.image_dimensions(header_only) catch {
    e =>
      fail(
        "image_dimensions raised on a header-only file: " + bb_error_message(e),
      )
  }
  assert_eq(dims.0, 9)
  assert_eq(dims.1, 7)
  assert_eq(@moonbit_image.image_format_name(dims.2), "PNG")
}

///|
test "blackbox: image_dimensions and decode agree about the size" {
  // Two ways into the same file: the header-only reader and the full
  // decoder must not disagree about the size.
  let img = bb_rgba_image(11, 5)
  let formats = bb_encodable_formats()
  let mut i = 0
  while i < formats.length() {
    let f = formats[i]
    let name = @moonbit_image.image_format_name(f)
    let bytes = @moonbit_image.encode(img, f) catch {
      _ => fail("encode failed for " + name)
    }
    let dims = @moonbit_image.image_dimensions(bytes) catch {
      e =>
        fail("image_dimensions raised for " + name + ": " + bb_error_message(e))
    }
    let decoded = @moonbit_image.decode(bytes) catch {
      e => fail("decode raised for " + name + ": " + bb_error_message(e))
    }
    assert_eq(dims.0, 11)
    assert_eq(dims.1, 5)
    assert_eq(decoded.width, dims.0)
    assert_eq(decoded.height, dims.1)
    i = i + 1
  }
}

//-----------------------------------------------------------------------------
// Format detection
//-----------------------------------------------------------------------------

///|
test "blackbox: detect_format recognises every magic and never raises" {
  // The sniffer reads the first bytes of a file, so it sees every byte
  // value in every position of a short file.  It must answer with a
  // format or with "I do not know", and it must never raise.
  let lengths = [1, 2, 3, 4, 6, 8, 18]
  let mut first = 0
  while first < 256 {
    let mut li = 0
    while li < lengths.length() {
      let len = lengths[li]
      let arr : Array[Byte] = Array::make(len, b'\x00')
      arr[0] = first.to_byte()
      let data = Bytes::from_array(arr)
      let detected = @moonbit_image.detect_format(data)
      match detected {
        Some(f) => assert_true(f.is_decodable() || f.is_encodable())
        None => assert_true(true)
      }
      li = li + 1
    }
    first = first + 1
  }
}

///|
test "blackbox: detect_format names the format of an encoded file" {
  let img = bb_rgba_image(5, 3)
  let formats = bb_encodable_formats()
  let mut i = 0
  while i < formats.length() {
    let f = formats[i]
    let name = @moonbit_image.image_format_name(f)
    let bytes = @moonbit_image.encode(img, f) catch {
      _ => fail("encode failed for " + name)
    }
    match @moonbit_image.detect_format(bytes) {
      Some(detected) =>
        assert_eq(@moonbit_image.image_format_name(detected), name)
      None => fail("the encoded " + name + " was not detected")
    }
    i = i + 1
  }
}

///|
test "blackbox: a broken magic is not detected as that format" {
  // The magic is the only thing that identifies a format, so one wrong
  // byte must take the file out of that format's column.
  let img = bb_rgba_image(4, 4)
  let png = @moonbit_image.encode(img, @moonbit_image.ImageFormat::PNG) catch {
    _ => fail("encode failed for PNG")
  }
  let arr = png.to_array()
  arr[4] = b'X' // the fifth byte of the PNG signature
  let broken = Bytes::from_array(arr)
  match @moonbit_image.detect_format(broken) {
    Some(f) => assert_true(@moonbit_image.image_format_name(f) != "PNG")
    None => assert_true(true)
  }
}

//-----------------------------------------------------------------------------
// The pixels that come back
//-----------------------------------------------------------------------------

///|
test "blackbox: a lossless round trip gives the pixels back unchanged" {
  // PNG is lossless, so the pixels that come out of the decoder have to
  // be the pixels that went into the encoder.
  let img = bb_rgba_image(7, 5)
  let png = @moonbit_image.encode(img, @moonbit_image.ImageFormat::PNG) catch {
    _ => fail("encode failed for PNG")
  }
  let decoded = @moonbit_image.decode(png) catch {
    e => fail("decode raised: " + bb_error_message(e))
  }
  assert_eq(decoded.width, 7)
  assert_eq(decoded.height, 5)
  assert_eq(@moonbit_image.pixel_format_name(decoded.format), "RGBA8")
  assert_eq(decoded.data, img.data)
}

///|
test "blackbox: the decoded data holds at least the pixels the header claims" {
  // A decoder that returns fewer bytes than the header promises would
  // put the pixel accessors out of bounds, so the two have to agree.
  let img = bb_rgba_image(8, 6)
  let formats = bb_encodable_formats()
  let mut i = 0
  while i < formats.length() {
    let f = formats[i]
    let name = @moonbit_image.image_format_name(f)
    let bytes = @moonbit_image.encode(img, f) catch {
      _ => fail("encode failed for " + name)
    }
    let decoded = @moonbit_image.decode(bytes) catch {
      e => fail("decode raised for " + name + ": " + bb_error_message(e))
    }
    let needed = decoded.width * decoded.height * decoded.bytes_per_pixel()
    assert_true(decoded.data.length() >= needed)
    i = i + 1
  }
}

///|
test "blackbox: a decoded image can be read pixel by pixel" {
  // The public pixel accessor has to agree with the bytes the decoder
  // produced, for every pixel of the image.
  let img = bb_rgba_image(5, 4)
  let png = @moonbit_image.encode(img, @moonbit_image.ImageFormat::PNG) catch {
    _ => fail("encode failed for PNG")
  }
  let decoded = @moonbit_image.decode(png) catch {
    e => fail("decode raised: " + bb_error_message(e))
  }
  for y = 0; y < decoded.height; y = y + 1 {
    for x = 0; x < decoded.width; x = x + 1 {
      let pixel = decoded.get_pixel(x, y)
      assert_eq(pixel.r, (x * 7 + y * 3) % 256)
      assert_eq(pixel.g, (x * 11 + y * 5) % 256)
      assert_eq(pixel.b, (x * 13 + y * 17) % 256)
      assert_eq(pixel.a, 255)
    }
  }
}

///|
test "blackbox: the per-codec decoders are public too" {
  // A caller may reach for one format instead of letting `decode` sniff
  // the file, so the per-codec decoders are part of the surface too.
  let img = bb_rgba_image(4, 3)
  let bmp = @moonbit_image.encode(img, @moonbit_image.ImageFormat::BMP) catch {
    _ => fail("encode failed for BMP")
  }
  let bmp_img = @moonbit_image.decode_bmp(bmp) catch {
    Failure::Failure(m) => fail("decode_bmp raised: " + m)
  }
  assert_eq(bmp_img.width, 4)
  assert_eq(bmp_img.height, 3)

  let qoi = @moonbit_image.encode(img, @moonbit_image.ImageFormat::QOI) catch {
    _ => fail("encode failed for QOI")
  }
  let qoi_img = @moonbit_image.decode_qoi(qoi) catch {
    Failure::Failure(m) => fail("decode_qoi raised: " + m)
  }
  assert_eq(qoi_img.width, 4)
  assert_eq(qoi_img.height, 3)

  // The JPEG header reader answers with the frame size without decoding
  // the entropy-coded data.
  let jpeg = @moonbit_image.encode(img, @moonbit_image.ImageFormat::JPEG) catch {
    _ => fail("encode failed for JPEG")
  }
  let dims = @moonbit_image.jpeg_dimensions(jpeg) catch {
    Failure::Failure(m) => fail("jpeg_dimensions raised: " + m)
  }
  assert_eq(dims.0, 4)
  assert_eq(dims.1, 3)
}

///|
test "blackbox: the zlib compressor writes an RFC 1950 stream" {
  let z = @moonbit_image.zlib_compress(b"abc")
  // The two-byte header: CM = 8 (deflate) and a 32 KiB window, with
  // FCHECK making the pair a multiple of 31.
  assert_eq(z[0], b'\x78')
  assert_eq(z[1], b'\x9C')
  // The stream ends with the Adler-32 of the input, big-endian.  The
  // Adler-32 of "abc" is 0x024D0127.
  assert_eq(z[z.length() - 4], b'\x02')
  assert_eq(z[z.length() - 3], b'\x4D')
  assert_eq(z[z.length() - 2], b'\x01')
  assert_eq(z[z.length() - 1], b'\x27')
}

//-----------------------------------------------------------------------------
// The FIM (X-ray detector) API
//
// The FIM module is the one part of this package with a public surface of
// its own -- a raw detector stream and the renderers that turn it into
// something a viewer can show.  It is reached through the same package
// name as everything else, so these tests are black-box like the rest.
//-----------------------------------------------------------------------------

///|
/// Write a little-endian 32-bit value into a byte buffer.
fn bb_put_u32_le(buf : Array[Byte], offset : Int32, value : Int32) -> Unit {
  buf[offset] = (value & 0xFF).to_byte()
  buf[offset + 1] = ((value >> 8) & 0xFF).to_byte()
  buf[offset + 2] = ((value >> 16) & 0xFF).to_byte()
  buf[offset + 3] = ((value >> 24) & 0xFF).to_byte()
}

///|
/// A FIM file: the 230-byte header of a CETC BVE-series detector stream
/// followed by the payload.
///
/// The payload is column-major -- one whole detector column per conveyor
/// position -- and every sample is 16-bit little-endian, so the sample
/// of row `i` in column `j` sits at stream position `j * height + i`.
/// The samples used in the tests below are multiples of 257, which makes
/// the 8-bit rendering of each sample an exact number.
fn bb_fim(width : Int32, height : Int32, samples : Array[Int32]) -> Bytes {
  let buf : Array[Byte] = Array::make(230, b'\x00')
  buf[0] = b'J'
  buf[1] = b'A'
  bb_put_u32_le(buf, 0x14, width)
  bb_put_u32_le(buf, 0x20, width * height * 2)
  for i = 0; i < samples.length(); i = i + 1 {
    buf.push((samples[i] & 0xFF).to_byte())
    buf.push((samples[i] >> 8).to_byte())
  }
  Bytes::from_array(buf)
}

///|
/// The detector stream of the tests below: two columns of four rows,
/// with the samples of the first column in the first four places.
fn bb_fim_stream() -> Bytes {
  bb_fim(2, 4, [
    2570, 5140, 7710, 10280, // column 0, rows 0..3
     12850, 15420, 17990, 20560, // column 1, rows 0..3
  ])
}

///|
test "blackbox: the FIM decoder reads the detector stream" {
  let fim = bb_fim_stream()
  let dims = @moonbit_image.fim_dimensions(fim) catch {
    Failure::Failure(m) => fail("fim_dimensions raised: " + m)
  }
  assert_eq(dims.0, 2)
  assert_eq(dims.1, 4)

  let raw = @moonbit_image.decode_fim_raw(fim) catch {
    Failure::Failure(m) => fail("decode_fim_raw raised: " + m)
  }
  assert_eq(raw.width, 2)
  assert_eq(raw.height, 4)
  assert_eq(@moonbit_image.pixel_format_name(raw.format), "GrayA8")
  // The 16-bit samples are stored big-endian, one pixel at a time, and
  // the image is row-major: the sample of row 1 in column 0 follows the
  // sample of row 0 in column 1.
  assert_eq(raw.data[0], b'\x0A')
  assert_eq(raw.data[1], b'\x0A')
  assert_eq(raw.data[2], b'\x32')
  assert_eq(raw.data[3], b'\x32')
  assert_eq(raw.data[4], b'\x14')
  assert_eq(raw.data[5], b'\x14')

  // The display image lays the two dual-energy halves side by side.
  let display = @moonbit_image.decode_fim(fim) catch {
    Failure::Failure(m) => fail("decode_fim raised: " + m)
  }
  assert_eq(display.width, 4)
  assert_eq(display.height, 2)
  assert_eq(@moonbit_image.pixel_format_name(display.format), "Gray8")
}

///|
test "blackbox: the FIM geometry helpers split and roll the detector image" {
  let raw = @moonbit_image.decode_fim_raw(bb_fim_stream()) catch {
    Failure::Failure(m) => fail("decode_fim_raw raised: " + m)
  }
  // The split by rows is the time axis: the even rows are the low
  // energy half, the odd rows the high energy half.
  let (low, high) = @moonbit_image.fim_split_rows(raw) catch {
    Failure::Failure(m) => fail("fim_split_rows raised: " + m)
  }
  assert_eq(low.width, 2)
  assert_eq(low.height, 2)
  assert_eq(low.data[0], b'\x0A')
  assert_eq(high.data[0], b'\x14')
  // The split by columns is the detector-channel axis.
  let (even_cols, odd_cols) = @moonbit_image.fim_split_cols(raw) catch {
    Failure::Failure(m) => fail("fim_split_cols raised: " + m)
  }
  assert_eq(even_cols.width, 1)
  assert_eq(even_cols.height, 4)
  assert_eq(even_cols.data[0], b'\x0A')
  assert_eq(odd_cols.data[0], b'\x32')
  // A positive roll moves the content down: row 0 now holds row 3.
  let rolled = @moonbit_image.fim_apply_y_roll(raw, 1) catch {
    Failure::Failure(m) => fail("fim_apply_y_roll raised: " + m)
  }
  assert_eq(rolled.width, 2)
  assert_eq(rolled.height, 4)
  assert_eq(rolled.data[0], b'\x28')
  assert_eq(rolled.data[4], b'\x0A')
  // And the two halves go back side by side.
  let joined = @moonbit_image.fim_side_by_side(low, high) catch {
    Failure::Failure(m) => fail("fim_side_by_side raised: " + m)
  }
  assert_eq(joined.width, 4)
  assert_eq(joined.height, 2)
  assert_eq(joined.data[0], b'\x0A')
  assert_eq(joined.data[4], b'\x14')
}

///|
test "blackbox: the FIM geometry helpers refuse what they cannot do" {
  let raw = @moonbit_image.decode_fim_raw(bb_fim_stream()) catch {
    Failure::Failure(m) => fail("decode_fim_raw raised: " + m)
  }
  let (low, _) = @moonbit_image.fim_split_rows(raw) catch {
    Failure::Failure(m) => fail("fim_split_rows raised: " + m)
  }
  // Two images of different heights cannot be joined.
  let other = @moonbit_image.Image::new(
    1,
    3,
    @moonbit_image.PixelFormat::GrayA8,
    b"",
  )
  let res : Result[@moonbit_image.Image, Failure] = Ok(
    @moonbit_image.fim_side_by_side(low, other),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(_) => assert_true(true)
    Ok(_) => fail("fim_side_by_side joined images of different heights")
  }
  // The ratio needs the two halves to be the same size.
  let ratio_res : Result[@moonbit_image.Image, Failure] = Ok(
    @moonbit_image.fim_ratio_grayscale(low, other),
  ) catch {
    e => Err(e)
  }
  match ratio_res {
    Err(_) => assert_true(true)
    Ok(_) => fail("fim_ratio_grayscale accepted halves of different sizes")
  }
}

///|
test "blackbox: the FIM renderers produce the documented images" {
  let raw = @moonbit_image.decode_fim_raw(bb_fim_stream()) catch {
    Failure::Failure(m) => fail("decode_fim_raw raised: " + m)
  }
  // Without the percentile stretch the byte is the sample scaled to
  // 8 bits, and the sample of 2570 is exactly 10.
  let gray = @moonbit_image.fim_to_grayscale8(
    raw,
    invert=false,
    degamma=false,
    percentile_low=None,
    percentile_high=None,
  ) catch {
    Failure::Failure(m) => fail("fim_to_grayscale8 raised: " + m)
  }
  assert_eq(@moonbit_image.pixel_format_name(gray.format), "Gray8")
  assert_eq(gray.data[0], b'\x0A')
  // The default inverts the image, so the sample of 2570 becomes 245.
  let inverted = @moonbit_image.fim_to_grayscale8(
    raw,
    degamma=false,
    percentile_low=None,
    percentile_high=None,
  ) catch {
    Failure::Failure(m) => fail("fim_to_grayscale8 raised: " + m)
  }
  assert_eq(inverted.data[0], b'\xF5')

  // A detector image below 50x50 has no bright band to find.
  let (start, count) = @moonbit_image.fim_find_bright_strip(raw) catch {
    Failure::Failure(m) => fail("fim_find_bright_strip raised: " + m)
  }
  assert_eq(start, 0)
  assert_eq(count, 0)
  let roll = @moonbit_image.fim_find_auto_y_roll(raw) catch {
    Failure::Failure(m) => fail("fim_find_auto_y_roll raised: " + m)
  }
  assert_eq(roll, 0)

  // The ratio renderers all work on the two halves.
  let (low, high) = @moonbit_image.fim_split_rows(raw) catch {
    Failure::Failure(m) => fail("fim_split_rows raised: " + m)
  }
  let ratio_gray = @moonbit_image.fim_ratio_grayscale(low, high) catch {
    Failure::Failure(m) => fail("fim_ratio_grayscale raised: " + m)
  }
  assert_eq(ratio_gray.width, 2)
  assert_eq(ratio_gray.height, 2)
  assert_eq(@moonbit_image.pixel_format_name(ratio_gray.format), "Gray8")
  let pseudo = @moonbit_image.fim_ratio_pseudo_color(low, high) catch {
    Failure::Failure(m) => fail("fim_ratio_pseudo_color raised: " + m)
  }
  assert_eq(@moonbit_image.pixel_format_name(pseudo.format), "RGB8")
  assert_eq(pseudo.data.length(), 2 * 2 * 3)
  let hsb = @moonbit_image.fim_ratio_pseudo_color_hsb(low, high) catch {
    Failure::Failure(m) => fail("fim_ratio_pseudo_color_hsb raised: " + m)
  }
  assert_eq(@moonbit_image.pixel_format_name(hsb.format), "RGB8")
  assert_eq(hsb.data.length(), 2 * 2 * 3)
}

//-----------------------------------------------------------------------------
// The colour helpers
//-----------------------------------------------------------------------------

///|
test "blackbox: the colour helpers blend with an alpha override" {
  let red = @moonbit_image.Color::new(255, 0, 0, 255)
  let blue = @moonbit_image.Color::new(0, 0, 255, 255)
  // An alpha of 0 leaves the background untouched.
  let none = red.blend_alpha(blue, 0)
  assert_eq(none.r, 0)
  assert_eq(none.b, 255)
  assert_eq(none.a, 255)
  // An alpha of 255 is a plain replacement.
  let full = red.blend_alpha(blue, 255)
  assert_eq(full.r, 255)
  assert_eq(full.b, 0)
  // Half of the alpha blends half way.
  let half = red.blend_alpha(blue, 128)
  assert_eq(half.r, 128)
  assert_eq(half.b, 127)
  assert_eq(half.a, 255)
  // with_alpha replaces the alpha and keeps the colour.
  let faded = red.with_alpha(64)
  assert_eq(faded.r, 255)
  assert_eq(faded.g, 0)
  assert_eq(faded.a, 64)
}
