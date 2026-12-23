///|
const MAX_THRIFT_DEPTH : Int32 = 32

///|
/// Errors raised while probing or decoding a Parquet footer.
#derive(Debug, Eq)
pub suberror FooterError {
  InvalidMagic(String)
  TruncatedFooter(String)
  FooterTooLarge(Int64, Int64)
  ThriftError(String)
  IoFailure(String)
}

///|
/// Bounded Apache Thrift Compact Protocol (TCompactProtocol) reader.
priv struct CompactReader {
  buf : Bytes
  mut pos : Int32
  last_field_stack : Array[Int32]
  mut last_field : Int32
}

///|
fn CompactReader::new(buf : Bytes) -> CompactReader {
  { buf, pos: 0, last_field_stack: [], last_field: 0, }
}

///|
fn CompactReader::read_byte(self : CompactReader) -> Int32 raise FooterError {
  if self.pos >= self.buf.length() {
    raise ThriftError("unexpected EOF at offset " + self.pos.to_string())
  }
  let b = self.buf[self.pos].to_int()
  self.pos = self.pos + 1
  b
}

///|
fn CompactReader::read_varint_u64(
  self : CompactReader,
) -> UInt64 raise FooterError {
  let mut result = 0UL
  let mut shift = 0
  while true {
    if shift > 63 {
      raise ThriftError("varint overflow at offset " + self.pos.to_string())
    }
    let b = self.read_byte()
    result = result | ((b & 0x7f).to_uint64() << shift)
    if (b & 0x80) == 0 {
      return result
    }
    shift = shift + 7
  }
  result
}

///|
fn CompactReader::read_varint_i32(
  self : CompactReader,
) -> Int32 raise FooterError {
  let v = self.read_varint_u64()
  if v > 2147483647UL {
    raise ThriftError("i32 varint overflow at offset " + self.pos.to_string())
  }
  v.to_int()
}

///|
fn zigzag_decode_i32(n : UInt64) -> Int32 {
  let shifted = n >> 1
  let sign = 0UL - (n & 1UL)
  (shifted ^ sign).to_int()
}

///|
fn zigzag_decode_i64(n : UInt64) -> Int64 {
  let shifted = n >> 1
  let sign = 0UL - (n & 1UL)
  (shifted ^ sign).reinterpret_as_int64()
}

///|
fn CompactReader::read_i32(self : CompactReader) -> Int32 raise FooterError {
  zigzag_decode_i32(self.read_varint_u64())
}

///|
fn CompactReader::read_i64(self : CompactReader) -> Int64 raise FooterError {
  zigzag_decode_i64(self.read_varint_u64())
}

///|
fn CompactReader::read_double(self : CompactReader) -> Double raise FooterError {
  if self.pos + 8 > self.buf.length() {
    raise ThriftError("truncated double at offset " + self.pos.to_string())
  }
  let mut acc = 0L
  for i = 0; i < 8; i = i + 1 {
    acc = acc | (self.buf[self.pos + i].to_int64() << (i * 8))
  }
  self.pos = self.pos + 8
  acc.reinterpret_as_double()
}

///|
fn CompactReader::read_binary(self : CompactReader) -> Bytes raise FooterError {
  let len = self.read_varint_i32()
  if len < 0 || self.pos + len > self.buf.length() {
    raise ThriftError(
      "binary length " +
      len.to_string() +
      " out of bounds at " +
      self.pos.to_string(),
    )
  }
  let out = self.buf[self.pos:self.pos + len].to_owned()
  self.pos = self.pos + len
  out
}

///|
fn CompactReader::read_string(self : CompactReader) -> String raise FooterError {
  let raw = self.read_binary()
  @utf8.decode_lossy(raw[:])
}

///|
fn CompactReader::enter_struct(self : CompactReader) -> Unit raise FooterError {
  if self.last_field_stack.length() >= MAX_THRIFT_DEPTH {
    raise ThriftError("maximum Thrift struct nesting depth exceeded")
  }
  self.last_field_stack.push(self.last_field)
  self.last_field = 0
}

///|
fn CompactReader::leave_struct(self : CompactReader) -> Unit raise FooterError {
  match self.last_field_stack.pop() {
    Some(prev) => self.last_field = prev
    None => raise ThriftError("unbalanced Thrift struct stack")
  }
}

