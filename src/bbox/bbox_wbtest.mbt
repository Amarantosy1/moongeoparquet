///|
test "geographic 2d bbox intersection and point containment" {
  let a = BBox::new_2d(116.0, 39.5, 116.8, 40.2)
  let b = BBox::new_2d(116.5, 40.0, 117.2, 40.6)
  let c = BBox::new_2d(120.0, 30.0, 121.0, 31.0)
  assert_eq(a.intersects_2d_checked(b), Some(true))
  assert_eq(a.intersects_2d_checked(c), Some(false))
  assert_eq(a.contains_point_2d(116.4, 39.9), true)
  assert_eq(a.contains_point_2d(115.9, 39.9), false)
}

///|
test "projected CRS rejects inverted X range instead of treating as antimeridian" {
  let proj = CrsClass::Projected("EPSG:3857")
  let ok = BBox::new_2d_in_crs(proj, 1000.0, 2000.0, 5000.0, 6000.0)
  assert_eq(ok.crosses_antimeridian(), false)
  let rejected = try {
    let _ = BBox::new_2d_in_crs(proj, 5000.0, 2000.0, 1000.0, 6000.0)
    false
  } catch {
    InvertedXRangeInNonGeographicCrs(_, _) => true
    _ => false
  }
  assert_eq(rejected, true)
}

///|
test "geographic CRS enforces lon/lat range and supports 4/6/8 element arrays" {
  let out_of_range = try {
    let _ = BBox::new_2d(-200.0, 0.0, 10.0, 10.0)
    false
  } catch {
    GeographicBoundsOutOfRange("xmin", _) => true
    _ => false
  }
  assert_eq(out_of_range, true)

  let b4 = BBox::from_array([1.0, 2.0, 3.0, 4.0])
  assert_eq(b4.zmin, None)
  assert_eq(b4.mmin, None)
  let b6 = BBox::from_array([1.0, 2.0, 10.0, 3.0, 4.0, 20.0])
  assert_eq(b6.zmin, Some(10.0))
  assert_eq(b6.mmin, None)
  let b8 = BBox::from_array([1.0, 2.0, 10.0, 100.0, 3.0, 4.0, 20.0, 200.0])
  assert_eq(b8.mmin, Some(100.0))
  assert_eq(b8.mmax, Some(200.0))
}

///|
test "Parquet 2.0 antimeridian pruning works while GeoParquet 1.1 covering stays conservative" {
  let pacific = BBox::new_2d(170.0, -20.0, -170.0, 20.0)
  let london = BBox::new_2d(-0.5, 51.2, 0.3, 51.7)
  let fiji = BBox::new_2d(177.0, -18.5, 179.0, -16.0)

  // Parquet 2.0 native GeospatialStatistics safely prunes disjoint London query
  match
    evaluate_row_group_pruning(Parquet20GeospatialStats(pacific), london) {
    Pruned(_, _) => ()
    _ => assert_eq(true, false)
  }
  // Parquet 2.0 native GeospatialStatistics keeps intersecting Fiji query
  match evaluate_row_group_pruning(Parquet20GeospatialStats(pacific), fiji) {
    Kept(_, _, false) => ()
    _ => assert_eq(true, false)
  }
  // GeoParquet 1.1 covering.bbox conservatively retains antimeridian-flagged row group
  let safe_box = BBox::new_2d(-179.0, -20.0, 179.0, 20.0)
  match
    evaluate_row_group_pruning(
      GeoParquet11CoveringBBox(safe_box, true),
      london,
    ) {
    Kept(_, _, true) => ()
    _ => assert_eq(true, false)
  }
}

///|
test "CRS mismatch and missing statistics force conservative keep while empty prunes" {
  let query = BBox::new_2d(0.0, 0.0, 10.0, 10.0)
  let proj_box = BBox::new_2d_in_crs(
    Projected("EPSG:3857"),
    100000.0,
    100000.0,
    200000.0,
    200000.0,
  )
  let decisions = prune_row_groups(
    [
      Parquet20GeospatialStats(proj_box),
      Unavailable("no stats"),
      EmptyGeometryOnly,
    ],
    query,
  )
  assert_eq(decisions.length(), 3)
  match decisions[0] {
    Kept(_, _, true) => ()
    _ => assert_eq(true, false)
  }
  match decisions[1] {
    Kept(_, _, true) => ()
    _ => assert_eq(true, false)
  }
  match decisions[2] {
    Pruned(_, EmptyGeometryOnly) => ()
    _ => assert_eq(true, false)
  }
}
