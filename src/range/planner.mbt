///|
/// Errors raised while planning remote HTTP byte ranges.
#derive(Debug, Eq)
pub suberror RangePlanError {
  InvalidFileSize(Int64)
  InvalidSpan(Int64, Int64)
  InvalidLimit(String)
}

///|
/// Half-open byte span `[start, end)` within a Parquet object.
#derive(Debug, Eq)
pub(all) struct ByteSpan {
  start : Int64
  end : Int64
}

///|
/// Configuration controlling range coalescing for cloud object stores.
#derive(Debug, Eq)
pub(all) struct CoalesceOptions {
  max_gap_bytes : Int64
  max_range_bytes : Int64
}

///|
/// Default cloud-friendly coalescing thresholds (64 KiB gap, 4 MiB max span).
pub fn CoalesceOptions::default() -> CoalesceOptions {
  { max_gap_bytes: 65536L, max_range_bytes: 4194304L, }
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
/// Plan the initial suffix probe to read Parquet magic bytes, 4-byte footer
/// length, and footer metadata in a single HTTP request when possible.
pub fn plan_footer_probe(
  file_size : Int64,
  tail_hint_bytes : Int64,
) -> ByteSpan raise RangePlanError {
  // Minimum valid Parquet file: 4-byte PAR1 + 4-byte footer length + 4-byte PAR1 = 12 bytes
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
fn sort_spans_by_start(spans : Array[ByteSpan]) -> Array[ByteSpan] {
  let sorted : Array[ByteSpan] = []
  for i = 0; i < spans.length(); i = i + 1 {
    sorted.push(spans[i])
  }
  // Simple insertion sort: row-group column chunk lists are typically tens to hundreds of spans.
  for i = 1; i < sorted.length(); i = i + 1 {
    let key = sorted[i]
    let mut j = i - 1
    while j >= 0 &&
          (
            sorted[j].start > key.start ||
            (sorted[j].start == key.start && sorted[j].end > key.end)
          ) {
      sorted[j + 1] = sorted[j]
      j = j - 1
    }
    sorted[j + 1] = key
  }
  sorted
}

///|
/// Merge overlapping or nearby column chunk spans into coalesced HTTP Range requests.
pub fn coalesce_spans(
  spans : Array[ByteSpan],
  opts : CoalesceOptions,
) -> Array[ByteSpan] raise RangePlanError {
  if opts.max_gap_bytes < 0L {
    raise InvalidLimit("max_gap_bytes must be >= 0")
  }
  if opts.max_range_bytes <= 0L {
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
  }
  let sorted = sort_spans_by_start(spans)
  let merged : Array[ByteSpan] = []
  let mut cur = sorted[0]
  for i = 1; i < sorted.length(); i = i + 1 {
    let next = sorted[i]
    let gap = next.start - cur.end
    let candidate_end = if next.end > cur.end { next.end } else { cur.end }
    let candidate_len = candidate_end - cur.start
    if gap <= opts.max_gap_bytes && candidate_len <= opts.max_range_bytes {
      cur = { start: cur.start, end: candidate_end, }
    } else {
      merged.push(cur)
      cur = next
    }
  }
  merged.push(cur)
  merged
}
