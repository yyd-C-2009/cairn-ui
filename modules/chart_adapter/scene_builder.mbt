// R4.3 chart scene builder: ChartDocument -> VectorScene. Uses the shared
// ChartTransform (data<->viewport), Downsampling (MinMax) and math typesetter
// for axis labels; explicit series colors are retained while axes/labels follow
// the active theme.

///|
pub(all) struct ChartSceneOptions {
  width : Double
  height : Double
  theme : @vg.VectorThemeColors
  show_axes : Bool
  show_grid : Bool
  show_legend : Bool
  show_residual : Bool
  font_size : Double
  margin_left : Double
  margin_right : Double
  margin_top : Double
  margin_bottom : Double
  domain_override : ChartDomain?
  x_label_tex : String?
  y_label_tex : String?
  title_tex : String?
  max_points_per_segment : Int32
}

///|
pub fn ChartSceneOptions::default() -> ChartSceneOptions {
  {
    width: 640.0,
    height: 400.0,
    theme: @vg.VectorThemeColors::light(),
    show_axes: true,
    show_grid: true,
    show_legend: true,
    show_residual: false,
    font_size: 12.0,
    margin_left: 64.0,
    margin_right: 22.0,
    margin_top: 34.0,
    margin_bottom: 48.0,
    domain_override: None,
    x_label_tex: None,
    y_label_tex: None,
    title_tex: None,
    max_points_per_segment: 2000,
  }
}

///|
pub(all) struct ChartSceneStats {
  series_count : Int32
  mut source_segments : Int32
  mut drawn_segments : Int32
  mut drawn_points : Int32
  mut scatter_points : Int32
  mut error_bar_count : Int32
  mut residual_points : Int32
  mut tick_count : Int32
  mut math_label_count : Int32
  clipped_to_plot : Bool
}

///|
pub(all) struct ChartSceneResult {
  scene : @vg.VectorScene
  transform : @charts.ChartTransform
  residual_transform : @charts.ChartTransform?
  stats : ChartSceneStats
}

///|
pub fn ChartSceneResult::data_to_screen(
  self : ChartSceneResult,
  x : Double,
  y : Double,
) -> (Double, Double)? {
  self.transform.map_point({ x, y })
}

///|
pub fn ChartSceneResult::screen_to_data(
  self : ChartSceneResult,
  px : Double,
  py : Double,
) -> (Double, Double) {
  (self.transform.inverse_x(px), self.transform.inverse_y(py))
}

///|
fn chart_rect_path(x : Double, y : Double, w : Double, h : Double) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  p
}

///|
fn chart_circle_path(cx : Double, cy : Double, r : Double) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  p.move_to(cx + r, cy)
  p.arc_to(r, r, 0.0, false, true, cx - r, cy)
  p.arc_to(r, r, 0.0, false, true, cx + r, cy)
  p.close()
  p
}

///|
fn chart_add_line_item(
  items : Array[@vg.VectorItem],
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  width : Double,
  brush : @vg.VectorBrush,
) -> Unit {
  let p = @vg.VectorPath::new()
  p.move_to(x1, y1)
  p.line_to(x2, y2)
  items.push(
    @vg.VectorItem::Shape(
      p,
      @vg.VectorStyle::stroke_only(brush, width),
      @vg.VectorTransform::identity(),
    ),
  )
}

///|
fn chart_add_text(
  scene : @vg.VectorScene,
  text : String,
  x : Double,
  y : Double,
  size : Double,
  brush : @vg.VectorBrush,
  anchor : @vg.VectorTextAnchor,
  transform : @vg.VectorTransform,
) -> Unit {
  if text.length() == 0 {
    return
  }
  let t = @vg.VectorText::new(text, x, y, size)
  let vt = { ..t, anchor }
  scene.add_text(vt, brush, transform)
}

