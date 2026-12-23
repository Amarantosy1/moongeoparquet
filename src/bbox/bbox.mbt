///|
/// Coordinate Reference System classification controlling antimeridian and
/// bounds validation semantics.
#derive(Debug, Eq)
pub(all) enum CrsClass {
  /// Geographic lon/lat on WGS84 (OGC:CRS84), bounded by [-180, 180] x [-90, 90].
  /// Only geographic CRS may legally represent antimeridian wraparound via `xmin > xmax`.
  GeographicCrs84
  /// Projected / non-geographic CRS (e.g. "EPSG:3857"). `xmin > xmax` is invalid.
  Projected(String)
  /// Unrecognized or unspecified custom CRS. Pruning is only permitted if both
  /// query and column declare identical CRS identifiers and `xmin <= xmax`.
  Unknown(String)
}

///|
/// Errors raised when constructing or validating spatial bounding boxes.
#derive(Debug, Eq)
pub suberror BBoxError {
  NonFiniteCoordinate(String)
  InvertedXRangeInNonGeographicCrs(Double, Double)
  InvertedYRange(Double, Double)
  InvertedZRange(Double, Double)
  InvertedMRange(Double, Double)
  GeographicBoundsOutOfRange(String, Double)
  InvalidArrayLength(Int32)
}

///|
/// CRS-aware 2D/3D/4D axis-aligned bounding box following GeoParquet 1.1/2.0
/// and Apache Parquet `Geospatial.md` semantics.
#derive(Debug, Eq)
pub(all) struct BBox {
  crs : CrsClass
  xmin : Double
  ymin : Double
  xmax : Double
  ymax : Double
  zmin : Double?
  zmax : Double?
  mmin : Double?
  mmax : Double?
}

///|
/// Provenance of a row group's spatial statistics.
#derive(Debug, Eq)
pub(all) enum SpatialStatsSource {
  /// Parquet 2.11+ native `ColumnMetaData.geospatial_statistics.bbox` (GeoParquet 2.0).
  /// Supports X-axis antimeridian wraparound for geographic CRS per `Geospatial.md`.
  Parquet20GeospatialStats(BBox)
  /// GeoParquet 1.1 `covering.bbox` column-chunk min/max statistics.
  /// Per GeoParquet 1.1 spec, NOT sound for geometries crossing the antimeridian.
  GeoParquet11CoveringBBox(BBox, Bool)
  /// Verified row group containing only NULL or EMPTY geometries.
  EmptyGeometryOnly
  /// Missing, malformed, or unverified statistics; must be conservatively kept.
  Unavailable(String)
}

///|
/// Machine-readable row-group spatial pruning decision with explicit rationale.
#derive(Debug, Eq)
pub(all) enum PruneDecision {
  Pruned(String, SpatialStatsSource)
  Kept(String, SpatialStatsSource, Bool)
}

///|
/// Human-readable description of a bounding-box validation error.
pub fn BBoxError::to_string(self : BBoxError) -> String {
  match self {
    NonFiniteCoordinate(axis) => "NonFiniteCoordinate(" + axis + ")"
    InvertedXRangeInNonGeographicCrs(xmin, xmax) =>
      "InvertedXRangeInNonGeographicCrs(" +
      xmin.to_string() +
      ", " +
      xmax.to_string() +
      ")"
    InvertedYRange(ymin, ymax) =>
      "InvertedYRange(" + ymin.to_string() + ", " + ymax.to_string() + ")"
    InvertedZRange(zmin, zmax) =>
      "InvertedZRange(" + zmin.to_string() + ", " + zmax.to_string() + ")"
    InvertedMRange(mmin, mmax) =>
      "InvertedMRange(" + mmin.to_string() + ", " + mmax.to_string() + ")"
    GeographicBoundsOutOfRange(axis, v) =>
      "GeographicBoundsOutOfRange(" + axis + ", " + v.to_string() + ")"
    InvalidArrayLength(n) => "InvalidArrayLength(" + n.to_string() + ")"
  }
}

