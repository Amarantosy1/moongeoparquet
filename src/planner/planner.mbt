///|
/// Errors raised during end-to-end spatial query planning or execution.
#derive(Debug, Eq)
pub suberror PlanError {
  MetadataError(String)
  RangeError(String)
  IoError(String)
}

///|
/// Spatial query specification with column projection.
#derive(Debug, Eq)
pub(all) struct QueryRequest {
  geometry_column : String
  projected_columns : Array[String]
  query_bbox : @bbox.BBox
}

///|
/// Per-row-group decision record inside a `QueryPlan`.
#derive(Debug, Eq)
pub(all) struct RowGroupPlanEntry {
  row_group_index : Int32
  num_rows : Int64
  decision : @bbox.PruneDecision
  projected_spans : Array[@range.ByteSpan]
}

///|
/// Machine-readable spatial query execution plan emitted prior to fetching data pages.
#derive(Debug, Eq)
pub(all) struct QueryPlan {
  file_size : Int64
  footer_bytes : Int64
  geometry_column : String
  projected_columns : Array[String]
  row_groups : Array[RowGroupPlanEntry]
  kept_row_groups : Int32
  pruned_row_groups : Int32
  conservative_kept_row_groups : Int32
  byte_plan : @range.BytePlan
}

///|
/// Fetched byte slice returned by executing a planned request.
#derive(Debug, Eq)
pub(all) struct FetchedSpan {
  span : @range.ByteSpan
  bytes : Bytes
}

///|
fn is_column_projected(path : Array[String], projected : Array[String]) -> Bool {
  if path.length() == 0 {
    return false
  }
  let root = path[0]
  for i = 0; i < projected.length(); i = i + 1 {
    if projected[i] == root {
      return true
    }
  }
  false
}

///|
/// Build a verifiable, budget-bounded spatial `QueryPlan` from a decoded Parquet footer.
pub fn plan_spatial_query(
  footer : @footer.ParquetFooter,
  file_size : Int64,
  footer_bytes : Int64,
  request : QueryRequest,
  config : @range.IoBudgetConfig,
) -> QueryPlan raise PlanError {
  let geo_meta : @metadata.GeoParquetMetadata? = match
    footer.geo_json_metadata() {
    Some(raw) => {
      let parsed = @metadata.parse_geo_json(raw) catch {
        err => raise MetadataError(err.to_string())
      }
      Some(parsed)
    }
    None => None
  }
  let sources = @footer.extract_row_group_spatial_sources(
    footer,
    request.geometry_column,
    geo_meta,
  )
  let decisions = @bbox.prune_row_groups(sources, request.query_bbox)

  let effective_cols : Array[String] = []
  let mut has_geom = false
  for i = 0; i < request.projected_columns.length(); i = i + 1 {
    let c = request.projected_columns[i]
    effective_cols.push(c)
    if c == request.geometry_column {
      has_geom = true
    }
  }
  if not(has_geom) {
    effective_cols.push(request.geometry_column)
  }

  let row_groups : Array[RowGroupPlanEntry] = []
  let all_required_spans : Array[@range.ByteSpan] = []
  let mut kept = 0
  let mut pruned = 0
  let mut conservative_kept = 0

  for i = 0; i < footer.row_groups.length(); i = i + 1 {
    let rg = footer.row_groups[i]
    let dec = decisions[i]
    let rg_spans : Array[@range.ByteSpan] = []
    match dec {
      @bbox.PruneDecision::Pruned(_, _) => pruned = pruned + 1
      @bbox.PruneDecision::Kept(_, _, is_conservative) => {
        kept = kept + 1
        if is_conservative {
          conservative_kept = conservative_kept + 1
        }
        for c = 0; c < rg.columns.length(); c = c + 1 {
          let chunk = rg.columns[c]
          if is_column_projected(chunk.path_in_schema, effective_cols) {
            let sp = @footer.column_chunk_byte_span(chunk)
            rg_spans.push(sp)
            all_required_spans.push(sp)
          }
        }
      }
    }
    row_groups.push({
      row_group_index: i,
      num_rows: rg.num_rows,
      decision: dec,
      projected_spans: rg_spans,
    })
  }

  let byte_plan = @range.plan_budgeted_ranges(
    all_required_spans, file_size, config,
  ) catch {
    err => raise RangeError(err.to_string())
  }
  {
    file_size,
    footer_bytes,
    geometry_column: request.geometry_column,
    projected_columns: effective_cols,
    row_groups,
    kept_row_groups: kept,
    pruned_row_groups: pruned,
    conservative_kept_row_groups: conservative_kept,
    byte_plan,
  }
}

