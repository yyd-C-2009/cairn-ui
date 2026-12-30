///|
pub(all) struct Rect {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub(all) struct Constraints {
  min_w : Double
  max_w : Double
  min_h : Double
  max_h : Double
}

///|
pub(all) struct LayoutResult {
  node : NodeId
  bounds : Rect
}

///|
pub(all) struct InputEvent {
  target : NodeId
  kind : EventKind
  x : Double
  y : Double
  delta : Double
  code : Int32
  time_us : Int64
}

///|
pub(all) struct TextLayout {
  width : Double
  height : Double
  baseline : Double
  lines : Int32
}

///|
pub(all) struct FrameSnapshot {
  seq : Int64
  scale : Double
  commands : DisplayList
  damage : DamageRegion
}

///|
pub(all) struct RenderStats {
  seq : Int64
  layout_us : Int64
  paint_us : Int64
  present_us : Int64
}

///|
pub(all) struct NodeId {
  value : Int32
}

///|
pub(all) struct ResourceId {
  slot : Int32
  generation : Int32
}

///|
pub(all) struct DisplayList {
  items : Array[DrawOp]
}

///|
pub(all) struct DamageRegion {
  rects : Array[Rect]
}

///|
pub(all) enum EventKind {
  Move
  Down
  Up
  Wheel
  KeyDown
  KeyUp
  Focus
  Blur
}

///|
pub(all) enum DrawOp {
  Fill(Rect, UInt32)
  Line(Double, Double, Double, Double, Double, UInt32)
  Text(String, Rect, Double, UInt32)
  Image(ResourceId, Rect)
  PushClip(Rect)
  PopClip
  PushOffset(Double, Double)
  PopOffset
}

///|
pub(open) trait Renderer {
  fn render(Self, FrameSnapshot) -> Result[RenderStats, String]
}

///|
pub(open) trait Measure {
  fn measure(Self, String, Double, Double) -> TextLayout
}

///|
pub(open) trait Layout {
  fn layout(Self, NodeId, Constraints) -> LayoutResult
}

///|
pub(open) trait Window {
  fn poll(Self) -> InputEvent?
  fn invalidate(Self, DamageRegion) -> Unit
}