///|
fn is_finite(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
fn validate_xy_for_crs(
  crs : CrsClass,
  xmin : Double,
  ymin : Double,
  xmax : Double,
  ymax : Double,
) -> Unit raise BBoxError {
  if !is_finite(xmin) {
    raise NonFiniteCoordinate("xmin")
  }
  if !is_finite(ymin) {
    raise NonFiniteCoordinate("ymin")
  }
  if !is_finite(xmax) {
    raise NonFiniteCoordinate("xmax")
  }
  if !is_finite(ymax) {
    raise NonFiniteCoordinate("ymax")
  }
  if ymin > ymax {
    raise InvertedYRange(ymin, ymax)
  }
  match crs {
    GeographicCrs84 => {
      if xmin < -180.0 || xmin > 180.0 {
        raise GeographicBoundsOutOfRange("xmin", xmin)
      }
      if xmax < -180.0 || xmax > 180.0 {
        raise GeographicBoundsOutOfRange("xmax", xmax)
      }
      if ymin < -90.0 || ymin > 90.0 {
        raise GeographicBoundsOutOfRange("ymin", ymin)
      }
      if ymax < -90.0 || ymax > 90.0 {
        raise GeographicBoundsOutOfRange("ymax", ymax)
      }
    }
    Projected(_) | Unknown(_) =>
      if xmin > xmax {
        raise InvertedXRangeInNonGeographicCrs(xmin, xmax)
      }
  }
}

///|
/// Create a validated 2D bounding box in the specified CRS.
pub fn BBox::new_2d_in_crs(
  crs : CrsClass,
  xmin : Double,
  ymin : Double,
  xmax : Double,
  ymax : Double,
) -> BBox raise BBoxError {
  validate_xy_for_crs(crs, xmin, ymin, xmax, ymax)
  {
    crs,
    xmin,
    ymin,
    xmax,
    ymax,
    zmin: None,
    zmax: None,
    mmin: None,
    mmax: None,
  }
}

///|
/// Create a validated 2D bounding box in default `OGC:CRS84` (WGS84 lon/lat).
pub fn BBox::new_2d(
  xmin : Double,
  ymin : Double,
  xmax : Double,
  ymax : Double,
) -> BBox raise BBoxError {
  BBox::new_2d_in_crs(GeographicCrs84, xmin, ymin, xmax, ymax)
}

///|
/// Create a validated 3D (XYZ) bounding box in the specified CRS.
pub fn BBox::new_3d_in_crs(
  crs : CrsClass,
  xmin : Double,
  ymin : Double,
  zmin : Double,
  xmax : Double,
  ymax : Double,
  zmax : Double,
) -> BBox raise BBoxError {
  let base = BBox::new_2d_in_crs(crs, xmin, ymin, xmax, ymax)
  if !is_finite(zmin) {
    raise NonFiniteCoordinate("zmin")
  }
  if !is_finite(zmax) {
    raise NonFiniteCoordinate("zmax")
  }
  if zmin > zmax {
    raise InvertedZRange(zmin, zmax)
  }
  { ..base, zmin: Some(zmin), zmax: Some(zmax), }
}

///|
/// Create a validated 4D (XYZM) bounding box in the specified CRS.
pub fn BBox::new_4d_in_crs(
  crs : CrsClass,
  xmin : Double,
  ymin : Double,
  zmin : Double,
  mmin : Double,
  xmax : Double,
  ymax : Double,
  zmax : Double,
  mmax : Double,
) -> BBox raise BBoxError {
  let base = BBox::new_3d_in_crs(crs, xmin, ymin, zmin, xmax, ymax, zmax)
  if !is_finite(mmin) {
    raise NonFiniteCoordinate("mmin")
  }
  if !is_finite(mmax) {
    raise NonFiniteCoordinate("mmax")
  }
  if mmin > mmax {
    raise InvertedMRange(mmin, mmax)
  }
  { ..base, mmin: Some(mmin), mmax: Some(mmax), }
}

///|
/// Parse a GeoParquet 4-element (XY), 6-element (XYZ), or 8-element (XYZM)
/// bounding-box coordinate array in the specified CRS.
pub fn BBox::from_array_in_crs(
  crs : CrsClass,
  values : Array[Double],
) -> BBox raise BBoxError {
  match values.length() {
    4 => BBox::new_2d_in_crs(crs, values[0], values[1], values[2], values[3])
    6 =>
      BBox::new_3d_in_crs(
        crs,
        values[0],
        values[1],
        values[2],
        values[3],
        values[4],
        values[5],
      )
    8 =>
      BBox::new_4d_in_crs(
        crs,
        values[0],
        values[1],
        values[2],
        values[3],
        values[4],
        values[5],
        values[6],
        values[7],
      )
    n => raise InvalidArrayLength(n)
  }
}

///|
/// Parse a GeoParquet 4/6/8-element bbox array in default `OGC:CRS84`.
pub fn BBox::from_array(values : Array[Double]) -> BBox raise BBoxError {
  BBox::from_array_in_crs(GeographicCrs84, values)
}

///|
/// Returns true iff this box is in `GeographicCrs84` and wraps across the
/// antimeridian (`xmin > xmax`).
pub fn BBox::crosses_antimeridian(self : BBox) -> Bool {
  match self.crs {
    GeographicCrs84 => self.xmin > self.xmax
    Projected(_) | Unknown(_) => false
  }
}

///|
/// Check 2D intersection between two bounding boxes in the same CRS.
/// Returns `None` if CRS classes differ (caller must conservatively keep).
pub fn BBox::intersects_2d_checked(self : BBox, other : BBox) -> Bool? {
  if self.crs != other.crs {
    return None
  }
  if self.ymax < other.ymin || other.ymax < self.ymin {
    return Some(false)
  }
  let hit = match (self.crosses_antimeridian(), other.crosses_antimeridian()) {
    (false, false) => !(self.xmax < other.xmin || other.xmax < self.xmin)
    (true, true) => true
    (true, false) => other.xmax >= self.xmin || other.xmin <= self.xmax
    (false, true) => self.xmax >= other.xmin || self.xmin <= other.xmax
  }
  Some(hit)
}

///|
/// Check whether a 2D point `(x, y)` lies within or on the boundary of this box.
pub fn BBox::contains_point_2d(self : BBox, x : Double, y : Double) -> Bool {
  if !is_finite(x) || !is_finite(y) {
    return false
  }
  if y < self.ymin || y > self.ymax {
    return false
  }
  if self.crosses_antimeridian() {
    x >= self.xmin || x <= self.xmax
  } else {
    x >= self.xmin && x <= self.xmax
  }
}

///|
/// Conservatively evaluate whether a single row group can be pruned against
/// `query` given its statistical provenance and CRS rules.
///
/// Safety guarantees:
/// - Missing/unavailable statistics -> `Kept(..., conservative=true)`
/// - CRS mismatch -> `Kept(..., conservative=true)`
/// - GeoParquet 1.1 `covering.bbox` with suspected/observed antimeridian wrap
///   or spherical edges -> `Kept(..., conservative=true)` per GeoParquet 1.1 spec
/// - GeoParquet 2.0 native `GeospatialStatistics` -> supports X-axis antimeridian
///   wraparound in `GeographicCrs84` per Parquet `Geospatial.md`
pub fn evaluate_row_group_pruning(
  source : SpatialStatsSource,
  query : BBox,
) -> PruneDecision {
  match source {
    EmptyGeometryOnly =>
      Pruned("row group contains only NULL or EMPTY geometries", source)
    Unavailable(reason) =>
      Kept("unavailable statistics: " + reason, source, true)
    Parquet20GeospatialStats(rg_box) =>
      match rg_box.intersects_2d_checked(query) {
        None =>
          Kept(
            "CRS mismatch between query and Parquet 2.0 geospatial statistics", source,
            true,
          )
        Some(true) =>
          Kept(
            "intersects Parquet 2.0 native GeospatialStatistics bbox", source, false,
          )
        Some(false) =>
          Pruned(
            "disjoint from Parquet 2.0 native GeospatialStatistics bbox", source,
          )
      }
    GeoParquet11CoveringBBox(rg_box, antimeridian_unsafe) => {
      if antimeridian_unsafe || rg_box.crosses_antimeridian() {
        return Kept(
          "GeoParquet 1.1 covering.bbox pruning is unsound across the antimeridian",
          source, true,
        )
      }
      if query.crosses_antimeridian() {
        return Kept(
          "query crosses antimeridian; conservatively keeping GeoParquet 1.1 covering.bbox row group",
          source, true,
        )
      }
      match rg_box.intersects_2d_checked(query) {
        None =>
          Kept(
            "CRS mismatch between query and GeoParquet 1.1 covering.bbox", source,
            true,
          )
        Some(true) =>
          Kept("intersects GeoParquet 1.1 covering.bbox", source, false)
        Some(false) =>
          Pruned("disjoint from GeoParquet 1.1 covering.bbox", source)
      }
    }
  }
}

///|
/// Evaluate pruning decisions for all row groups in a Parquet file.
pub fn prune_row_groups(
  sources : Array[SpatialStatsSource],
  query : BBox,
) -> Array[PruneDecision] {
  let decisions : Array[PruneDecision] = []
  for i = 0; i < sources.length(); i = i + 1 {
    decisions.push(evaluate_row_group_pruning(sources[i], query))
  }
  decisions
}
