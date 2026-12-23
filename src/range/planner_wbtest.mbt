///|
test "footer probe clamps small files and formats RFC 9110 header" {
  let small = plan_footer_probe(4096L, 65536L)
  assert_eq(small.start, 0L)
  assert_eq(small.end, 4096L)
  assert_eq(small.to_http_range_header(), "bytes=0-4095")

  let large = plan_footer_probe(1000000L, 65536L)
  assert_eq(large.start, 934464L)
  assert_eq(large.len(), 65536L)
}

///|
test "normalization deduplicates overlapping spans and enforces file bounds" {
  // Overlapping [0, 3000) and [1000, 5000) must union into [0, 5000) then split
  // cleanly under max_range_bytes=4000 without fetching [1000, 3000) twice!
  let norm = normalize_required_spans(
    [{ start: 1000L, end: 5000L, }, { start: 0L, end: 3000L, }],
    10000L,
    4000L,
    true,
  )
  assert_eq(norm, [{ start: 0L, end: 4000L, }, { start: 4000L, end: 5000L, }])

  let out_of_bounds = try {
    let _ = normalize_required_spans(
      [{ start: 0L, end: 10001L, }],
      10000L,
      4000L,
      true,
    )
    false
  } catch {
    SpanOutOfBounds(_, _, _) => true
    _ => false
  }
  assert_eq(out_of_bounds, true)
}

///|
test "oversized single span fails cleanly when allow_split_oversized is false" {
  let rejected = try {
    let _ = normalize_required_spans(
      [{ start: 0L, end: 5000L, }],
      10000L,
      4000L,
      false,
    )
    false
  } catch {
    SingleSpanExceedsLimit(5000L, 4000L) => true
    _ => false
  }
  assert_eq(rejected, true)
}

///|
test "1D DP beats greedy on tight max_range_bytes counterexample" {
  // Lengths [4, 2, 2, 4] with gaps [2, 1, 2] and max_range_bytes = 8.
  // Intervals: [0,4), [6,8), [9,11), [13,17).
  // Greedy merges middle gap (1) -> [6,11) len 5, blocking left/right merges -> 3 requests.
  // Exact 1D DP skips middle gap -> [0,8) len 8 and [9,17) len 8 -> 2 requests!
  let spans : Array[ByteSpan] = [
    { start: 0L, end: 4L, },
    { start: 6L, end: 8L, },
    { start: 9L, end: 11L, },
    { start: 13L, end: 17L, },
  ]
  let cfg : IoBudgetConfig = {
    rtt_ms: 100.0,
    throughput_bytes_per_sec: 1000.0, // break-even gap = 100 bytes
    max_total_bytes: Some(16L),
    max_range_bytes: 8L,
    max_requests: None,
    concurrency: 1,
    allow_split_oversized: false,
  }
  let plan = plan_budgeted_ranges(spans, 100L, cfg)
  assert_eq(plan.planner_algorithm, "dp_exact")
  assert_eq(plan.planned_requests, [
    { start: 0L, end: 8L, },
    { start: 9L, end: 17L, },
  ])
  assert_eq(plan.required_bytes, 12L)
  assert_eq(plan.planned_bytes, 16L)
  assert_eq(plan.overread_bytes, 4L)
}

///|
test "unsatisfiable byte budget fails upfront instead of over-reading" {
  let spans : Array[ByteSpan] = [
    { start: 0L, end: 500L, },
    { start: 1000L, end: 1600L, },
  ]
  let cfg = IoBudgetConfig::wan_default(max_total_bytes=Some(1000L))
  let failed = try {
    let _ = plan_budgeted_ranges(spans, 5000L, cfg)
    false
  } catch {
    BudgetUnsatisfiable(1100L, 1000L, _) => true
    _ => false
  }
  assert_eq(failed, true)
}

///|
test "tight byte budget prevents fixed-gap over-read while keeping optimal merges" {
  // 3 spans of 100 bytes each (300 required); gaps are 50 and 400.
  // Budget = 360 allows merging gap=50 (total 350) but forbids merging gap=400.
  let spans : Array[ByteSpan] = [
    { start: 0L, end: 100L, },
    { start: 150L, end: 250L, },
    { start: 650L, end: 750L, },
  ]
  let cfg : IoBudgetConfig = {
    rtt_ms: 50.0,
    throughput_bytes_per_sec: 100000.0, // break-even = 5000 bytes
    max_total_bytes: Some(360L),
    max_range_bytes: 4096L,
    max_requests: None,
    concurrency: 1,
    allow_split_oversized: false,
  }
  let opt_plan = plan_budgeted_ranges(spans, 5000L, cfg)
  assert_eq(opt_plan.planned_requests, [
    { start: 0L, end: 250L, },
    { start: 650L, end: 750L, },
  ])
  assert_eq(opt_plan.planned_bytes, 350L)

  // Contrast: fixed-gap=1000 merges all into 750 bytes, violating the 360B budget
  let fixed_plan = plan_fixed_gap_baseline(spans, 5000L, 1000L, 4096L, cfg)
  assert_eq(fixed_plan.planned_bytes, 750L)
}
