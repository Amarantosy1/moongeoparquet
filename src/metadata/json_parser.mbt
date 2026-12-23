///|
fn parse_spec_version(s : String) -> SpecVersion {
  match s {
    "1.0.0" | "1.0.0-beta.1" => V1_0_0
    "1.1.0" => V1_1_0
    "2.0.0" | "2.0.0-beta.1" => V2_0_0
    other => Unknown(other)
  }
}

///|
fn parse_encoding(s : String) -> GeometryEncoding {
  match s {
    "WKB" => Wkb
    "point" => Point
    "linestring" => LineString
    "polygon" => Polygon
    "multipoint" => MultiPoint
    "multilinestring" => MultiLineString
    "multipolygon" => MultiPolygon
    other => UnknownEncoding(other)
  }
}

///|
fn parse_edges(s : String) -> Edges {
  match s {
    "planar" => Planar
    "spherical" => Spherical
    other => UnknownEdges(other)
  }
}

///|
fn parse_orientation(s : String) -> Orientation {
  match s {
    "counterclockwise" => Counterclockwise
    other => UnknownOrientation(other)
  }
}

///|
fn parse_string_array(
  j : Json,
  field : String,
) -> Array[String] raise GeoMetadataError {
  match j {
    Array(items) => {
      let out : Array[String] = []
      for i = 0; i < items.length(); i = i + 1 {
        match items[i] {
          String(s) => out.push(s)
          _ => raise InvalidStructure(field + " elements must be strings")
        }
      }
      out
    }
    _ => raise InvalidStructure(field + " must be an array of strings")
  }
}

///|
fn parse_double_array(
  j : Json,
  field : String,
) -> Array[Double] raise GeoMetadataError {
  match j {
    Array(items) => {
      let out : Array[Double] = []
      for i = 0; i < items.length(); i = i + 1 {
        match items[i] {
          Number(n, ..) => out.push(n)
          _ => raise InvalidStructure(field + " elements must be numbers")
        }
      }
      out
    }
    _ => raise InvalidStructure(field + " must be an array of numbers")
  }
}

///|
fn extract_crs_id(obj : Map[String, Json]) -> String? {
  match obj.get("id") {
    Some(Object(id_obj)) =>
      match (id_obj.get("authority"), id_obj.get("code")) {
        (Some(String(auth)), Some(String(code))) => Some(auth + ":" + code)
        (Some(String(auth)), Some(Number(code, ..))) =>
          Some(auth + ":" + code.to_int().to_string())
        _ => None
      }
    _ => None
  }
}

///|
/// Classify CRS from a GeoParquet PROJJSON `crs` field.
/// Omitted `crs` defaults to `OGC:CRS84` per GeoParquet spec; explicit `null`
/// means unknown/unspecified CRS (conservative).
fn parse_crs_class(crs_opt : Json?) -> @bbox.CrsClass {
  match crs_opt {
    None => @bbox.CrsClass::GeographicCrs84
    Some(Null) => @bbox.CrsClass::Unknown("null")
    Some(Object(obj)) => {
      let crs_id = extract_crs_id(obj)
      let crs_type = match obj.get("type") {
        Some(String(t)) => t
        _ => ""
      }
      let crs_name = match obj.get("name") {
        Some(String(n)) => n
        _ => ""
      }
      match crs_id {
        Some("OGC:CRS84") | Some("OGC:CRS84h") | Some("EPSG:4326") =>
          @bbox.CrsClass::GeographicCrs84
        Some(code) =>
          if crs_type == "ProjectedCRS" {
            @bbox.CrsClass::Projected(code)
          } else {
            @bbox.CrsClass::Unknown(code)
          }
        None =>
          if crs_type == "ProjectedCRS" {
            @bbox.CrsClass::Projected(
              if crs_name.length() > 0 {
                crs_name
              } else {
                "ProjectedCRS"
              },
            )
          } else if crs_type == "GeographicCRS" &&
            (crs_name.contains("WGS 84") || crs_name.contains("CRS84")) {
            @bbox.CrsClass::GeographicCrs84
          } else {
            @bbox.CrsClass::Unknown(
              if crs_name.length() > 0 {
                crs_name
              } else {
                "unspecified"
              },
            )
          }
      }
    }
    Some(_) => @bbox.CrsClass::Unknown("malformed_crs")
  }
}

