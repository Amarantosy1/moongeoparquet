///|
/// Minimal Thrift Compact encoder helper for building authentic binary Parquet
/// test files (GeoParquet 1.1 covering.bbox & 2.0 native GeospatialStatistics).
priv struct CompactWriter {
  buf : @buffer.Buffer
  last_field_stack : Array[Int32]
  mut last_field : Int32
}

///|
fn CompactWriter::new() -> CompactWriter {
  { buf: @buffer.Buffer(), last_field_stack: [], last_field: 0, }
}

///|
fn CompactWriter::write_varint_u64(self : CompactWriter, v0 : UInt64) -> Unit {
  let mut v = v0
  while true {
    if (v & 0x7fUL) == v {
      self.buf.write_byte(v.to_byte())
      return
    }
    self.buf.write_byte(((v & 0x7fUL) | 0x80UL).to_byte())
    v = v >> 7
  }
}

///|
fn zigzag_i32(v : Int32) -> UInt64 {
  let u = v.to_int64()
  ((u << 1) ^ (u >> 63)).reinterpret_as_uint64()
}

///|
fn zigzag_i64(v : Int64) -> UInt64 {
  ((v << 1) ^ (v >> 63)).reinterpret_as_uint64()
}

///|
fn CompactWriter::enter(self : CompactWriter) -> Unit {
  self.last_field_stack.push(self.last_field)
  self.last_field = 0
}

///|
fn CompactWriter::leave(self : CompactWriter) -> Unit {
  self.buf.write_byte(b'\x00')
  match self.last_field_stack.pop() {
    Some(prev) => self.last_field = prev
    None => self.last_field = 0
  }
}

///|
fn CompactWriter::field(
  self : CompactWriter,
  id : Int32,
  type_id : Int32,
) -> Unit {
  let delta = id - self.last_field
  if delta > 0 && delta <= 15 {
    self.buf.write_byte(((delta << 4) | type_id).to_byte())
  } else {
    self.buf.write_byte(type_id.to_byte())
    self.write_varint_u64(zigzag_i32(id))
  }
  self.last_field = id
}

///|
fn CompactWriter::write_i32(self : CompactWriter, v : Int32) -> Unit {
  self.write_varint_u64(zigzag_i32(v))
}

///|
fn CompactWriter::write_i64(self : CompactWriter, v : Int64) -> Unit {
  self.write_varint_u64(zigzag_i64(v))
}

///|
fn CompactWriter::write_double(self : CompactWriter, v : Double) -> Unit {
  self.buf.write_double_le(v)
}

///|
fn CompactWriter::write_string(self : CompactWriter, s : String) -> Unit {
  let raw = @utf8.encode(s)
  self.write_varint_u64(raw.length().to_uint64())
  self.buf.write_bytesview(raw[:])
}

///|
fn CompactWriter::write_binary(self : CompactWriter, raw : Bytes) -> Unit {
  self.write_varint_u64(raw.length().to_uint64())
  self.buf.write_bytesview(raw[:])
}

///|
fn CompactWriter::write_list_header(
  self : CompactWriter,
  elem_type : Int32,
  count : Int32,
) -> Unit {
  if count < 15 {
    self.buf.write_byte(((count << 4) | elem_type).to_byte())
  } else {
    self.buf.write_byte((0xf0 | elem_type).to_byte())
    self.write_varint_u64(count.to_uint64())
  }
}

///|
fn wrap_as_parquet_file(body_size : Int32, footer_bytes : Bytes) -> Bytes {
  let out = @buffer.Buffer(capacity=body_size + footer_bytes.length() + 12)
  out.write_bytesview(@utf8.encode("PAR1")[:])
  for i = 0; i < body_size; i = i + 1 {
    out.write_byte(b'\x00')
  }
  out.write_bytesview(footer_bytes[:])
  let flen = footer_bytes.length()
  out.write_byte((flen & 0xff).to_byte())
  out.write_byte(((flen >> 8) & 0xff).to_byte())
  out.write_byte(((flen >> 16) & 0xff).to_byte())
  out.write_byte(((flen >> 24) & 0xff).to_byte())
  out.write_bytesview(@utf8.encode("PAR1")[:])
  out.to_bytes()
}

