///|
/// Native Parquet 2.11+ geospatial logical types (`parquet.thrift` LogicalType fields 17 & 18).
#derive(Debug, Eq)
pub(all) enum GeoLogicalType {
  Geometry(String?)
  Geography(String?, Int32?)
}

///|
/// Parquet `SchemaElement` projection needed for GeoParquet 1.1/2.0 verification.
#derive(Debug, Eq)
pub(all) struct SchemaElement {
  name : String
  physical_type : Int32?
  repetition_type : Int32?
  num_children : Int32?
  geo_logical_type : GeoLogicalType?
}

///|
/// Key-value pair from Parquet `FileMetaData.key_value_metadata`.
#derive(Debug, Eq)
pub(all) struct KeyValuePair {
  key : String
  value : String?
}

///|
/// Raw column-chunk `Statistics` (field 12 of `ColumnMetaData`).
#derive(Debug, Eq)
pub(all) struct RawStatistics {
  null_count : Int64?
  min_value : Bytes?
  max_value : Bytes?
}

///|
/// Parquet 2.11+ `BoundingBox` inside `GeospatialStatistics`.
#derive(Debug, Eq)
pub(all) struct RawGeoBBox {
  xmin : Double
  xmax : Double
  ymin : Double
  ymax : Double
  zmin : Double?
  zmax : Double?
  mmin : Double?
  mmax : Double?
}

///|
/// Parquet 2.11+ `GeospatialStatistics` (field 17 of `ColumnMetaData`).
#derive(Debug, Eq)
pub(all) struct NativeGeospatialStats {
  bbox : RawGeoBBox?
  geospatial_types : Array[Int32]
}

///|
/// Column chunk location, compression, and statistics metadata.
#derive(Debug, Eq)
pub(all) struct ColumnChunkInfo {
  path_in_schema : Array[String]
  physical_type : Int32
  codec : Int32
  num_values : Int64
  total_uncompressed_size : Int64
  total_compressed_size : Int64
  data_page_offset : Int64
  dictionary_page_offset : Int64?
  statistics : RawStatistics?
  geospatial_statistics : NativeGeospatialStats?
}

///|
/// Row-group metadata slice extracted from `FileMetaData`.
#derive(Debug, Eq)
pub(all) struct RowGroupInfo {
  columns : Array[ColumnChunkInfo]
  total_byte_size : Int64
  num_rows : Int64
}

///|
/// Decoded Parquet `FileMetaData` footer.
#derive(Debug, Eq)
pub(all) struct ParquetFooter {
  version : Int32
  schema : Array[SchemaElement]
  num_rows : Int64
  row_groups : Array[RowGroupInfo]
  key_value_metadata : Array[KeyValuePair]
  created_by : String?
}

///|
fn parse_geometry_type(
  reader : CompactReader,
) -> GeoLogicalType raise FooterError {
  reader.enter_struct()
  let mut crs : String? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    if fid == 1 && ft == 8 {
      crs = Some(reader.read_string())
    } else {
      reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  Geometry(crs)
}

///|
fn parse_geography_type(
  reader : CompactReader,
) -> GeoLogicalType raise FooterError {
  reader.enter_struct()
  let mut crs : String? = None
  let mut algo : Int32? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    if fid == 1 && ft == 8 {
      crs = Some(reader.read_string())
    } else if fid == 2 && ft == 5 {
      algo = Some(reader.read_i32())
    } else {
      reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  Geography(crs, algo)
}

///|
fn parse_logical_type(
  reader : CompactReader,
) -> GeoLogicalType? raise FooterError {
  reader.enter_struct()
  let mut geo : GeoLogicalType? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    if fid == 17 && ft == 12 {
      geo = Some(parse_geometry_type(reader))
    } else if fid == 18 && ft == 12 {
      geo = Some(parse_geography_type(reader))
    } else {
      reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  geo
}

///|
fn parse_schema_element(
  reader : CompactReader,
) -> SchemaElement raise FooterError {
  reader.enter_struct()
  let mut name = ""
  let mut physical_type : Int32? = None
  let mut repetition_type : Int32? = None
  let mut num_children : Int32? = None
  let mut geo_logical_type : GeoLogicalType? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 5) => physical_type = Some(reader.read_i32())
      (3, 5) => repetition_type = Some(reader.read_i32())
      (4, 8) => name = reader.read_string()
      (5, 5) => num_children = Some(reader.read_i32())
      (10, 12) => geo_logical_type = parse_logical_type(reader)
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { name, physical_type, repetition_type, num_children, geo_logical_type, }
}

///|
fn parse_statistics(reader : CompactReader) -> RawStatistics raise FooterError {
  reader.enter_struct()
  let mut null_count : Int64? = None
  let mut min_deprecated : Bytes? = None
  let mut max_deprecated : Bytes? = None
  let mut min_value : Bytes? = None
  let mut max_value : Bytes? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 8) => max_deprecated = Some(reader.read_binary())
      (2, 8) => min_deprecated = Some(reader.read_binary())
      (3, 6) => null_count = Some(reader.read_i64())
      (5, 8) => max_value = Some(reader.read_binary())
      (6, 8) => min_value = Some(reader.read_binary())
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  let final_min = match min_value {
    Some(v) => Some(v)
    None => min_deprecated
  }
  let final_max = match max_value {
    Some(v) => Some(v)
    None => max_deprecated
  }
  { null_count, min_value: final_min, max_value: final_max, }
}

///|
fn parse_raw_geo_bbox(reader : CompactReader) -> RawGeoBBox raise FooterError {
  reader.enter_struct()
  let mut xmin = 0.0
  let mut xmax = 0.0
  let mut ymin = 0.0
  let mut ymax = 0.0
  let mut zmin : Double? = None
  let mut zmax : Double? = None
  let mut mmin : Double? = None
  let mut mmax : Double? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 7) => xmin = reader.read_double()
      (2, 7) => xmax = reader.read_double()
      (3, 7) => ymin = reader.read_double()
      (4, 7) => ymax = reader.read_double()
      (5, 7) => zmin = Some(reader.read_double())
      (6, 7) => zmax = Some(reader.read_double())
      (7, 7) => mmin = Some(reader.read_double())
      (8, 7) => mmax = Some(reader.read_double())
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { xmin, xmax, ymin, ymax, zmin, zmax, mmin, mmax, }
}

