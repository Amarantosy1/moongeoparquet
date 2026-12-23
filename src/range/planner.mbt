///|
const I64_MAX : Int64 = 9223372036854775807L

///|
const DP_EXACT_MAX_SPANS : Int32 = 256

///|
/// Errors raised while validating or optimizing remote HTTP byte ranges.
#derive(Debug, Eq)
pub suberror RangePlanError {
  InvalidFileSize(Int64)
  InvalidSpan(Int64, Int64)
  SpanOutOfBounds(Int64, Int64, Int64)
  SingleSpanExceedsLimit(Int64, Int64)
  InvalidLimit(String)
  IntegerOverflow(String)
  BudgetUnsatisfiable(Int64, Int64, String)
}

///|
pub fn RangePlanError::to_string(self : RangePlanError) -> String {
  match self {
    InvalidFileSize(sz) => "InvalidFileSize(" + sz.to_string() + ")"
    InvalidSpan(s, e) =>
      "InvalidSpan(" + s.to_string() + ", " + e.to_string() + ")"
    SpanOutOfBounds(s, e, sz) =>
      "SpanOutOfBounds(" +
      s.to_string() +
      ", " +
      e.to_string() +
      ", " +
      sz.to_string() +
      ")"
    SingleSpanExceedsLimit(l, lim) =>
      "SingleSpanExceedsLimit(" + l.to_string() + ", " + lim.to_string() + ")"
    InvalidLimit(msg) => "InvalidLimit(" + msg + ")"
    IntegerOverflow(ctx) => "IntegerOverflow(" + ctx + ")"
    BudgetUnsatisfiable(req, cap, msg) =>
      "BudgetUnsatisfiable(" +
      req.to_string() +
      ", " +
      cap.to_string() +
      ", " +
      msg +
      ")"
  }
}

///|
/// Half-open byte span `[start, end)` within a Parquet object.
#derive(Debug, Eq)
pub(all) struct ByteSpan {
  start : Int64
  end : Int64
}

///|
/// Network cost and hard resource budget configuration for byte-range planning.
#derive(Debug, Eq)
pub(all) struct IoBudgetConfig {
  /// Effective per-request latency estimate in milliseconds (e.g. RTT / TTFB).
  rtt_ms : Double
  /// Effective sustained throughput estimate in bytes/second.
  throughput_bytes_per_sec : Double
  /// Optional hard ceiling on total planned bytes (required + coalesced padding).
  max_total_bytes : Int64?
  /// Hard ceiling on any single HTTP Range request length in bytes.
  max_range_bytes : Int64
  /// Optional hard ceiling on total number of HTTP requests.
  max_requests : Int32?
  /// Planned request concurrency used only for approximate wave-time estimation.
  concurrency : Int32
  /// If true, a single required span exceeding `max_range_bytes` is split into
  /// contiguous `<= max_range_bytes` chunks; if false, planning raises an error.
  allow_split_oversized : Bool
}

///|
/// Machine-readable byte-range execution plan emitted before network I/O.
#derive(Debug, Eq)
pub(all) struct BytePlan {
  file_size : Int64
  planner_algorithm : String
  required_spans : Array[ByteSpan]
  planned_requests : Array[ByteSpan]
  required_bytes : Int64
  planned_bytes : Int64
  overread_bytes : Int64
  estimated_time_ms : Double
}

///|
/// Preset profile for typical WAN / Cloud S3 access (50 ms RTT, 20 MB/s, 4 MiB max span).
pub fn IoBudgetConfig::wan_default(
  max_total_bytes~ : Int64? = None,
) -> IoBudgetConfig {
  {
    rtt_ms: 50.0,
    throughput_bytes_per_sec: 20000000.0,
    max_total_bytes,
    max_range_bytes: 4194304L,
    max_requests: None,
    concurrency: 1,
    allow_split_oversized: true,
  }
}

///|
/// Number of bytes covered by the span.
pub fn ByteSpan::len(self : ByteSpan) -> Int64 {
  self.end - self.start
}

///|
/// Format the span as an RFC 9110 `Range` header value (`bytes=start-inclusive_end`).
pub fn ByteSpan::to_http_range_header(self : ByteSpan) -> String {
  let inclusive_end = self.end - 1L
  "bytes=" + self.start.to_string() + "-" + inclusive_end.to_string()
}