///|
/// Execute ONLY the byte ranges authorized by `plan` through `AuditedRangeReader`
/// and return both fetched byte slices and the post-execution `ExecutionReceipt`.
pub fn[R : @io.ByteRangeReader] execute_query_plan(
  plan : QueryPlan,
  audited : @io.AuditedRangeReader[R],
) -> (Array[FetchedSpan], @io.ExecutionReceipt) raise PlanError {
  let fetched : Array[FetchedSpan] = []
  let reqs = plan.byte_plan.planned_requests
  for i = 0; i < reqs.length(); i = i + 1 {
    let sp = reqs[i]
    let bytes = audited.fetch(sp) catch {
      err => raise IoError(err.to_string())
    }
    fetched.push({ span: sp, bytes, })
  }
  let receipt = audited.receipt(
    reqs.length(),
    plan.byte_plan.planned_bytes,
    true,
  )
  (fetched, receipt)
}

///|
fn span_to_json(s : @range.ByteSpan) -> Json {
  let obj : Map[String, Json] = Map::new()
  obj["start"] = Json::number(s.start.to_double())
  obj["end"] = Json::number(s.end.to_double())
  obj["bytes"] = Json::number(s.len().to_double())
  obj["http_range"] = Json::string(s.to_http_range_header())
  Json::object(obj)
}

///|
fn decision_to_json(entry : RowGroupPlanEntry) -> Json {
  let obj : Map[String, Json] = Map::new()
  obj["row_group"] = Json::number(entry.row_group_index.to_double())
  obj["num_rows"] = Json::number(entry.num_rows.to_double())
  match entry.decision {
    @bbox.PruneDecision::Pruned(reason, _) => {
      obj["status"] = Json::string("pruned")
      obj["conservative"] = Json::boolean(false)
      obj["reason"] = Json::string(reason)
    }
    @bbox.PruneDecision::Kept(reason, _, cons) => {
      obj["status"] = Json::string("kept")
      obj["conservative"] = Json::boolean(cons)
      obj["reason"] = Json::string(reason)
    }
  }
  Json::object(obj)
}

///|
/// Serialize a `QueryPlan` into a deterministic, machine-readable JSON string.
pub fn QueryPlan::to_json_string(self : QueryPlan) -> String {
  let root : Map[String, Json] = Map::new()
  root["file_size"] = Json::number(self.file_size.to_double())
  root["footer_bytes"] = Json::number(self.footer_bytes.to_double())
  root["geometry_column"] = Json::string(self.geometry_column)
  let cols : Array[Json] = []
  for i = 0; i < self.projected_columns.length(); i = i + 1 {
    cols.push(Json::string(self.projected_columns[i]))
  }
  root["projected_columns"] = Json::array(cols)
  root["kept_row_groups"] = Json::number(self.kept_row_groups.to_double())
  root["pruned_row_groups"] = Json::number(self.pruned_row_groups.to_double())
  root["conservative_kept_row_groups"] = Json::number(
    self.conservative_kept_row_groups.to_double(),
  )
  root["planner_algorithm"] = Json::string(self.byte_plan.planner_algorithm)
  root["required_bytes"] = Json::number(
    self.byte_plan.required_bytes.to_double(),
  )
  root["planned_bytes"] = Json::number(self.byte_plan.planned_bytes.to_double())
  root["overread_bytes"] = Json::number(
    self.byte_plan.overread_bytes.to_double(),
  )
  root["estimated_time_ms"] = Json::number(self.byte_plan.estimated_time_ms)
  let rgs : Array[Json] = []
  for i = 0; i < self.row_groups.length(); i = i + 1 {
    rgs.push(decision_to_json(self.row_groups[i]))
  }
  root["row_groups"] = Json::array(rgs)
  let reqs : Array[Json] = []
  for i = 0; i < self.byte_plan.planned_requests.length(); i = i + 1 {
    reqs.push(span_to_json(self.byte_plan.planned_requests[i]))
  }
  root["planned_requests"] = Json::array(reqs)
  Json::object(root).stringify()
}