///|
fn parse_geospatial_statistics(
  reader : CompactReader,
) -> NativeGeospatialStats raise FooterError {
  reader.enter_struct()
  let mut bbox : RawGeoBBox? = None
  let geospatial_types : Array[Int32] = []
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    if fid == 1 && ft == 12 {
      bbox = Some(parse_raw_geo_bbox(reader))
    } else if fid == 2 && ft == 9 {
      let (_, count) = reader.read_list_header()
      for i = 0; i < count; i = i + 1 {
        geospatial_types.push(reader.read_i32())
      }
    } else {
      reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { bbox, geospatial_types, }
}

///|
fn parse_column_metadata(
  reader : CompactReader,
) -> ColumnChunkInfo raise FooterError {
  reader.enter_struct()
  let mut physical_type = 0
  let path_in_schema : Array[String] = []
  let mut codec = 0
  let mut num_values = 0L
  let mut total_uncompressed_size = 0L
  let mut total_compressed_size = 0L
  let mut data_page_offset = 0L
  let mut dictionary_page_offset : Int64? = None
  let mut statistics : RawStatistics? = None
  let mut geospatial_statistics : NativeGeospatialStats? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 5) => physical_type = reader.read_i32()
      (3, 9) => {
        let (_, count) = reader.read_list_header()
        for i = 0; i < count; i = i + 1 {
          path_in_schema.push(reader.read_string())
        }
      }
      (4, 5) => codec = reader.read_i32()
      (5, 6) => num_values = reader.read_i64()
      (6, 6) => total_uncompressed_size = reader.read_i64()
      (7, 6) => total_compressed_size = reader.read_i64()
      (9, 6) => data_page_offset = reader.read_i64()
      (11, 6) => dictionary_page_offset = Some(reader.read_i64())
      (12, 12) => statistics = Some(parse_statistics(reader))
      (17, 12) =>
        geospatial_statistics = Some(parse_geospatial_statistics(reader))
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  {
    path_in_schema,
    physical_type,
    codec,
    num_values,
    total_uncompressed_size,
    total_compressed_size,
    data_page_offset,
    dictionary_page_offset,
    statistics,
    geospatial_statistics,
  }
}

///|
fn parse_column_chunk(
  reader : CompactReader,
) -> ColumnChunkInfo raise FooterError {
  reader.enter_struct()
  let mut info : ColumnChunkInfo? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    if fid == 3 && ft == 12 {
      info = Some(parse_column_metadata(reader))
    } else {
      reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  match info {
    Some(v) => v
    None => raise ThriftError("ColumnChunk missing embedded ColumnMetaData")
  }
}

///|
fn parse_row_group(reader : CompactReader) -> RowGroupInfo raise FooterError {
  reader.enter_struct()
  let columns : Array[ColumnChunkInfo] = []
  let mut total_byte_size = 0L
  let mut num_rows = 0L
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 9) => {
        let (_, count) = reader.read_list_header()
        for i = 0; i < count; i = i + 1 {
          columns.push(parse_column_chunk(reader))
        }
      }
      (2, 6) => total_byte_size = reader.read_i64()
      (3, 6) => num_rows = reader.read_i64()
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { columns, total_byte_size, num_rows, }
}