///|
fn chart_math_label_inner(text : String) -> String? {
  let t = text.trim().to_string()
  if t.length() >= 3 && t.has_prefix("$") && t.has_suffix("$") {
    Some(t[1:t.length() - 1].to_string())
  } else {
    None
  }
}

///|
fn chart_add_axis_label(
  scene : @vg.VectorScene,
  text : String,
  x : Double,
  y : Double,
  size : Double,
  brush : @vg.VectorBrush,
  anchor : @vg.VectorTextAnchor,
  outer : @vg.VectorTransform,
  measure : &@c.Measure,
  stats : ChartSceneStats,
) -> Unit {
  match chart_math_label_inner(text) {
    None => chart_add_text(scene, text, x, y, size, brush, anchor, outer)
    Some(inner) => {
      let opts = {
        ..@math_typeset.MathRenderOptions::default(false),
        font_size_dip: size,
        color: brush,
      }
      let layout = @math_typeset.math_engine_layout(
        @math_typeset.Latex(inner), opts, measure,
      )
      if !layout.has_errors() && layout.width > 0.0 {
        let offset = match anchor {
          AnchorStart => 0.0
          AnchorMiddle => layout.width / 2.0
          AnchorEnd => layout.width
        }
        let local = @vg.VectorTransform::translate(
          x - offset, y - layout.baseline,
        )
        let transform = outer.mul(local)
        let items : Array[@vg.VectorItem] = []
        for it in layout.vector_scene.items {
          items.push(it)
        }
        scene.add(@vg.VectorItem::Group(items, transform, None))
        stats.math_label_count = stats.math_label_count + 1
      } else {
        chart_add_text(scene, text, x, y, size, brush, anchor, outer)
      }
    }
  }
}

///|
fn chart_axis_display_text(axis : ChartAxis) -> String {
  if axis.unit == "" {
    axis.label
  } else if axis.label == "" {
    "(" + axis.unit + ")"
  } else {
    axis.label + " (" + axis.unit + ")"
  }
}

///|
fn chart_parse_line_dash(style : String) -> Array[Double] {
  match style {
    "dashed" => [6.0, 4.0]
    "dotted" => [2.0, 3.0]
    _ => []
  }
}

///|
fn chart_is_sorted_x(pts : Array[ChartPoint]) -> Bool {
  for i in 1..<pts.length() {
    if pts[i].x < pts[i - 1].x {
      return false
    }
  }
  true
}

///|
fn chart_build_curve_segments(
  series : ChartSeries,
  transform : @charts.ChartTransform,
  options : ChartSceneOptions,
  items : Array[@vg.VectorItem],
  stats : ChartSceneStats,
) -> Unit {
  if series.hidden || series.state != "ok" {
    return
  }
  let brush = @vg.VectorBrush::ExplicitColor(series.color)
  let dash = chart_parse_line_dash(series.style)
  let width = if series.kind is ChartFit {
    1.8
  } else {
    1.5
  }
  for seg in series.segments {
    let pts = seg.points
    if pts.length() < 2 {
      continue
    }
    let samples : Array[@downsampling.Sample] = []
    for p in pts {
      samples.push({ x: p.x, y: p.y })
    }
    let index_runs : Array[Array[Int32]] = []
    if pts.length() > options.max_points_per_segment && chart_is_sorted_x(pts) {
      match
        @downsampling.downsample_sorted(
          samples,
          transform.domain.xmin,
          transform.domain.xmax,
          options.max_points_per_segment,
          @downsampling.DownsampleStrategy::MinMax,
        ) {
        Ok(res) =>
          for run in res.segments {
            index_runs.push(run)
          }
        Err(_) => {
          let all : Array[Int32] = []
          for i in 0..<pts.length() {
            all.push(i)
          }
          index_runs.push(all)
        }
      }
    } else {
      let all : Array[Int32] = []
      for i in 0..<pts.length() {
        all.push(i)
      }
      index_runs.push(all)
    }
    for run in index_runs {
      if run.length() < 2 {
        continue
      }
      let path = @vg.VectorPath::new()
      let mut started = false
      let mut count = 0
      for idx in run {
        let p = pts[idx]
        if !@c.r3_is_finite(p.x) || !@c.r3_is_finite(p.y) {
          started = false
          continue
        }
        match transform.map_point({ x: p.x, y: p.y }) {
          None => started = false
          Some((px, py)) => {
            if !started {
              path.move_to(px, py)
              started = true
            } else {
              path.line_to(px, py)
            }
            count = count + 1
          }
        }
      }
      if count >= 2 {
        let style : @vg.VectorStyle = {
          ..@vg.VectorStyle::stroke_only(brush, width),
          stroke_style: {
            width,
            cap: RoundCap,
            join: RoundJoin,
            miter_limit: 4.0,
            dash,
            dash_offset: 0.0,
          },
        }
        items.push(
          @vg.VectorItem::Shape(path, style, @vg.VectorTransform::identity()),
        )
        stats.drawn_segments = stats.drawn_segments + 1
        stats.drawn_points = stats.drawn_points + count
      }
    }
  }
}