///|
fn parse_covering_bbox(
  obj : Map[String, Json],
) -> CoveringBBox? raise GeoMetadataError {
  match obj.get("covering") {
    None | Some(Null) => None
    Some(Object(cov_obj)) =>
      match cov_obj.get("bbox") {
        None | Some(Null) => None
        Some(Object(bbox_obj)) => {
          let xmin = match bbox_obj.get("xmin") {
            Some(v) => parse_string_array(v, "covering.bbox.xmin")
            None => []
          }
          let ymin = match bbox_obj.get("ymin") {
            Some(v) => parse_string_array(v, "covering.bbox.ymin")
            None => []
          }
          let xmax = match bbox_obj.get("xmax") {
            Some(v) => parse_string_array(v, "covering.bbox.xmax")
            None => []
          }
          let ymax = match bbox_obj.get("ymax") {
            Some(v) => parse_string_array(v, "covering.bbox.ymax")
            None => []
          }
          let zmin = match bbox_obj.get("zmin") {
            Some(v) => Some(parse_string_array(v, "covering.bbox.zmin"))
            None => None
          }
          let zmax = match bbox_obj.get("zmax") {
            Some(v) => Some(parse_string_array(v, "covering.bbox.zmax"))
            None => None
          }
          Some({ xmin, ymin, xmax, ymax, zmin, zmax, })
        }
        Some(_) => raise InvalidStructure("covering.bbox must be an object")
      }
    Some(_) => raise InvalidStructure("covering must be an object")
  }
}

///|
/// Parse a real GeoParquet `geo` key-value footer metadata JSON string into
/// `GeoParquetMetadata`.
pub fn parse_geo_json(
  raw : String,
) -> GeoParquetMetadata raise GeoMetadataError {
  let parsed = @json.parse(raw) catch {
    err => raise InvalidJson(err.to_string())
  }
  let root = match parsed {
    Object(obj) => obj
    _ => raise InvalidStructure("GeoParquet geo metadata must be a JSON object")
  }
  let version = match root.get("version") {
    Some(String(v)) => parse_spec_version(v)
    None => Unknown("missing")
    _ => raise InvalidStructure("version must be a string")
  }
  let primary_column = match root.get("primary_column") {
    Some(String(p)) => p
    None => ""
    _ => raise InvalidStructure("primary_column must be a string")
  }
  let columns : Array[ColumnMetadata] = []
  match root.get("columns") {
    Some(Object(cols_obj)) =>
      cols_obj.each(fn(col_name, col_val) {
        match col_val {
          Object(col_obj) => {
            let encoding = match col_obj.get("encoding") {
              Some(String(e)) => parse_encoding(e)
              _ => UnknownEncoding("missing")
            }
            let geometry_types = match col_obj.get("geometry_types") {
              Some(v) =>
                parse_string_array(v, "geometry_types") catch {
                  _ => ["<malformed>"]
                }
              None => []
            }
            let crs = parse_crs_class(col_obj.get("crs"))
            let edges = match col_obj.get("edges") {
              Some(String(e)) => parse_edges(e)
              None => Planar
              _ => UnknownEdges("malformed")
            }
            let orientation = match col_obj.get("orientation") {
              Some(String(o)) => Some(parse_orientation(o))
              None | Some(Null) => None
              _ => Some(UnknownOrientation("malformed"))
            }
            let col_bbox : @bbox.BBox? = match col_obj.get("bbox") {
              Some(v) => {
                let coords = parse_double_array(v, "bbox") catch { _ => [] }
                let parsed_box : @bbox.BBox? = Some(
                  @bbox.BBox::from_array_in_crs(crs, coords),
                ) catch {
                  _ => None
                }
                parsed_box
              }
              None => None
            }
            let covering_bbox = parse_covering_bbox(col_obj) catch { _ => None }
            columns.push({
              name: col_name,
              encoding,
              geometry_types,
              crs,
              edges,
              orientation,
              bbox: col_bbox,
              covering_bbox,
              has_native_parquet_type: false,
              has_geospatial_stats: false,
            })
          }
          _ => ()
        }
      })
    None => ()
    _ => raise InvalidStructure("columns must be a JSON object")
  }
  { version, primary_column, columns, schema_verified: false, }
}
