///|
fn make_sample_footer() -> @footer.ParquetFooter {
  let rg0_geom : @footer.ColumnChunkInfo = {
    path_in_schema: ["geometry"],
    physical_type: 6,
    codec: 6,
    num_values: 100L,
    total_uncompressed_size: 4000L,
    total_compressed_size: 1000L,
    data_page_offset: 4L,
    dictionary_page_offset: None,
    statistics: None,
    geospatial_statistics: Some({
      bbox: Some({
        xmin: 116.0,
        xmax: 116.8,
        ymin: 39.5,
        ymax: 40.2,
        zmin: None,
        zmax: None,
        mmin: None,
        mmax: None,
      }),
      geospatial_types: [3],
    }),
  }
  let rg0_id : @footer.ColumnChunkInfo = {
    path_in_schema: ["id"],
    physical_type: 2,
    codec: 6,
    num_values: 100L,
    total_uncompressed_size: 800L,
    total_compressed_size: 200L,
    data_page_offset: 1054L, // 50-byte gap after geometry chunk
    dictionary_page_offset: None,
    statistics: None,
    geospatial_statistics: None,
  }
  let rg0_unused : @footer.ColumnChunkInfo = {
    path_in_schema: ["description"],
    physical_type: 6,
    codec: 6,
    num_values: 100L,
    total_uncompressed_size: 20000L,
    total_compressed_size: 10000L,
    data_page_offset: 1254L,
    dictionary_page_offset: None,
    statistics: None,
    geospatial_statistics: None,
  }
  let rg1_geom : @footer.ColumnChunkInfo = {
    path_in_schema: ["geometry"],
    physical_type: 6,
    codec: 6,
    num_values: 100L,
    total_uncompressed_size: 4000L,
    total_compressed_size: 2000L,
    data_page_offset: 12000L,
    dictionary_page_offset: None,
    statistics: None,
    geospatial_statistics: Some({
      bbox: Some({
        xmin: -0.5,
        xmax: 0.3,
        ymin: 51.2,
        ymax: 51.7,
        zmin: None,
        zmax: None,
        mmin: None,
        mmax: None,
      }),
      geospatial_types: [3],
    }),
  }
  {
    version: 2,
    schema: [
      {
        name: "schema",
        physical_type: None,
        repetition_type: None,
        num_children: Some(3),
        geo_logical_type: None,
      },
      {
        name: "geometry",
        physical_type: Some(6),
        repetition_type: Some(1),
        num_children: None,
        geo_logical_type: Some(
          @footer.GeoLogicalType::Geometry(Some("OGC:CRS84")),
        ),
      },
    ],
    num_rows: 200L,
    row_groups: [
      {
        columns: [rg0_geom, rg0_id, rg0_unused],
        total_byte_size: 24800L,
        num_rows: 100L,
      },
      { columns: [rg1_geom], total_byte_size: 4000L, num_rows: 100L, },
    ],
    key_value_metadata: [],
    created_by: Some("moongeoparquet-test"),
  }
}

///|
test "end-to-end spatial query plan prunes RG1, projects columns, coalesces gap, and reconciles receipt" {
  let footer = make_sample_footer()
  let req : QueryRequest = {
    geometry_column: "geometry",
    projected_columns: ["id"],
    query_bbox: @bbox.BBox::new_2d(116.2, 39.8, 116.5, 40.0),
  }
  let cfg = @range.IoBudgetConfig::wan_default(max_total_bytes=Some(2048L))
  let plan = plan_spatial_query(footer, 20000L, 512L, req, cfg)

  assert_eq(plan.kept_row_groups, 1)
  assert_eq(plan.pruned_row_groups, 1)
  assert_eq(plan.conservative_kept_row_groups, 0)
  // Projects only geometry [4,1004) + id [1054,1254) = 1200 required bytes,
  // skipping description (10000B) and pruned RG1 (2000B); merges 50B gap into 1 request of 1250B!
  assert_eq(plan.byte_plan.required_bytes, 1200L)
  assert_eq(plan.byte_plan.planned_bytes, 1250L)
  assert_eq(plan.byte_plan.overread_bytes, 50L)
  assert_eq(plan.byte_plan.planned_requests.length(), 1)

  // Verify JSON serialization is parseable valid JSON
  let json_text = plan.to_json_string()
  assert_eq(@json.valid(json_text), true)

  // Execute through AuditedRangeReader and verify exact receipt reconciliation
  let backing = Bytes::make(20000, b'X')
  let mem = @io.MemoryRangeReader::new(backing)
  let audited = @io.AuditedRangeReader::new(mem, max_total_bytes=Some(2048L))
  let (fetched, receipt) = execute_query_plan(plan, audited)
  assert_eq(fetched.length(), 1)
  assert_eq(fetched[0].bytes.length(), 1250)
  assert_eq(receipt.complete_result, true)
  assert_eq(receipt.actual_requests, 1)
  assert_eq(receipt.bytes_delta_from_plan, 0L)
}
