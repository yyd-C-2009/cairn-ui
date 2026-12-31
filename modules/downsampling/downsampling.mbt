// C09 downsampling: visible range crop, gap-aware segments, LTTB and min-max
// envelope with explicit budget and endpoint guarantees. Output keeps original
// ascending indices and never merges across missing samples.

///|
pub(all) struct Sample {
  x : Double
  y : Double
}

///|
#derive(Eq, Debug)
pub(all) enum DownsampleStrategy {
  Lttb
  MinMax
}

///|
pub(all) struct DownsampleResult {
  segments : Array[Array[Int32]]
  strategy : DownsampleStrategy
  budget : Int32
  source_count : Int32
  scanned : Int32
}

///|
pub fn DownsampleResult::flat_indices(self : DownsampleResult) -> Array[Int32] {
  let out : Array[Int32] = []
  for seg in self.segments {
    for idx in seg {
      out.push(idx)
    }
  }
  out
}

///|
pub fn DownsampleResult::segment_count(self : DownsampleResult) -> Int32 {
  self.segments.length()
}

///|
fn ds_valid(s : Sample) -> Bool {
  @c.r3_is_finite(s.x) && @c.r3_is_finite(s.y)
}

///|
fn ds_visible_segments(
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
) -> (Array[Array[Int32]], Int32) {
  let segments : Array[Array[Int32]] = []
  let mut current : Array[Int32] = []
  let mut scanned = 0
  let mut i = 0
  while i < samples.length() {
    let s = samples[i]
    scanned = scanned + 1
    let valid = ds_valid(s)
    let in_range = valid && s.x >= xmin && s.x <= xmax
    if !valid || !in_range {
      if current.length() > 0 {
        segments.push(current)
        current = []
      }
    } else {
      current.push(i)
    }
    i = i + 1
  }
  if current.length() > 0 {
    segments.push(current)
  }
  (segments, scanned)
}

///|
pub fn visible_indices(
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
) -> Array[Int32] {
  let (segments, _) = ds_visible_segments(samples, xmin, xmax)
  let out : Array[Int32] = []
  for seg in segments {
    for idx in seg {
      out.push(idx)
    }
  }
  out
}

///|
fn ds_triangle_area(a : Sample, b : Sample, c2 : Sample) -> Double {
  ((a.x - c2.x) * (b.y - a.y) - (a.x - b.x) * (c2.y - a.y)).abs()
}

///|
/// Private bucket boundary contract: 0 <= j <= buckets <= interior,
/// buckets > 0. Widens before multiplying so large interiors cannot overflow
/// Int32; edge(0) = 1 and edge(buckets) = interior + 1 = n - 1.
fn bucket_edge(j : Int32, interior : Int32, buckets : Int32) -> Int32 {
  1 + (j.to_int64() * interior.to_int64() / buckets.to_int64()).to_int()
}

///|
fn ds_lttb_segment(
  samples : Array[Sample],
  idxs : Array[Int32],
  target : Int32,
) -> Array[Int32] {
  let n = idxs.length()
  if n <= target || target >= n {
    return idxs.copy()
  }
  if target <= 1 {
    return [idxs[0]]
  }
  if target == 2 {
    return [idxs[0], idxs[n - 1]]
  }
  let out : Array[Int32] = []
  out.push(idxs[0])
  let buckets = target - 2
  let interior = n - 2
  let mut anchor_pos = 0
  let mut i = 0
  while i < buckets {
    let start = bucket_edge(i, interior, buckets)
    let end = bucket_edge(i + 1, interior, buckets)
    let mut avg_x = 0.0
    let mut avg_y = 0.0
    if i + 1 < buckets {
      let ns = bucket_edge(i + 1, interior, buckets)
      let ne = bucket_edge(i + 2, interior, buckets)
      let mut count = 0
      let mut j = ns
      while j < ne {
        let p = samples[idxs[j]]
        avg_x = avg_x + p.x
        avg_y = avg_y + p.y
        count = count + 1
        j = j + 1
      }
      avg_x = avg_x / count.to_double()
      avg_y = avg_y / count.to_double()
    } else {
      let last_p = samples[idxs[n - 1]]
      avg_x = last_p.x
      avg_y = last_p.y
    }
    let avg_sample : Sample = { x: avg_x, y: avg_y }
    let anchor = samples[idxs[anchor_pos]]
    let mut best = start
    let mut best_area = ds_triangle_area(anchor, samples[idxs[start]], avg_sample)
    let mut k = start + 1
    while k < end {
      let area = ds_triangle_area(anchor, samples[idxs[k]], avg_sample)
      if area > best_area {
        best_area = area
        best = k
      }
      k = k + 1
    }
    out.push(idxs[best])
    anchor_pos = best
    i = i + 1
  }
  out.push(idxs[n - 1])
  out
}

