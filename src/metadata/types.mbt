///|
/// Errors raised while parsing GeoParquet `geo` footer JSON metadata.
#derive(Debug, Eq)
pub suberror GeoMetadataError {
  InvalidJson(String)
  InvalidStructure(String)
}

///|
pub fn GeoMetadataError::to_string(self : GeoMetadataError) -> String {
  match self {
    InvalidJson(msg) => "InvalidJson(" + msg + ")"
    InvalidStructure(msg) => "InvalidStructure(" + msg + ")"
  }
}

///|
/// Supported GeoParquet specification versions.
#derive(Debug, Eq)
pub(all) enum SpecVersion {
  V1_0_0
  V1_1_0
  V2_0_0
  Unknown(String)
}

///|
/// Geometry column encoding per GeoParquet 1.1.0 & 2.0.0.
#derive(Debug, Eq)
pub(all) enum GeometryEncoding {
  Wkb
  Point
  LineString
  Polygon
  MultiPoint
  MultiLineString
  MultiPolygon
  ParquetNativeGeometry
  ParquetNativeGeography
  UnknownEncoding(String)
}

///|
/// Edge interpretation semantics.
#derive(Debug, Eq)
pub(all) enum Edges {
  Planar
  Spherical
  UnknownEdges(String)
}

///|
/// Polygon ring winding orientation.
#derive(Debug, Eq)
pub(all) enum Orientation {
  Counterclockwise
  UnknownOrientation(String)
}

///|
/// GeoParquet 1.1.0 `covering.bbox` column path descriptors.
#derive(Debug, Eq)
pub(all) struct CoveringBBox {
  xmin : Array[String]
  ymin : Array[String]
  xmax : Array[String]
  ymax : Array[String]
  zmin : Array[String]?
  zmax : Array[String]?
}

///|
/// Metadata describing a single geospatial column in GeoParquet 1.1 / 2.0.
#derive(Debug, Eq)
pub(all) struct ColumnMetadata {
  name : String
  encoding : GeometryEncoding
  geometry_types : Array[String]
  crs : @bbox.CrsClass
  edges : Edges
  orientation : Orientation?
  bbox : @bbox.BBox?
  covering_bbox : CoveringBBox?
  has_native_parquet_type : Bool
  has_geospatial_stats : Bool
}

///|
/// Top-level GeoParquet file metadata model unifying 1.1 `geo` metadata and
/// 2.0 Parquet native `GEOMETRY`/`GEOGRAPHY` columns.
#derive(Debug, Eq)
pub(all) struct GeoParquetMetadata {
  version : SpecVersion
  primary_column : String
  columns : Array[ColumnMetadata]
  schema_verified : Bool
}

///|
/// Four-tier diagnostic classification preventing conflation of spec errors,
/// performance advice, unsupported features, and indeterminate checks.
#derive(Debug, Eq)
pub(all) enum DiagnosticKind {
  /// Violates an explicit MUST / MUST NOT requirement in GeoParquet or Parquet.
  SpecViolation
  /// Valid file, but missing recommended cloud-native optimization (e.g. bbox stats).
  PerfAdvice
  /// Valid spec feature not supported by this engine version.
  Unsupported
  /// Cannot be verified without additional context (e.g. Parquet physical schema or data pages).
  Indeterminate
}

///|
/// Individual diagnostic entry with a stable rule code.
#derive(Debug, Eq)
pub(all) struct Diagnostic {
  kind : DiagnosticKind
  code : String
  column : String?
  message : String
}