///|
fn chart_build_scatter(
  doc : ChartDocument,
  transform : @charts.ChartTransform,
  plot : @charts.ChartViewport,
  plot_items : Array[@vg.VectorItem],
  stats : ChartSceneStats,
) -> Unit {
  match doc.scatter {
    None => ()
    Some(scatter) => {
      if scatter.hidden {
        return
      }
      let brush = @vg.VectorBrush::ExplicitColor(scatter.color)
      for seg in doc.error_bar_segments() {
        if seg.points.length() < 2 {
          continue
        }
        match
          (
            transform.map_point({ x: seg.points[0].x, y: seg.points[0].y }),
            transform.map_point({ x: seg.points[1].x, y: seg.points[1].y }),
          ) {
          (Some((x1, y1)), Some((x2, y2))) => {
            chart_add_line_item(plot_items, x1, y1, x2, y2, 1.0, brush)
            if (x1 - x2).abs() < 1.0e-6 {
              chart_add_line_item(plot_items, x1 - 4.0, y1, x1 + 4.0, y1, 1.0, brush)
              chart_add_line_item(plot_items, x2 - 4.0, y2, x2 + 4.0, y2, 1.0, brush)
            } else if (y1 - y2).abs() < 1.0e-6 {
              chart_add_line_item(plot_items, x1, y1 - 4.0, x1, y1 + 4.0, 1.0, brush)
              chart_add_line_item(plot_items, x2, y2 - 4.0, x2, y2 + 4.0, 1.0, brush)
            }
            stats.error_bar_count = stats.error_bar_count + 1
          }
          _ => ()
        }
      }
      for seg in scatter.segments {
        for p in seg.points {
          match transform.map_point({ x: p.x, y: p.y }) {
            None => ()
            Some((px, py)) =>
              if px >= plot.x - 4.0 && px <= plot.x + plot.w + 4.0 &&
                py >= plot.y - 4.0 && py <= plot.y + plot.h + 4.0 {
                let marker = chart_circle_path(px, py, 3.2)
                plot_items.push(
                  @vg.VectorItem::Shape(
                    marker,
                    @vg.VectorStyle::fill_only(brush),
                    @vg.VectorTransform::identity(),
                  ),
                )
                stats.scatter_points = stats.scatter_points + 1
              }
          }
        }
      }
    }
  }
}