///|
fn ds_deviation_from_endpoint_line(
  samples : Array[Sample],
  idxs : Array[Int32],
  pos : Int32,
) -> Double {
  let n = idxs.length()
  let first_p = samples[idxs[0]]
  let last_p = samples[idxs[n - 1]]
  let p = samples[idxs[pos]]
  let dx = last_p.x - first_p.x
  let interp_y = if dx == 0.0 {
    let t = pos.to_double() / (n - 1).to_double()
    first_p.y + (last_p.y - first_p.y) * t
  } else {
    first_p.y + (last_p.y - first_p.y) * ((p.x - first_p.x) / dx)
  }
  (p.y - interp_y).abs()
}

///|
fn ds_minmax_segment(
  samples : Array[Sample],
  idxs : Array[Int32],
  target : Int32,
) -> Array[Int32] {
  let n = idxs.length()
  if n <= target || target >= n {
    return idxs.copy()
  }
  if target <= 1 {
    return [idxs[0]]
  }
  if target == 2 {
    return [idxs[0], idxs[n - 1]]
  }
  let out : Array[Int32] = []
  out.push(idxs[0])
  let m = target - 2
  let interior = n - 2
  let buckets = (m + 1) / 2
  let mut b = 0
  while b < buckets {
    let start = bucket_edge(b, interior, buckets)
    let end = bucket_edge(b + 1, interior, buckets)
    let odd_last = (m % 2 == 1) && (b == buckets - 1)
    if odd_last {
      let mut best = start
      let mut best_dev = ds_deviation_from_endpoint_line(samples, idxs, start)
      let mut k = start + 1
      while k < end {
        let dev = ds_deviation_from_endpoint_line(samples, idxs, k)
        if dev > best_dev {
          best_dev = dev
          best = k
        }
        k = k + 1
      }
      out.push(idxs[best])
    } else {
      let mut min_i = start
      let mut max_i = start
      let mut k = start + 1
      while k < end {
        if samples[idxs[k]].y < samples[idxs[min_i]].y {
          min_i = k
        }
        if samples[idxs[k]].y > samples[idxs[max_i]].y {
          max_i = k
        }
        k = k + 1
      }
      let lo = min_i.min(max_i)
      let hi = min_i.max(max_i)
      out.push(idxs[lo])
      if hi != lo {
        out.push(idxs[hi])
      }
    }
    b = b + 1
  }
  out.push(idxs[n - 1])
  out
}

///|
/// Stable bottom-up merge sort of segment indices by (remainder descending,
/// source segment index ascending), using one reusable buffer. O(s log s)
/// worst case; comparisons are exact Int64/Int32 tests without subtraction.
fn ds_sort_remainders(order : Array[Int32], rems : Array[Int64]) -> Array[Int32] {
  (ds_sort_remainders_counted(order, rems)).0
}