///|
fn parse_key_value(reader : CompactReader) -> KeyValuePair raise FooterError {
  reader.enter_struct()
  let mut key = ""
  let mut value : String? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 8) => key = reader.read_string()
      (2, 8) => value = Some(reader.read_string())
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { key, value, }
}

///|
/// Parse a Thrift-Compact-encoded Parquet `FileMetaData` byte buffer.
pub fn parse_parquet_footer(
  footer_bytes : Bytes,
) -> ParquetFooter raise FooterError {
  let reader = CompactReader::new(footer_bytes)
  reader.enter_struct()
  let mut version = 0
  let schema : Array[SchemaElement] = []
  let mut num_rows = 0L
  let row_groups : Array[RowGroupInfo] = []
  let key_value_metadata : Array[KeyValuePair] = []
  let mut created_by : String? = None
  while true {
    let (fid, ft) = reader.read_field_header()
    if ft == 0 {
      break
    }
    match (fid, ft) {
      (1, 5) => version = reader.read_i32()
      (2, 9) => {
        let (_, count) = reader.read_list_header()
        for i = 0; i < count; i = i + 1 {
          schema.push(parse_schema_element(reader))
        }
      }
      (3, 6) => num_rows = reader.read_i64()
      (4, 9) => {
        let (_, count) = reader.read_list_header()
        for i = 0; i < count; i = i + 1 {
          row_groups.push(parse_row_group(reader))
        }
      }
      (5, 9) => {
        let (_, count) = reader.read_list_header()
        for i = 0; i < count; i = i + 1 {
          key_value_metadata.push(parse_key_value(reader))
        }
      }
      (6, 8) => created_by = Some(reader.read_string())
      _ => reader.skip_value(ft, 0)
    }
  }
  reader.leave_struct()
  { version, schema, num_rows, row_groups, key_value_metadata, created_by, }
}

///|
fn verify_par1_magic(buf : Bytes, offset : Int32) -> Unit raise FooterError {
  if offset < 0 || offset + 4 > buf.length() {
    raise TruncatedFooter("missing trailing PAR1 magic")
  }
  if buf[offset] != b'P' ||
    buf[offset + 1] != b'A' ||
    buf[offset + 2] != b'R' ||
    buf[offset + 3] != b'1' {
    raise InvalidMagic("trailing bytes are not PAR1")
  }
}

///|
/// Tail-only Parquet footer loader operating strictly via `AuditedRangeReader`.
///
/// Fetches only `tail_hint_bytes` from the end of the remote/local object; if
/// the Thrift footer exceeds `tail_hint_bytes`, fetches only the remaining prefix
/// bytes without re-transferring the tail. Returns `(ParquetFooter, footer_len)`.
pub fn[R : @io.ByteRangeReader] read_footer_via_reader(
  audited : @io.AuditedRangeReader[R],
  tail_hint_bytes~ : Int64 = 65536L,
  max_footer_bytes~ : Int64 = 16777216L,
) -> (ParquetFooter, Int64) raise FooterError {
  let file_size = match audited.total_size() {
    Some(sz) => sz
    None => raise IoFailure("ByteRangeReader did not report total_size")
  }
  let probe_span = @range.plan_footer_probe(file_size, tail_hint_bytes) catch {
    err => raise IoFailure(err.to_string())
  }
  let tail_bytes = audited.fetch(probe_span) catch {
    err => raise IoFailure(err.to_string())
  }
  let tail_len = tail_bytes.length()
  if tail_len < 8 {
    raise TruncatedFooter("tail probe shorter than 8 bytes")
  }
  verify_par1_magic(tail_bytes, tail_len - 4)
  let footer_len_i32 = read_i32_le(tail_bytes, tail_len - 8)
  if footer_len_i32 <= 0 {
    raise TruncatedFooter("non-positive footer length")
  }
  let footer_len = footer_len_i32.to_int64()
  if footer_len > max_footer_bytes {
    raise FooterTooLarge(footer_len, max_footer_bytes)
  }
  if footer_len + 12L > file_size {
    raise TruncatedFooter("declared footer length exceeds file size")
  }

  let footer_start = file_size - 8L - footer_len
  let footer_bytes = if footer_start >= probe_span.start {
    let rel_start = (footer_start - probe_span.start).to_int()
    tail_bytes[rel_start:rel_start + footer_len_i32].to_owned()
  } else {
    let missing_span : @range.ByteSpan = {
      start: footer_start,
      end: probe_span.start,
    }
    let prefix_bytes = audited.fetch(missing_span) catch {
      err => raise IoFailure(err.to_string())
    }
    let buf = @buffer.Buffer(capacity=footer_len_i32)
    buf.write_bytesview(prefix_bytes[:])
    buf.write_bytesview(tail_bytes[0:tail_len - 8])
    buf.to_bytes()
  }
  (parse_parquet_footer(footer_bytes), footer_len)
}