///|
fn chart_draw_axes_and_grid(
  scene : @vg.VectorScene,
  doc : ChartDocument,
  transform : @charts.ChartTransform,
  plot : @charts.ChartViewport,
  options : ChartSceneOptions,
  measure : &@c.Measure,
  plot_items : Array[@vg.VectorItem],
  stats : ChartSceneStats,
) -> Unit {
  let theme = options.theme
  let grid_brush = @vg.VectorBrush::ExplicitColor(
    @vg.vector_apply_opacity(theme.secondary, 0.28),
  )
  let axis_brush = @vg.VectorBrush::ExplicitColor(theme.secondary)
  let tick_brush = @vg.VectorBrush::ThemeSecondary
  let fs = options.font_size
  let ticks_x = @charts.compute_ticks(transform, true, 6, measure, fs)
  let ticks_y = @charts.compute_ticks(transform, false, 7, measure, fs)
  for tick in ticks_x {
    if options.show_grid && tick.label_visible {
      chart_add_line_item(
        plot_items, tick.pixel, plot.y, tick.pixel, plot.y + plot.h, 1.0,
        grid_brush,
      )
    }
    if options.show_axes && tick.label_visible {
      chart_add_text(
        scene, tick.label, tick.pixel, plot.y + plot.h + fs + 5.0, fs,
        tick_brush, AnchorMiddle, @vg.VectorTransform::identity(),
      )
    }
    stats.tick_count = stats.tick_count + 1
  }
  for tick in ticks_y {
    if options.show_grid && tick.label_visible {
      chart_add_line_item(
        plot_items, plot.x, tick.pixel, plot.x + plot.w, tick.pixel, 1.0,
        grid_brush,
      )
    }
    if options.show_axes && tick.label_visible {
      chart_add_text(
        scene, tick.label, plot.x - 6.0, tick.pixel + fs * 0.35, fs,
        tick_brush, AnchorEnd, @vg.VectorTransform::identity(),
      )
    }
    stats.tick_count = stats.tick_count + 1
  }
  if options.show_axes {
    chart_add_line_item(
      plot_items, plot.x, plot.y, plot.x, plot.y + plot.h, 1.3, axis_brush,
    )
    chart_add_line_item(
      plot_items, plot.x, plot.y + plot.h, plot.x + plot.w, plot.y + plot.h,
      1.3, axis_brush,
    )
    let x_text = match options.x_label_tex {
      Some(s) => s
      None => chart_axis_display_text(doc.x_axis)
    }
    chart_add_axis_label(
      scene, x_text, plot.x + plot.w / 2.0, plot.y + plot.h + fs * 2.6 + 6.0,
      fs, tick_brush, AnchorMiddle, @vg.VectorTransform::identity(), measure,
      stats,
    )
    let y_text = match options.y_label_tex {
      Some(s) => s
      None => chart_axis_display_text(doc.y_axis)
    }
    let rot = @vg.VectorTransform::rotate_deg(-90.0)
    let y_outer = @vg.VectorTransform::translate(
      plot.x - 44.0, plot.y + plot.h / 2.0,
    ).mul(rot)
    chart_add_axis_label(
      scene, y_text, 0.0, 0.0, fs, tick_brush, AnchorMiddle, y_outer, measure,
      stats,
    )
  }
}

