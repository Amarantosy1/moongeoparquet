///|
test "parse real GeoParquet 1.1 JSON metadata with covering bbox" {
  let raw =
    #|{
    #|  "version": "1.1.0",
    #|  "primary_column": "geometry",
    #|  "columns": {
    #|    "geometry": {
    #|      "encoding": "WKB",
    #|      "geometry_types": ["Polygon", "MultiPolygon"],
    #|      "edges": "planar",
    #|      "bbox": [-122.5, 37.7, -122.3, 37.85],
    #|      "covering": {
    #|        "bbox": {
    #|          "xmin": ["bbox", "xmin"],
    #|          "ymin": ["bbox", "ymin"],
    #|          "xmax": ["bbox", "xmax"],
    #|          "ymax": ["bbox", "ymax"]
    #|        }
    #|      }
    #|    }
    #|  }
    #|}
  let meta = parse_geo_json(raw)
  assert_eq(meta.version, V1_1_0)
  assert_eq(meta.primary_column, "geometry")
  assert_eq(meta.columns.length(), 1)
  assert_eq(meta.columns[0].crs, @bbox.CrsClass::GeographicCrs84)
  let diags = validate(meta)
  assert_eq(has_no_spec_violations(diags), true)
  // Without Parquet Thrift schema attached, covering.bbox emits Indeterminate (GPQ-I002), not SpecViolation
  assert_eq(diags.length(), 1)
  assert_eq(diags[0].kind, Indeterminate)
  assert_eq(diags[0].code, "GPQ-I002")
}

///|
test "parse projected PROJJSON CRS and reject mismatched covering root columns" {
  let raw =
    #|{
    #|  "version": "1.1.0",
    #|  "primary_column": "geom",
    #|  "columns": {
    #|    "geom": {
    #|      "encoding": "WKB",
    #|      "geometry_types": ["Point", "Point"],
    #|      "crs": {
    #|        "type": "ProjectedCRS",
    #|        "name": "WGS 84 / Pseudo-Mercator",
    #|        "id": { "authority": "EPSG", "code": 3857 }
    #|      },
    #|      "covering": {
    #|        "bbox": {
    #|          "xmin": ["bbox_a", "xmin"],
    #|          "ymin": ["bbox_b", "wrong_leaf"],
    #|          "xmax": ["bbox_a", "xmax"],
    #|          "ymax": ["bbox_a"]
    #|        }
    #|      }
    #|    }
    #|  }
    #|}
  let meta = parse_geo_json(raw)
  assert_eq(meta.columns[0].crs, @bbox.CrsClass::Projected("EPSG:3857"))
  let diags = validate(meta)
  assert_eq(has_no_spec_violations(diags), false)
  let mut saw_dup = false
  let mut saw_root_mismatch = false
  let mut saw_bad_leaf = false
  let mut saw_bad_len = false
  for i = 0; i < diags.length(); i = i + 1 {
    match diags[i].code {
      "GPQ-E013" => saw_dup = true
      "GPQ-E009" => saw_root_mismatch = true
      "GPQ-E008" => saw_bad_leaf = true
      "GPQ-E006" => saw_bad_len = true
      _ => ()
    }
  }
  assert_eq(saw_dup, true)
  assert_eq(saw_root_mismatch, true)
  assert_eq(saw_bad_leaf, true)
  assert_eq(saw_bad_len, true)
}

///|
test "GeoParquet 2.0 schema-verified native column passes cleanly" {
  let col : ColumnMetadata = {
    name: "geometry",
    encoding: ParquetNativeGeometry,
    geometry_types: ["Polygon ZM", "MultiPolygon"],
    crs: @bbox.CrsClass::GeographicCrs84,
    edges: Planar,
    orientation: Some(Counterclockwise),
    bbox: None,
    covering_bbox: None,
    has_native_parquet_type: true,
    has_geospatial_stats: true,
  }
  let meta : GeoParquetMetadata = {
    version: V2_0_0,
    primary_column: "geometry",
    columns: [col],
    schema_verified: true,
  }
  let diags = validate(meta)
  assert_eq(has_no_spec_violations(diags), true)
  assert_eq(diags.length(), 0)
  assert_eq(is_valid_wkb_type_code(1003), true)
  assert_eq(is_valid_wkb_type_code(9999), false)
}