///|
/// Same merge sort returning the number of element comparisons for audit tests.
fn ds_sort_remainders_counted(
  order : Array[Int32],
  rems : Array[Int64],
) -> (Array[Int32], Int32) {
  let n = order.length()
  if n <= 1 {
    return (order, 0)
  }
  let mut comparisons = 0
  let buf : Array[Int32] = Array::make(n, 0)
  let mut src = order
  let mut dst = buf
  let mut width = 1
  while width < n {
    let mut left = 0
    while left < n {
      let mid = (left + width).min(n)
      let right = (left + width * 2).min(n)
      let mut a = left
      let mut b = mid
      let mut k = left
      while a < mid && b < right {
        let ia = src[a]
        let ib = src[b]
        let ra = rems[ia]
        let rb = rems[ib]
        comparisons = comparisons + 1
        if ra > rb || (ra == rb && ia < ib) {
          dst[k] = ia
          a = a + 1
        } else {
          dst[k] = ib
          b = b + 1
        }
        k = k + 1
      }
      while a < mid {
        dst[k] = src[a]
        a = a + 1
        k = k + 1
      }
      while b < right {
        dst[k] = src[b]
        b = b + 1
        k = k + 1
      }
      left = left + width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  (src, comparisons)
}

///|
/// Allocate the effective total budget across visible segments. Every segment
/// receives one slot in source order, then segments with at least two points
/// receive a second slot, and remaining slots are distributed by unallocated
/// capacity using largest-remainder rounding with 64-bit products.
fn ds_allocate(total_budget : Int32, seg_lengths : Array[Int32]) -> Array[Int32] {
  let n = seg_lengths.length()
  let allocs : Array[Int32] = Array::make(n, 0)
  let mut remaining = total_budget
  let mut i = 0
  while i < n && remaining > 0 {
    allocs[i] = 1
    remaining = remaining - 1
    i = i + 1
  }
  i = 0
  while i < n && remaining > 0 {
    if seg_lengths[i] >= 2 && allocs[i] < seg_lengths[i] {
      allocs[i] = allocs[i] + 1
      remaining = remaining - 1
    }
    i = i + 1
  }
  if remaining > 0 {
    let caps : Array[Int32] = Array::make(n, 0)
    let mut total_cap : Int64 = 0L
    i = 0
    while i < n {
      let c = (seg_lengths[i] - allocs[i]).max(0)
      caps[i] = c
      total_cap = total_cap + c.to_int64()
      i = i + 1
    }
    if total_cap > 0L {
      let remain64 = remaining.to_int64()
      let rems : Array[Int64] = Array::make(n, 0L)
      let mut used = 0
      i = 0
      while i < n {
        if caps[i] > 0 {
          let num = remain64 * caps[i].to_int64()
          let share = num / total_cap
          let rem = num % total_cap
          let add = share.min(caps[i].to_int64()).to_int()
          allocs[i] = allocs[i] + add
          used = used + add
          rems[i] = rem
        }
        i = i + 1
      }
      let mut leftover = remaining - used
      if leftover <= 0 {
        return allocs
      }
      let order : Array[Int32] = []
      i = 0
      while i < n {
        if allocs[i] < seg_lengths[i] {
          order.push(i)
        }
        i = i + 1
      }
      let sorted = ds_sort_remainders(order, rems)
      let mut oi = 0
      while leftover > 0 && sorted.length() > 0 && oi < sorted.length() {
        let si = sorted[oi]
        if allocs[si] < seg_lengths[si] {
          allocs[si] = allocs[si] + 1
          leftover = leftover - 1
        }
        oi = oi + 1
      }
    }
  }
  allocs
}

///|
/// Downsample samples within [xmin, xmax] to a total budget. Missing/non-finite
/// samples split segments and are never bridged. Each result segment keeps its
/// first and last visible source indices when its allocated budget >= 2.
pub fn downsample(
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
  budget : Int32,
  strategy : DownsampleStrategy,
) -> Result[DownsampleResult, String] {
  if !@c.r3_is_finite(xmin) || !@c.r3_is_finite(xmax) || xmin > xmax {
    return Err("visible x range must be finite with xmin <= xmax")
  }
  if budget < 0 {
    return Err("budget must be non-negative")
  }
  let (visible_segments, scanned) = ds_visible_segments(samples, xmin, xmax)
  let out_segments : Array[Array[Int32]] = []
  let seg_count = visible_segments.length()
  if budget == 0 || seg_count == 0 {
    return Ok({
      segments: out_segments,
      strategy,
      budget,
      source_count: samples.length(),
      scanned,
    })
  }
  let total_visible = {
    let mut sum = 0
    for seg in visible_segments {
      sum = sum + seg.length()
    }
    sum
  }
  let effective_budget = budget.min(total_visible)
  let lengths : Array[Int32] = []
  for seg in visible_segments {
    lengths.push(seg.length())
  }
  let allocs = ds_allocate(effective_budget, lengths)
  let mut si = 0
  while si < seg_count {
    let seg = visible_segments[si]
    let alloc = allocs[si].min(seg.length()).max(0)
    if alloc == 0 {
      // Segment skipped when budget is exhausted.
    } else if alloc >= seg.length() {
      out_segments.push(seg.copy())
    } else if alloc == 1 {
      out_segments.push([seg[0]])
    } else {
      let chosen = match strategy {
        Lttb => ds_lttb_segment(samples, seg, alloc)
        MinMax => ds_minmax_segment(samples, seg, alloc)
      }
      out_segments.push(chosen)
    }
    si = si + 1
  }
  Ok({
    segments: out_segments,
    strategy,
    budget,
    source_count: samples.length(),
    scanned,
  })
}
///|
fn ds_minmax_range(
  samples : Array[Sample],
  start : Int32,
  end : Int32,
  target : Int32,
) -> Array[Int32] {
  let n = end - start
  let out : Array[Int32] = []
  if n <= target || target >= n {
    for k in 0..<n {
      out.push(start + k)
    }
    return out
  }
  if target <= 1 {
    return [start]
  }
  if target == 2 {
    return [start, start + n - 1]
  }
  out.push(start)
  let m = target - 2
  let interior = n - 2
  let buckets = (m + 1) / 2
  let mut b = 0
  while b < buckets {
    let bstart = bucket_edge(b, interior, buckets)
    let bend = bucket_edge(b + 1, interior, buckets)
    let odd_last = (m % 2 == 1) && (b == buckets - 1)
    if odd_last {
      let mut best = bstart
      // Deviation from the endpoint line for a contiguous range.
      let first_p = samples[start]
      let last_p = samples[start + n - 1]
      let dx = last_p.x - first_p.x
      let mut best_dev = {
        let p = samples[start + bstart]
        let interp_y = if dx == 0.0 {
          let t = bstart.to_double() / (n - 1).to_double()
          first_p.y + (last_p.y - first_p.y) * t
        } else {
          first_p.y + (last_p.y - first_p.y) * ((p.x - first_p.x) / dx)
        }
        (p.y - interp_y).abs()
      }
      let mut k = bstart + 1
      while k < bend {
        let p = samples[start + k]
        let interp_y = if dx == 0.0 {
          let t = k.to_double() / (n - 1).to_double()
          first_p.y + (last_p.y - first_p.y) * t
        } else {
          first_p.y + (last_p.y - first_p.y) * ((p.x - first_p.x) / dx)
        }
        let dev = (p.y - interp_y).abs()
        if dev > best_dev {
          best_dev = dev
          best = k
        }
        k = k + 1
      }
      out.push(start + best)
    } else {
      let mut min_i = bstart
      let mut max_i = bstart
      let mut k = bstart + 1
      while k < bend {
        if samples[start + k].y < samples[start + min_i].y {
          min_i = k
        }
        if samples[start + k].y > samples[start + max_i].y {
          max_i = k
        }
        k = k + 1
      }
      let lo = min_i.min(max_i)
      let hi = min_i.max(max_i)
      out.push(start + lo)
      if hi != lo {
        out.push(start + hi)
      }
    }
    b = b + 1
  }
  out.push(start + n - 1)
  out
}

///|
fn ds_lttb_range(
  samples : Array[Sample],
  start : Int32,
  end : Int32,
  target : Int32,
) -> Array[Int32] {
  let n = end - start
  let out : Array[Int32] = []
  if n <= target || target >= n {
    for k in 0..<n {
      out.push(start + k)
    }
    return out
  }
  if target <= 1 {
    return [start]
  }
  if target == 2 {
    return [start, start + n - 1]
  }
  out.push(start)
  let buckets = target - 2
  let interior = n - 2
  let mut anchor_pos = 0
  let mut i = 0
  while i < buckets {
    let bstart = bucket_edge(i, interior, buckets)
    let bend = bucket_edge(i + 1, interior, buckets)
    let mut avg_x = 0.0
    let mut avg_y = 0.0
    if i + 1 < buckets {
      let ns = bucket_edge(i + 1, interior, buckets)
      let ne = bucket_edge(i + 2, interior, buckets)
      let mut count = 0
      let mut j = ns
      while j < ne {
        let p = samples[start + j]
        avg_x = avg_x + p.x
        avg_y = avg_y + p.y
        count = count + 1
        j = j + 1
      }
      avg_x = avg_x / count.to_double()
      avg_y = avg_y / count.to_double()
    } else {
      let last_p = samples[start + n - 1]
      avg_x = last_p.x
      avg_y = last_p.y
    }
    let avg_sample : Sample = { x: avg_x, y: avg_y }
    let anchor = samples[start + anchor_pos]
    let mut best = bstart
    let mut best_area = ds_triangle_area(
      anchor,
      samples[start + bstart],
      avg_sample,
    )
    let mut k = bstart + 1
    while k < bend {
      let area = ds_triangle_area(anchor, samples[start + k], avg_sample)
      if area > best_area {
        best_area = area
        best = k
      }
      k = k + 1
    }
    out.push(start + best)
    anchor_pos = best
    i = i + 1
  }
  out.push(start + n - 1)
  out
}

///|
fn ds_lower_bound_x(samples : Array[Sample], x : Double, upper : Bool) -> Int32 {
  let mut lo = 0
  let mut hi = samples.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let mx = samples[mid].x
    let before = if upper {
      mx <= x
    } else {
      mx < x
    }
    if before {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Sorted-x fast path with identical output to `downsample`: caller contract
/// is that every sample has finite x and samples are ordered by x
/// non-decreasing (as for a time series). Visible bounds are located with
/// binary search and missing samples split contiguous index ranges, so no
/// per-sample index array is materialised.
pub fn downsample_sorted(
  samples : Array[Sample],
  xmin : Double,
  xmax : Double,
  budget : Int32,
  strategy : DownsampleStrategy,
) -> Result[DownsampleResult, String] {
  if !@c.r3_is_finite(xmin) || !@c.r3_is_finite(xmax) || xmin > xmax {
    return Err("visible x range must be finite with xmin <= xmax")
  }
  if budget < 0 {
    return Err("budget must be non-negative")
  }
  let scanned = samples.length()
  let out_segments : Array[Array[Int32]] = []
  if budget == 0 {
    return Ok({
      segments: out_segments,
      strategy,
      budget,
      source_count: samples.length(),
      scanned,
    })
  }
  let lo = ds_lower_bound_x(samples, xmin, false)
  let hi = ds_lower_bound_x(samples, xmax, true)
  if lo >= hi {
    return Ok({
      segments: out_segments,
      strategy,
      budget,
      source_count: samples.length(),
      scanned,
    })
  }
  let starts : Array[Int32] = []
  let ends : Array[Int32] = []
  let mut cur_start = lo
  let mut i = lo
  while i < hi {
    if !ds_valid(samples[i]) {
      if i > cur_start {
        starts.push(cur_start)
        ends.push(i)
      }
      cur_start = i + 1
    }
    i = i + 1
  }
  if hi > cur_start {
    starts.push(cur_start)
    ends.push(hi)
  }
  let seg_count = starts.length()
  if seg_count == 0 {
    return Ok({
      segments: out_segments,
      strategy,
      budget,
      source_count: samples.length(),
      scanned,
    })
  }
  let lengths : Array[Int32] = []
  let mut total_visible = 0
  for s in 0..<seg_count {
    let len = ends[s] - starts[s]
    lengths.push(len)
    total_visible = total_visible + len
  }
  let effective_budget = budget.min(total_visible)
  let allocs = ds_allocate(effective_budget, lengths)
  let mut si = 0
  while si < seg_count {
    let st = starts[si]
    let en = ends[si]
    let len = en - st
    let alloc = allocs[si].min(len).max(0)
    if alloc == 0 {
      // Segment skipped when budget is exhausted.
    } else if alloc >= len {
      let seg : Array[Int32] = []
      for k in 0..<len {
        seg.push(st + k)
      }
      out_segments.push(seg)
    } else if alloc == 1 {
      out_segments.push([st])
    } else {
      let chosen = match strategy {
        Lttb => ds_lttb_range(samples, st, en, alloc)
        MinMax => ds_minmax_range(samples, st, en, alloc)
      }
      out_segments.push(chosen)
    }
    si = si + 1
  }
  Ok({
    segments: out_segments,
    strategy,
    budget,
    source_count: samples.length(),
    scanned,
  })
}