///|
/// Read next struct field header. Returns `(field_id, compact_type_id)`.
/// Returns `(0, 0)` on `T_STOP`.
fn CompactReader::read_field_header(
  self : CompactReader,
) -> (Int32, Int32) raise FooterError {
  let header = self.read_byte()
  if header == 0 {
    return (0, 0)
  }
  let type_id = header & 0x0f
  let delta = (header >> 4) & 0x0f
  let field_id = if delta == 0 {
    self.read_i32()
  } else {
    self.last_field + delta
  }
  self.last_field = field_id
  (field_id, type_id)
}

///|
/// Read compact list/set header returning `(elem_type_id, count)`.
fn CompactReader::read_list_header(
  self : CompactReader,
) -> (Int32, Int32) raise FooterError {
  let header = self.read_byte()
  let elem_type = header & 0x0f
  let size_nibble = (header >> 4) & 0x0f
  let count = if size_nibble == 0x0f {
    self.read_varint_i32()
  } else {
    size_nibble
  }
  if count < 0 {
    raise ThriftError("negative Thrift list count")
  }
  (elem_type, count)
}

///|
/// Recursively skip an unknown Thrift Compact value for forward compatibility.
fn CompactReader::skip_value(
  self : CompactReader,
  type_id : Int32,
  depth : Int32,
) -> Unit raise FooterError {
  if depth > MAX_THRIFT_DEPTH {
    raise ThriftError("Thrift skip recursion limit exceeded")
  }
  match type_id {
    1 | 2 => () // BOOL_TRUE / BOOL_FALSE encoded in field header
    3 => {
      let _ = self.read_byte()
    }
    4 | 5 | 6 => {
      let _ = self.read_varint_u64()
    }
    7 => {
      let _ = self.read_double()
    }
    8 => {
      let _ = self.read_binary()
    }
    9 | 10 => {
      let (elem_type, count) = self.read_list_header()
      for i = 0; i < count; i = i + 1 {
        if elem_type == 1 || elem_type == 2 {
          let _ = self.read_byte()
        } else {
          self.skip_value(elem_type, depth + 1)
        }
      }
    }
    11 => {
      let count = self.read_varint_i32()
      if count > 0 {
        let kv_types = self.read_byte()
        let k_type = (kv_types >> 4) & 0x0f
        let v_type = kv_types & 0x0f
        for i = 0; i < count; i = i + 1 {
          self.skip_value(k_type, depth + 1)
          self.skip_value(v_type, depth + 1)
        }
      }
    }
    12 => {
      self.enter_struct()
      while true {
        let (_, ft) = self.read_field_header()
        if ft == 0 {
          break
        }
        self.skip_value(ft, depth + 1)
      }
      self.leave_struct()
    }
    other =>
      raise ThriftError(
        "unsupported Thrift Compact type id: " + other.to_string(),
      )
  }
}

///|
fn read_i32_le(buf : Bytes, pos : Int32) -> Int32 raise FooterError {
  if pos < 0 || pos + 4 > buf.length() {
    raise TruncatedFooter("truncated little-endian i32 at " + pos.to_string())
  }
  buf[pos].to_int() |
  (buf[pos + 1].to_int() << 8) |
  (buf[pos + 2].to_int() << 16) |
  (buf[pos + 3].to_int() << 24)
}

///|
fn read_i64_le(buf : Bytes, pos : Int32) -> Int64 raise FooterError {
  if pos < 0 || pos + 8 > buf.length() {
    raise TruncatedFooter("truncated little-endian i64 at " + pos.to_string())
  }
  let mut acc = 0L
  for i = 0; i < 8; i = i + 1 {
    acc = acc | (buf[pos + i].to_int64() << (i * 8))
  }
  acc
}

///|
fn decode_stat_number(physical_type : Int32, raw : Bytes) -> Double? {
  // Parquet Type: 4 = FLOAT (4B), 5 = DOUBLE (8B)
  if physical_type == 4 && raw.length() == 4 {
    let bits = (read_i32_le(raw, 0) catch { _ => return None }).reinterpret_as_uint()
    Some(Float::reinterpret_from_uint(bits).to_double())
  } else if physical_type == 5 && raw.length() == 8 {
    let bits = read_i64_le(raw, 0) catch { _ => return None }
    Some(bits.reinterpret_as_double())
  } else {
    None
  }
}