///|
fn build_geoparquet_20_footer_bytes() -> Bytes {
  let w = CompactWriter::new()
  w.enter()
  // 1: version = 2
  w.field(1, 5)
  w.write_i32(2)
  // 2: schema = [root, geometry(GEOMETRY)]
  w.field(2, 9)
  w.write_list_header(12, 2)
  // root element
  w.enter()
  w.field(4, 8)
  w.write_string("schema")
  w.field(5, 5)
  w.write_i32(1)
  w.leave()
  // geometry element with LogicalType field 17 (GEOMETRY)
  w.enter()
  w.field(1, 5)
  w.write_i32(6) // BYTE_ARRAY
  w.field(3, 5)
  w.write_i32(1) // OPTIONAL
  w.field(4, 8)
  w.write_string("geometry")
  w.field(10, 12) // LogicalType
  w.enter()
  w.field(17, 12) // GeometryType
  w.enter()
  w.field(1, 8)
  w.write_string("OGC:CRS84")
  w.leave()
  w.leave()
  w.leave()

  // 3: num_rows = 200
  w.field(3, 6)
  w.write_i64(200L)

  // 4: row_groups (2 row groups: RG0 Beijing, RG1 London)
  w.field(4, 9)
  w.write_list_header(12, 2)

  // RG0
  w.enter()
  w.field(1, 9)
  w.write_list_header(12, 1)
  w.enter()
  w.field(3, 12) // ColumnMetaData
  w.enter()
  w.field(1, 5)
  w.write_i32(6)
  w.field(3, 9)
  w.write_list_header(8, 1)
  w.write_string("geometry")
  w.field(4, 5)
  w.write_i32(6) // ZSTD
  w.field(5, 6)
  w.write_i64(100L)
  w.field(6, 6)
  w.write_i64(4000L)
  w.field(7, 6)
  w.write_i64(2000L)
  w.field(9, 6)
  w.write_i64(4L)
  w.field(17, 12) // GeospatialStatistics
  w.enter()
  w.field(1, 12) // BoundingBox
  w.enter()
  w.field(1, 7)
  w.write_double(116.0)
  w.field(2, 7)
  w.write_double(116.8)
  w.field(3, 7)
  w.write_double(39.5)
  w.field(4, 7)
  w.write_double(40.2)
  w.leave()
  w.field(2, 9)
  w.write_list_header(5, 1)
  w.write_i32(3) // Polygon
  w.leave()
  w.leave()
  w.leave()
  w.field(2, 6)
  w.write_i64(4000L)
  w.field(3, 6)
  w.write_i64(100L)
  w.leave()

  // RG1
  w.enter()
  w.field(1, 9)
  w.write_list_header(12, 1)
  w.enter()
  w.field(3, 12)
  w.enter()
  w.field(1, 5)
  w.write_i32(6)
  w.field(3, 9)
  w.write_list_header(8, 1)
  w.write_string("geometry")
  w.field(4, 5)
  w.write_i32(6)
  w.field(5, 6)
  w.write_i64(100L)
  w.field(6, 6)
  w.write_i64(4000L)
  w.field(7, 6)
  w.write_i64(2000L)
  w.field(9, 6)
  w.write_i64(2004L)
  w.field(17, 12)
  w.enter()
  w.field(1, 12)
  w.enter()
  w.field(1, 7)
  w.write_double(-0.5)
  w.field(2, 7)
  w.write_double(0.3)
  w.field(3, 7)
  w.write_double(51.2)
  w.field(4, 7)
  w.write_double(51.7)
  w.leave()
  w.leave()
  w.leave()
  w.leave()
  w.field(2, 6)
  w.write_i64(4000L)
  w.field(3, 6)
  w.write_i64(100L)
  w.leave()

  w.leave()
  w.buf.to_bytes()
}

///|
test "tail-only remote probe decodes GeoParquet 2.0 native GeospatialStatistics without reading body" {
  let footer_bytes = build_geoparquet_20_footer_bytes()
  // Simulate a 200 KiB Parquet body — tail probe of 4 KiB must read ONLY the tail!
  let fake_file = wrap_as_parquet_file(200000, footer_bytes)
  let mem = @io.MemoryRangeReader::new(fake_file)
  let audited = @io.AuditedRangeReader::new(mem, max_total_bytes=Some(8192L))

  let (footer, flen) = read_footer_via_reader(audited, tail_hint_bytes=4096L)
  assert_eq(flen, footer_bytes.length().to_int64())
  assert_eq(footer.row_groups.length(), 2)
  assert_eq(
    footer.schema[1].geo_logical_type,
    Some(Geometry(Some("OGC:CRS84"))),
  )

  // Prove ONLY 1 range request of 4096 bytes was issued (out of >200 KB file!)
  let r = audited.receipt(1, 4096L, true)
  assert_eq(r.actual_requests, 1)
  assert_eq(r.actual_bytes_received, 4096L)
  assert_eq(r.complete_result, true)

  // Extract spatial stats & prune against Beijing query -> keeps RG0, prunes RG1
  let sources = extract_row_group_spatial_sources(footer, "geometry", None)
  let beijing_query = @bbox.BBox::new_2d(116.2, 39.8, 116.5, 40.0)
  let decisions = @bbox.prune_row_groups(sources, beijing_query)
  match decisions[0] {
    @bbox.PruneDecision::Kept(_, _, false) => ()
    _ => assert_eq(true, false)
  }
  match decisions[1] {
    @bbox.PruneDecision::Pruned(_, _) => ()
    _ => assert_eq(true, false)
  }
}

///|
test "two-step tail probe fetches exact missing prefix when footer exceeds tail hint" {
  let footer_bytes = build_geoparquet_20_footer_bytes()
  let fake_file = wrap_as_parquet_file(50000, footer_bytes)
  let mem = @io.MemoryRangeReader::new(fake_file)
  let audited = @io.AuditedRangeReader::new(mem)

  // Force tail_hint_bytes = 32 (< footer_len) so reader must fetch exact missing prefix
  let (footer, flen) = read_footer_via_reader(audited, tail_hint_bytes=32L)
  assert_eq(footer.row_groups.length(), 2)
  let r = audited.receipt(2, flen + 8L, true)
  assert_eq(r.actual_requests, 2)
  // Exact byte equality: 0 bytes re-fetched!
  assert_eq(r.actual_bytes_received, flen + 8L)
}