///|
fn chart_build_residual(
  scene : @vg.VectorScene,
  doc : ChartDocument,
  options : ChartSceneOptions,
  plot_area : @charts.ChartViewport,
  measure : &@c.Measure,
  stats : ChartSceneStats,
) -> (@charts.ChartTransform?, Array[@vg.VectorItem]) {
  let panel_items : Array[@vg.VectorItem] = []
  match doc.residual_domain() {
    None => (None, panel_items)
    Some(rdom) => {
      match
        @charts.ChartTransform::new(
          { xmin: rdom.xmin, xmax: rdom.xmax, ymin: rdom.ymin, ymax: rdom.ymax },
          { x: plot_area.x, y: plot_area.y, w: plot_area.w, h: plot_area.h },
        ) {
        Err(_) => (None, panel_items)
        Ok(rt) => {
          let theme = options.theme
          let axis_brush = @vg.VectorBrush::ExplicitColor(theme.secondary)
          let grid_brush = @vg.VectorBrush::ExplicitColor(
            @vg.vector_apply_opacity(theme.secondary, 0.28),
          )
          let zero_y = rt.map_y(0.0)
          chart_add_line_item(
            panel_items, plot_area.x, zero_y, plot_area.x + plot_area.w, zero_y,
            1.0, grid_brush,
          )
          chart_add_line_item(
            panel_items, plot_area.x, plot_area.y, plot_area.x,
            plot_area.y + plot_area.h, 1.2, axis_brush,
          )
          chart_add_line_item(
            panel_items, plot_area.x, plot_area.y + plot_area.h,
            plot_area.x + plot_area.w, plot_area.y + plot_area.h, 1.2,
            axis_brush,
          )
          let rfs = (options.font_size - 2.0).max(8.0)
          for tick in @charts.compute_ticks(rt, false, 3, measure, rfs) {
            if tick.label_visible {
              chart_add_text(
                scene, tick.label, plot_area.x - 4.0,
                tick.pixel + rfs * 0.35, rfs, @vg.ThemeSecondary, AnchorEnd,
                @vg.VectorTransform::identity(),
              )
            }
          }
          let brush = @vg.VectorBrush::ExplicitColor(0xFFDB2777U)
          match doc.residuals {
            None => ()
            Some(res) => {
              let n = res.x_values.length().min(res.residuals.length())
              for i in 0..<n {
                let x = res.x_values[i]
                let y = res.residuals[i]
                if !@c.r3_is_finite(x) || !@c.r3_is_finite(y) {
                  continue
                }
                match rt.map_point({ x, y }) {
                  None => ()
                  Some((px, py)) =>
                    if px >= plot_area.x - 4.0 &&
                      px <= plot_area.x + plot_area.w + 4.0 &&
                      py >= plot_area.y - 4.0 &&
                      py <= plot_area.y + plot_area.h + 4.0 {
                      let marker = chart_circle_path(px, py, 2.4)
                      panel_items.push(
                        @vg.VectorItem::Shape(
                          marker,
                          @vg.VectorStyle::fill_only(brush),
                          @vg.VectorTransform::identity(),
                        ),
                      )
                      stats.residual_points = stats.residual_points + 1
                    }
                }
              }
            }
          }
          (Some(rt), panel_items)
        }
      }
    }
  }
}

///|
fn chart_build_legend_and_title(
  scene : @vg.VectorScene,
  doc : ChartDocument,
  plot : @charts.ChartViewport,
  options : ChartSceneOptions,
  stats : ChartSceneStats,
  measure : &@c.Measure,
) -> Unit {
  let title = match options.title_tex {
    Some(t) => t
    None => doc.title
  }
  if title.length() > 0 {
    chart_add_axis_label(
      scene, title, options.width / 2.0, 20.0, options.font_size + 2.0,
      @vg.ThemeForeground, AnchorMiddle, @vg.VectorTransform::identity(),
      measure, stats,
    )
  }
  if !options.show_legend || doc.legend.entries.length() == 0 {
    return
  }
  let mut y = plot.y + 18.0
  for series in doc.series {
    if series.hidden || series.state != "ok" {
      continue
    }
    let x = plot.x + 10.0
    let swatch = chart_rect_path(x, y - 8.0, 16.0, 3.0)
    scene.add_shape(
      swatch,
      @vg.VectorStyle::fill_only(@vg.ExplicitColor(series.color)),
      @vg.VectorTransform::identity(),
    )
    chart_add_text(
      scene, series.legend, x + 22.0, y, options.font_size - 1.0,
      @vg.ThemeForeground, AnchorStart, @vg.VectorTransform::identity(),
    )
    y = y + 16.0
  }
  match doc.scatter {
    Some(sc) =>
      if !sc.hidden {
        let x = plot.x + 10.0
        let marker = chart_circle_path(x + 8.0, y - 3.0, 3.0)
        scene.add_shape(
          marker,
          @vg.VectorStyle::fill_only(@vg.ExplicitColor(sc.color)),
          @vg.VectorTransform::identity(),
        )
        chart_add_text(
          scene, sc.legend, x + 22.0, y, options.font_size - 1.0,
          @vg.ThemeForeground, AnchorStart, @vg.VectorTransform::identity(),
        )
      }
    None => ()
  }
}