///|
/// Look up the GeoParquet `geo` JSON metadata string in `key_value_metadata`.
pub fn ParquetFooter::geo_json_metadata(self : ParquetFooter) -> String? {
  for i = 0; i < self.key_value_metadata.length(); i = i + 1 {
    if self.key_value_metadata[i].key == "geo" {
      return self.key_value_metadata[i].value
    }
  }
  None
}

///|
/// Return the exact physical byte span `[start, end)` of a column chunk.
pub fn column_chunk_byte_span(chunk : ColumnChunkInfo) -> @range.ByteSpan {
  let start = match chunk.dictionary_page_offset {
    Some(d) =>
      if d > 0L && d < chunk.data_page_offset {
        d
      } else {
        chunk.data_page_offset
      }
    None => chunk.data_page_offset
  }
  { start, end: start + chunk.total_compressed_size, }
}

///|
fn path_equals(a : Array[String], b : Array[String]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
fn find_chunk_by_path(
  rg : RowGroupInfo,
  path : Array[String],
) -> ColumnChunkInfo? {
  for i = 0; i < rg.columns.length(); i = i + 1 {
    if path_equals(rg.columns[i].path_in_schema, path) {
      return Some(rg.columns[i])
    }
  }
  None
}

///|
fn classify_parquet_crs(crs_opt : String?) -> @bbox.CrsClass {
  match crs_opt {
    None => @bbox.CrsClass::GeographicCrs84
    Some("") | Some("OGC:CRS84") | Some("OGC:CRS84h") | Some("EPSG:4326") =>
      @bbox.CrsClass::GeographicCrs84
    Some(other) =>
      if other.contains("EPSG:3857") || other.contains("ProjectedCRS") {
        @bbox.CrsClass::Projected(other)
      } else {
        @bbox.CrsClass::Unknown(other)
      }
  }
}

///|
/// Extract unified, conservatively sound `SpatialStatsSource` entries per row
/// group from Parquet 2.0 native `GeospatialStatistics` and/or GeoParquet 1.1
/// `covering.bbox` column-chunk statistics.
pub fn extract_row_group_spatial_sources(
  footer : ParquetFooter,
  geometry_column : String,
  geo_meta : @metadata.GeoParquetMetadata?,
) -> Array[@bbox.SpatialStatsSource] {
  // Determine CRS & optional 1.1 covering descriptor
  let mut crs = @bbox.CrsClass::GeographicCrs84
  let mut covering : @metadata.CoveringBBox? = None
  let mut is_spherical = false
  match geo_meta {
    Some(gm) =>
      for i = 0; i < gm.columns.length(); i = i + 1 {
        if gm.columns[i].name == geometry_column {
          crs = gm.columns[i].crs
          covering = gm.columns[i].covering_bbox
          is_spherical = gm.columns[i].edges == @metadata.Edges::Spherical
        }
      }
    None => ()
  }
  // Check Parquet 2.11+ SchemaElement logical type for native CRS / Geography
  for i = 0; i < footer.schema.length(); i = i + 1 {
    let elem = footer.schema[i]
    if elem.name == geometry_column {
      match elem.geo_logical_type {
        Some(Geometry(c)) =>
          if geo_meta is None {
            crs = classify_parquet_crs(c)
          }
        Some(Geography(c, _)) => {
          is_spherical = true
          if geo_meta is None {
            crs = classify_parquet_crs(c)
          }
        }
        None => ()
      }
    }
  }

  let sources : Array[@bbox.SpatialStatsSource] = []
  for rg_idx = 0; rg_idx < footer.row_groups.length(); rg_idx = rg_idx + 1 {
    let rg = footer.row_groups[rg_idx]
    let geom_chunk = find_chunk_by_path(rg, [geometry_column])

    // 1. Check verified all-NULL / empty geometry chunk first
    match geom_chunk {
      Some(gc) =>
        match gc.statistics {
          Some(st) =>
            match st.null_count {
              Some(nc) =>
                if gc.num_values > 0L && nc >= gc.num_values {
                  sources.push(@bbox.SpatialStatsSource::EmptyGeometryOnly)
                  continue
                }
              None => ()
            }
          None => ()
        }
      None => ()
    }

    // 2. Prefer Parquet 2.0 native GeospatialStatistics when present
    let mut resolved : @bbox.SpatialStatsSource? = None
    match geom_chunk {
      Some(gc) =>
        match gc.geospatial_statistics {
          Some(gs) =>
            match gs.bbox {
              Some(rb) => {
                let parsed : @bbox.SpatialStatsSource = try {
                  let b = @bbox.BBox::new_2d_in_crs(
                    crs,
                    rb.xmin,
                    rb.ymin,
                    rb.xmax,
                    rb.ymax,
                  )
                  @bbox.SpatialStatsSource::Parquet20GeospatialStats(b)
                } catch {
                  err =>
                    @bbox.SpatialStatsSource::Unavailable(
                      "invalid Parquet 2.0 GeospatialStatistics bbox: " +
                      err.to_string(),
                    )
                }
                resolved = Some(parsed)
              }
              None => ()
            }
          None => ()
        }
      None => ()
    }

    // 3. Fallback to GeoParquet 1.1 covering.bbox column-chunk min/max statistics
    match (resolved, covering) {
      (Some(src), _) => sources.push(src)
      (None, Some(cov)) => {
        let c_xmin = find_chunk_by_path(rg, cov.xmin)
        let c_ymin = find_chunk_by_path(rg, cov.ymin)
        let c_xmax = find_chunk_by_path(rg, cov.xmax)
        let c_ymax = find_chunk_by_path(rg, cov.ymax)
        match (c_xmin, c_ymin, c_xmax, c_ymax) {
          (Some(cx0), Some(cy0), Some(cx1), Some(cy1)) => {
            let v_xmin = match cx0.statistics {
              Some({ min_value: Some(b), .. }) =>
                decode_stat_number(cx0.physical_type, b)
              _ => None
            }
            let v_ymin = match cy0.statistics {
              Some({ min_value: Some(b), .. }) =>
                decode_stat_number(cy0.physical_type, b)
              _ => None
            }
            let v_xmax = match cx1.statistics {
              Some({ max_value: Some(b), .. }) =>
                decode_stat_number(cx1.physical_type, b)
              _ => None
            }
            let v_ymax = match cy1.statistics {
              Some({ max_value: Some(b), .. }) =>
                decode_stat_number(cy1.physical_type, b)
              _ => None
            }
            // Also inspect max(xmin) and min(xmax) to detect potential per-row antimeridian crossings
            let max_of_xmin = match cx0.statistics {
              Some({ max_value: Some(b), .. }) =>
                decode_stat_number(cx0.physical_type, b)
              _ => None
            }
            let min_of_xmax = match cx1.statistics {
              Some({ min_value: Some(b), .. }) =>
                decode_stat_number(cx1.physical_type, b)
              _ => None
            }
            match (v_xmin, v_ymin, v_xmax, v_ymax) {
              (Some(x0), Some(y0), Some(x1), Some(y1)) => {
                // If any feature may have xmin > xmax (or edges are spherical), flag unsafe for 1.1 covering
                let antimeridian_risk = is_spherical ||
                  (match (max_of_xmin, min_of_xmax) {
                    (Some(mx0), Some(mn1)) => mx0 > mn1
                    _ => false
                  })
                let parsed : @bbox.SpatialStatsSource = try {
                  let b = @bbox.BBox::new_2d_in_crs(crs, x0, y0, x1, y1)
                  @bbox.SpatialStatsSource::GeoParquet11CoveringBBox(
                    b, antimeridian_risk,
                  )
                } catch {
                  err =>
                    @bbox.SpatialStatsSource::Unavailable(
                      "invalid GeoParquet 1.1 covering.bbox stats: " +
                      err.to_string(),
                    )
                }
                sources.push(parsed)
              }
              _ =>
                sources.push(
                  @bbox.SpatialStatsSource::Unavailable(
                    "missing min/max statistics on covering.bbox columns",
                  ),
                )
            }
          }
          _ =>
            sources.push(
              @bbox.SpatialStatsSource::Unavailable(
                "covering.bbox columns missing in row group",
              ),
            )
        }
      }
      (None, None) =>
        sources.push(
          @bbox.SpatialStatsSource::Unavailable(
            "no GeospatialStatistics or covering.bbox present",
          ),
        )
    }
  }
  sources
}
