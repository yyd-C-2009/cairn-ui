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
fn ds_lttb_segment(
  samples : Array[Sample],
  idxs : Array[Int32],
  target : Int32,
) -> Array[Int32] {
  let n = idxs.length()
  if n <= target || target >= n {
    return idxs.copy()
  }
  if target <= 2 {
    return [idxs[0], idxs[n - 1]]
  }
  let out : Array[Int32] = []
  out.push(idxs[0])
  let bucket = (n - 2).to_double() / (target - 2).to_double()
  let mut a_index = 0
  let mut i = 0
  while i < target - 2 {
    let range_start = ((i + 1).to_double() * bucket).to_int() + 1
    let range_end = (((i + 2).to_double() * bucket).to_int() + 1).min(n - 1)
    let mut avg_x = 0.0
    let mut avg_y = 0.0
    let mut avg_n = 0
    let mut j = range_start
    let end_inc = if i == target - 3 { n - 1 } else { range_end }
    while j < end_inc && j < n - 1 {
      let p = samples[idxs[j]]
      avg_x = avg_x + p.x
      avg_y = avg_y + p.y
      avg_n = avg_n + 1
      j = j + 1
    }
    if avg_n == 0 {
      avg_x = samples[idxs[n - 1]].x
      avg_y = samples[idxs[n - 1]].y
    } else {
      avg_x = avg_x / avg_n.to_double()
      avg_y = avg_y / avg_n.to_double()
    }
    let avg_sample : Sample = { x: avg_x, y: avg_y }
    let cur_start = ((i.to_double() * bucket).to_int() + 1).max(1)
    let cur_end = (((i + 1).to_double() * bucket).to_int() + 1).min(n - 1)
    let anchor = samples[idxs[a_index]]
    let mut best = -1
    let mut best_area = -1.0
    let mut k = cur_start
    while k < cur_end {
      let area = ds_triangle_area(anchor, samples[idxs[k]], avg_sample)
      if area > best_area {
        best_area = area
        best = k
      }
      k = k + 1
    }
    if best >= 0 {
      out.push(idxs[best])
      a_index = best
    }
    i = i + 1
  }
  out.push(idxs[n - 1])
  out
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
  if target <= 2 {
    return [idxs[0], idxs[n - 1]]
  }
  let out : Array[Int32] = []
  out.push(idxs[0])
  let buckets = target - 2
  let mut b = 0
  let interior = n - 2
  while b < buckets {
    let start = 1 + (b * interior) / buckets
    let end = 1 + ((b + 1) * interior) / buckets
    if end > start {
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
      let a = min_i.min(max_i)
      let bb = min_i.max(max_i)
      if a > 0 && a < n - 1 {
        out.push(idxs[a])
      }
      if bb != a && bb > 0 && bb < n - 1 {
        out.push(idxs[bb])
      }
    }
    b = b + 1
  }
  out.push(idxs[n - 1])
  // Deduplicate while preserving ascending index order.
  let uniq : Array[Int32] = []
  for idx in out {
    let mut seen = false
    for existing in uniq {
      if existing == idx {
        seen = true
      }
    }
    if !seen {
      uniq.push(idx)
    }
  }
  uniq
}

///|
fn ds_sort_indices(arr : Array[Int32]) -> Array[Int32] {
  let copy = arr.copy()
  let n = copy.length()
  let mut i = 1
  while i < n {
    let v = copy[i]
    let mut j = i - 1
    while j >= 0 && copy[j] > v {
      copy[j + 1] = copy[j]
      j = j - 1
    }
    copy[j + 1] = v
    i = i + 1
  }
  copy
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
  // Allocate at least 2 per segment when possible; distribute remainder by size.
  let mut remaining = budget
  let allocs : Array[Int32] = []
  for seg in visible_segments {
    if remaining <= 0 {
      allocs.push(0)
    } else if remaining == 1 {
      allocs.push(1)
      remaining = 0
    } else {
      allocs.push(2)
      remaining = remaining - 2
    }
  }
  let total_visible = {
    let mut sum = 0
    for seg in visible_segments {
      sum = sum + seg.length()
    }
    sum
  }
  if remaining > 0 && total_visible > 0 {
    let mut i = 0
    while remaining > 0 && i < seg_count {
      let seg_len = visible_segments[i].length()
      let extra = (remaining * seg_len / total_visible).max(1)
      let take = extra.min(remaining)
      allocs[i] = allocs[i] + take
      remaining = remaining - take
      i = i + 1
    }
  }
  let mut si = 0
  while si < seg_count {
    let seg = visible_segments[si]
    let alloc = allocs[si].min(seg.length()).max(0)
    if alloc == 1 {
      out_segments.push([seg[0]])
    } else if alloc >= 2 {
      let chosen = match strategy {
        Lttb => ds_lttb_segment(samples, seg, alloc)
        MinMax => ds_minmax_segment(samples, seg, alloc)
      }
      out_segments.push(ds_sort_indices(chosen))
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