///|
fn checked_add_i64(
  a : Int64,
  b : Int64,
  ctx : String,
) -> Int64 raise RangePlanError {
  if b > 0L && a > I64_MAX - b {
    raise IntegerOverflow(ctx)
  }
  a + b
}

///|
/// Plan the initial suffix probe to read Parquet magic bytes, 4-byte footer
/// length, and footer metadata in a single HTTP request when possible.
pub fn plan_footer_probe(
  file_size : Int64,
  tail_hint_bytes : Int64,
) -> ByteSpan raise RangePlanError {
  if file_size < 12L {
    raise InvalidFileSize(file_size)
  }
  if tail_hint_bytes < 12L {
    raise InvalidLimit("tail_hint_bytes must be >= 12")
  }
  let start = if file_size > tail_hint_bytes {
    file_size - tail_hint_bytes
  } else {
    0L
  }
  { start, end: file_size, }
}

///|
fn span_less_or_eq(a : ByteSpan, b : ByteSpan) -> Bool {
  a.start < b.start || (a.start == b.start && a.end <= b.end)
}

///|
/// Bottom-up iterative merge sort with guaranteed O(n log n) worst-case time.
fn merge_sort_spans(spans : Array[ByteSpan]) -> Array[ByteSpan] {
  let n = spans.length()
  let mut src : Array[ByteSpan] = []
  let mut dst : Array[ByteSpan] = []
  for i = 0; i < n; i = i + 1 {
    src.push(spans[i])
    dst.push(spans[i])
  }
  let mut width = 1
  while width < n {
    let mut left = 0
    while left < n {
      let mid = if left + width < n { left + width } else { n }
      let right = if left + width * 2 < n { left + width * 2 } else { n }
      let mut i = left
      let mut j = mid
      let mut k = left
      while i < mid && j < right {
        if span_less_or_eq(src[i], src[j]) {
          dst[k] = src[i]
          i = i + 1
        } else {
          dst[k] = src[j]
          j = j + 1
        }
        k = k + 1
      }
      while i < mid {
        dst[k] = src[i]
        i = i + 1
        k = k + 1
      }
      while j < right {
        dst[k] = src[j]
        j = j + 1
        k = k + 1
      }
      left = left + width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  src
}

///|
/// Validate bounds against `file_size`, sort in O(n log n), deduplicate
/// overlapping/touching required spans, and enforce `max_range_bytes`.
pub fn normalize_required_spans(
  spans : Array[ByteSpan],
  file_size : Int64,
  max_range_bytes : Int64,
  allow_split_oversized : Bool,
) -> Array[ByteSpan] raise RangePlanError {
  if file_size <= 0L {
    raise InvalidFileSize(file_size)
  }
  if max_range_bytes <= 0L {
    raise InvalidLimit("max_range_bytes must be > 0")
  }
  if spans.length() == 0 {
    return []
  }
  for i = 0; i < spans.length(); i = i + 1 {
    let s = spans[i]
    if s.start < 0L || s.end <= s.start {
      raise InvalidSpan(s.start, s.end)
    }
    if s.end > file_size {
      raise SpanOutOfBounds(s.start, s.end, file_size)
    }
  }
  let sorted = merge_sort_spans(spans)
  // Step 1: Union overlapping or contiguous required intervals (zero duplicate reads)
  let disjoint : Array[ByteSpan] = []
  let mut cur = sorted[0]
  for i = 1; i < sorted.length(); i = i + 1 {
    let next = sorted[i]
    if next.start <= cur.end {
      let new_end = if next.end > cur.end { next.end } else { cur.end }
      cur = { start: cur.start, end: new_end, }
    } else {
      disjoint.push(cur)
      cur = next
    }
  }
  disjoint.push(cur)

  // Step 2: Enforce single-request length cap
  let normalized : Array[ByteSpan] = []
  for i = 0; i < disjoint.length(); i = i + 1 {
    let s = disjoint[i]
    let length = s.len()
    if length <= max_range_bytes {
      normalized.push(s)
    } else if !allow_split_oversized {
      raise SingleSpanExceedsLimit(length, max_range_bytes)
    } else {
      let mut pos = s.start
      while pos < s.end {
        let next_end = if s.end - pos > max_range_bytes {
          pos + max_range_bytes
        } else {
          s.end
        }
        normalized.push({ start: pos, end: next_end, })
        pos = next_end
      }
    }
  }
  normalized
}

///|
/// Estimate transfer time under the sequential (or wave-approximated) I/O cost model.
/// Note: planning heuristic only; does not model HTTP/2 multiplexing or retries.
pub fn estimate_io_time_ms(
  request_count : Int32,
  total_bytes : Int64,
  config : IoBudgetConfig,
) -> Double {
  if request_count <= 0 {
    return 0.0
  }
  let conc = if config.concurrency > 1 { config.concurrency } else { 1 }
  let waves = (request_count + conc - 1) / conc
  let latency_ms = waves.to_double() * config.rtt_ms
  let transfer_ms = total_bytes.to_double() /
    config.throughput_bytes_per_sec *
    1000.0
  latency_ms + transfer_ms
}

///|
fn sum_span_bytes(spans : Array[ByteSpan]) -> Int64 raise RangePlanError {
  let mut total = 0L
  for i = 0; i < spans.length(); i = i + 1 {
    total = checked_add_i64(total, spans[i].len(), "sum_span_bytes")
  }
  total
}

///|
fn validate_budget_config(config : IoBudgetConfig) -> Unit raise RangePlanError {
  if config.rtt_ms < 0.0 || config.rtt_ms.is_nan() || config.rtt_ms.is_inf() {
    raise InvalidLimit("rtt_ms must be finite and >= 0")
  }
  if config.throughput_bytes_per_sec <= 0.0 ||
    config.throughput_bytes_per_sec.is_nan() ||
    config.throughput_bytes_per_sec.is_inf() {
    raise InvalidLimit("throughput_bytes_per_sec must be finite and > 0")
  }
  if config.max_range_bytes <= 0L {
    raise InvalidLimit("max_range_bytes must be > 0")
  }
  match config.max_total_bytes {
    Some(b) => if b < 0L { raise InvalidLimit("max_total_bytes must be >= 0") }
    None => ()
  }
  match config.max_requests {
    Some(k) => if k <= 0 { raise InvalidLimit("max_requests must be > 0") }
    None => ()
  }
}

///|
/// Exact 1D Dynamic Programming solver for n <= DP_EXACT_MAX_SPANS under joint
/// `max_total_bytes`, `max_range_bytes`, and `max_requests` constraints.
fn solve_dp_exact(
  items : Array[ByteSpan],
  required_bytes : Int64,
  config : IoBudgetConfig,
) -> Array[ByteSpan] raise RangePlanError {
  let n = items.length()
  let k_cap = match config.max_requests {
    Some(k) => if k < n { k } else { n }
    None => n
  }
  let stride = k_cap + 1
  let total_cells = (n + 1) * stride
  let dp : Array[Int64] = Array::make(total_cells, I64_MAX)
  let parent : Array[Int32] = Array::make(total_cells, -1)
  dp[0] = 0L

  for i = 1; i <= n; i = i + 1 {
    let end_offset = items[i - 1].end
    let max_k = if i < k_cap { i } else { k_cap }
    let mut j = i - 1
    while j >= 0 {
      let seg_len = end_offset - items[j].start
      if seg_len > config.max_range_bytes {
        break
      }
      for k = 1; k <= max_k; k = k + 1 {
        let prev = dp[j * stride + (k - 1)]
        if prev < I64_MAX {
          let cand = checked_add_i64(prev, seg_len, "dp_candidate")
          let cell = i * stride + k
          if cand < dp[cell] {
            dp[cell] = cand
            parent[cell] = j
          }
        }
      }
      j = j - 1
    }
  }

  let mut best_k = -1
  let mut best_cost = 1.0e308
  let mut min_achievable_bytes = I64_MAX
  for k = 1; k <= k_cap; k = k + 1 {
    let bytes = dp[n * stride + k]
    if bytes < min_achievable_bytes {
      min_achievable_bytes = bytes
    }
    if bytes == I64_MAX {
      continue
    }
    let within_budget = match config.max_total_bytes {
      Some(cap) => bytes <= cap
      None => true
    }
    if within_budget {
      let cost = estimate_io_time_ms(k, bytes, config)
      if best_k < 0 || cost < best_cost {
        best_k = k
        best_cost = cost
      }
    }
  }

  if best_k < 0 {
    let budget_val = match config.max_total_bytes {
      Some(cap) => cap
      None => 0L
    }
    let needed = if min_achievable_bytes < I64_MAX {
      min_achievable_bytes
    } else {
      required_bytes
    }
    raise BudgetUnsatisfiable(
      needed, budget_val, "no feasible byte-range plan satisfies max_total_bytes, max_range_bytes, and max_requests",
    )
  }

  let rev : Array[ByteSpan] = []
  let mut cur_i = n
  let mut cur_k = best_k
  while cur_i > 0 {
    let prev_j = parent[cur_i * stride + cur_k]
    rev.push({ start: items[prev_j].start, end: items[cur_i - 1].end, })
    cur_i = prev_j
    cur_k = cur_k - 1
  }
  let out : Array[ByteSpan] = []
  let mut idx = rev.length() - 1
  while idx >= 0 {
    out.push(rev[idx])
    idx = idx - 1
  }
  out
}

///|
priv struct GapEntry {
  index : Int32
  gap : Int64
}

///|
fn merge_sort_gaps(gaps : Array[GapEntry]) -> Array[GapEntry] {
  let n = gaps.length()
  let mut src : Array[GapEntry] = []
  let mut dst : Array[GapEntry] = []
  for i = 0; i < n; i = i + 1 {
    src.push(gaps[i])
    dst.push(gaps[i])
  }
  let mut width = 1
  while width < n {
    let mut left = 0
    while left < n {
      let mid = if left + width < n { left + width } else { n }
      let right = if left + width * 2 < n { left + width * 2 } else { n }
      let mut i = left
      let mut j = mid
      let mut k = left
      while i < mid && j < right {
        if src[i].gap <= src[j].gap {
          dst[k] = src[i]
          i = i + 1
        } else {
          dst[k] = src[j]
          j = j + 1
        }
        k = k + 1
      }
      while i < mid {
        dst[k] = src[i]
        i = i + 1
        k = k + 1
      }
      while j < right {
        dst[k] = src[j]
        j = j + 1
        k = k + 1
      }
      left = left + width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  src
}

///|
/// O(n log n) sorted-gap greedy solver (exact optimal when `max_range_bytes` is
/// non-binding; used as scalable fallback when n > DP_EXACT_MAX_SPANS).
fn solve_greedy_budget(
  items : Array[ByteSpan],
  required_bytes : Int64,
  config : IoBudgetConfig,
) -> Array[ByteSpan] raise RangePlanError {
  let n = items.length()
  let padding_budget = match config.max_total_bytes {
    Some(cap) => cap - required_bytes
    None => I64_MAX
  }
  let break_even_gap = (config.rtt_ms / 1000.0 * config.throughput_bytes_per_sec).to_int64()
  let gaps : Array[GapEntry] = []
  for i = 0; i < n - 1; i = i + 1 {
    gaps.push({ index: i, gap: items[i + 1].start - items[i].end, })
  }
  let sorted_gaps = merge_sort_gaps(gaps)

  // Union-find over contiguous segment groups [group_start, group_end]
  let left_idx : Array[Int32] = Array::make(n, 0)
  let right_idx : Array[Int32] = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    left_idx[i] = i
    right_idx[i] = i
  }
  let merged_gap : Array[Bool] = Array::make(n - 1, false)
  let mut req_count = n
  let mut used_padding = 0L

  let min_req_target = match config.max_requests {
    Some(k) => k
    None => 0
  }

  for i = 0; i < sorted_gaps.length(); i = i + 1 {
    let g = sorted_gaps[i]
    let must_merge = min_req_target > 0 && req_count > min_req_target
    if !must_merge && g.gap >= break_even_gap {
      break
    }
    if g.gap > padding_budget - used_padding {
      continue
    }
    let l = left_idx[g.index]
    let r = right_idx[g.index + 1]
    let combined_len = items[r].end - items[l].start
    if combined_len <= config.max_range_bytes {
      merged_gap[g.index] = true
      used_padding = checked_add_i64(used_padding, g.gap, "greedy_padding")
      req_count = req_count - 1
      left_idx[r] = l
      right_idx[l] = r
    }
  }

  if min_req_target > 0 && req_count > min_req_target {
    let cap = match config.max_total_bytes {
      Some(c) => c
      None => 0L
    }
    raise BudgetUnsatisfiable(
      required_bytes, cap, "unable to meet max_requests within max_total_bytes and max_range_bytes",
    )
  }

  let out : Array[ByteSpan] = []
  let mut seg_start = items[0].start
  let mut seg_end = items[0].end
  for i = 0; i < n - 1; i = i + 1 {
    if merged_gap[i] {
      seg_end = items[i + 1].end
    } else {
      out.push({ start: seg_start, end: seg_end, })
      seg_start = items[i + 1].start
      seg_end = items[i + 1].end
    }
  }
  out.push({ start: seg_start, end: seg_end, })
  out
}

///|
/// Build a budget-bounded, network-aware byte-range execution plan.
pub fn plan_budgeted_ranges(
  spans : Array[ByteSpan],
  file_size : Int64,
  config : IoBudgetConfig,
) -> BytePlan raise RangePlanError {
  validate_budget_config(config)
  let normalized = normalize_required_spans(
    spans,
    file_size,
    config.max_range_bytes,
    config.allow_split_oversized,
  )
  let required_bytes = sum_span_bytes(normalized)
  match config.max_total_bytes {
    Some(cap) =>
      if required_bytes > cap {
        raise BudgetUnsatisfiable(
          required_bytes, cap, "required bytes exceed max_total_bytes even with zero padding",
        )
      }
    None => ()
  }
  if normalized.length() == 0 {
    return {
      file_size,
      planner_algorithm: "empty",
      required_spans: [],
      planned_requests: [],
      required_bytes: 0L,
      planned_bytes: 0L,
      overread_bytes: 0L,
      estimated_time_ms: 0.0,
    }
  }

  let (algo, planned) = if normalized.length() <= DP_EXACT_MAX_SPANS {
    ("dp_exact", solve_dp_exact(normalized, required_bytes, config))
  } else {
    (
      "greedy_budget_fallback",
      solve_greedy_budget(normalized, required_bytes, config),
    )
  }
  let planned_bytes = sum_span_bytes(planned)
  let overread_bytes = planned_bytes - required_bytes
  let est_ms = estimate_io_time_ms(planned.length(), planned_bytes, config)
  {
    file_size,
    planner_algorithm: algo,
    required_spans: normalized,
    planned_requests: planned,
    required_bytes,
    planned_bytes,
    overread_bytes,
    estimated_time_ms: est_ms,
  }
}

///|
/// Fixed-gap threshold coalescing baseline (Arrow / hyparquet style) over the
/// exact same normalized spans for apples-to-apples benchmarking.
pub fn plan_fixed_gap_baseline(
  spans : Array[ByteSpan],
  file_size : Int64,
  max_gap_bytes : Int64,
  max_range_bytes : Int64,
  config : IoBudgetConfig,
) -> BytePlan raise RangePlanError {
  if max_gap_bytes < 0L {
    raise InvalidLimit("max_gap_bytes must be >= 0")
  }
  validate_budget_config(config)
  let normalized = normalize_required_spans(
    spans,
    file_size,
    max_range_bytes,
    config.allow_split_oversized,
  )
  let required_bytes = sum_span_bytes(normalized)
  if normalized.length() == 0 {
    return {
      file_size,
      planner_algorithm: "fixed_gap",
      required_spans: [],
      planned_requests: [],
      required_bytes: 0L,
      planned_bytes: 0L,
      overread_bytes: 0L,
      estimated_time_ms: 0.0,
    }
  }
  let merged : Array[ByteSpan] = []
  let mut cur = normalized[0]
  for i = 1; i < normalized.length(); i = i + 1 {
    let next = normalized[i]
    let gap = next.start - cur.end
    let combined_len = next.end - cur.start
    if gap <= max_gap_bytes && combined_len <= max_range_bytes {
      cur = { start: cur.start, end: next.end, }
    } else {
      merged.push(cur)
      cur = next
    }
  }
  merged.push(cur)
  let planned_bytes = sum_span_bytes(merged)
  let est_ms = estimate_io_time_ms(merged.length(), planned_bytes, config)
  {
    file_size,
    planner_algorithm: "fixed_gap",
    required_spans: normalized,
    planned_requests: merged,
    required_bytes,
    planned_bytes,
    overread_bytes: planned_bytes - required_bytes,
    estimated_time_ms: est_ms,
  }
}