///|
pub fn ChartDocument::build_scene(
  self : ChartDocument,
  options : ChartSceneOptions,
  measure : &@c.Measure,
) -> Result[ChartSceneResult, String] {
  if !@c.r3_is_finite(options.width) || options.width <= 20.0 ||
    !@c.r3_is_finite(options.height) || options.height <= 20.0 {
    return Err("chart scene dimensions must be finite and > 20")
  }
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(0.0, 0.0, options.width, options.height),
  )
  let plot_w = (options.width - options.margin_left - options.margin_right).max(10.0)
  let total_h = (options.height - options.margin_top - options.margin_bottom).max(10.0)
  let has_residual = options.show_residual && self.residuals is Some(_)
  let residual_gap = 26.0
  let main_h = if has_residual {
    (total_h * 0.68).max(10.0)
  } else {
    total_h
  }
  let plot : @charts.ChartViewport = {
    x: options.margin_left,
    y: options.margin_top,
    w: plot_w,
    h: main_h,
  }
  let domain = match options.domain_override {
    Some(d) => d
    None => self.resolved_domain()
  }
  let transform = match
    @charts.ChartTransform::new(
      { xmin: domain.xmin, xmax: domain.xmax, ymin: domain.ymin, ymax: domain.ymax },
      plot,
    ) {
    Err(e) => return Err("chart transform: " + e)
    Ok(t) => t
  }
  let stats : ChartSceneStats = {
    series_count: self.series.length(),
    source_segments: 0,
    drawn_segments: 0,
    drawn_points: 0,
    scatter_points: 0,
    error_bar_count: 0,
    residual_points: 0,
    tick_count: 0,
    math_label_count: 0,
    clipped_to_plot: true,
  }
  let plot_items : Array[@vg.VectorItem] = []
  chart_draw_axes_and_grid(
    scene, self, transform, plot, options, measure, plot_items, stats,
  )
  let mut source_segments = 0
  for series in self.series {
    if !series.hidden && series.state == "ok" {
      source_segments = source_segments + series.segments.length()
    }
    chart_build_curve_segments(series, transform, options, plot_items, stats)
  }
  stats.source_segments = source_segments
  chart_build_scatter(self, transform, plot, plot_items, stats)
  let clip_path = chart_rect_path(plot.x, plot.y, plot.w, plot.h)
  scene.add(
    @vg.VectorItem::Group(
      plot_items,
      @vg.VectorTransform::identity(),
      Some(@vg.VectorClip::new(clip_path, @vg.NonZero)),
    ),
  )
  let mut residual_transform : @charts.ChartTransform? = None
  if has_residual {
    let res_rect : @charts.ChartViewport = {
      x: options.margin_left,
      y: options.margin_top + main_h + residual_gap,
      w: plot_w,
      h: (total_h - main_h - residual_gap).max(8.0),
    }
    let (rt, panel_items) = chart_build_residual(
      scene, self, options, res_rect, measure, stats,
    )
    residual_transform = rt
    if panel_items.length() > 0 {
      let rclip = chart_rect_path(res_rect.x, res_rect.y, res_rect.w, res_rect.h)
      scene.add(
        @vg.VectorItem::Group(
          panel_items,
          @vg.VectorTransform::identity(),
          Some(@vg.VectorClip::new(rclip, @vg.NonZero)),
        ),
      )
    }
    chart_add_text(
      scene, "residuals", res_rect.x + 4.0, res_rect.y - 6.0,
      options.font_size - 1.0, @vg.ThemeSecondary, AnchorStart,
      @vg.VectorTransform::identity(),
    )
  }
  chart_build_legend_and_title(scene, self, plot, options, stats, measure)
  Ok({ scene, transform, residual_transform, stats })
}
