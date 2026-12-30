// C01 basic controls: Button, Label, Checkbox and Slider state machines.
// Input is mapped to state transitions, actions and drawing instructions.
// No R3 same-round package is imported.

///|
#derive(Eq, Debug)
pub(all) enum ControlKind {
  Button
  Label
  Checkbox
  Slider
}

///|
#derive(Eq, Debug)
pub(all) enum ControlEvent {
  PointerDown(Double, Double)
  PointerMove(Double, Double)
  PointerUp(Double, Double)
  PointerCancel
  KeyDown(Int32)
  Hover(Bool)
  Focus(Bool)
  Blur
}

///|
#derive(Eq, Debug)
pub(all) enum ControlAction {
  None
  Activate(Int32)
  Toggle(Bool)
  ValueChanged(Double)
}

///|
pub(all) struct ControlProps {
  id : Int32
  kind : ControlKind
  label : String
  bounds : @c.Rect
  min : Double
  max : Double
  step : Double
  value : Double
  checked : Bool
  disabled : Bool
}

///|
pub(all) struct ControlStyle {
  theme : @c.ThemeSnapshot
  measure : &@c.Measure
}

///|
pub(all) struct ControlOutput {
  action : ControlAction
  commands : Array[@c.DrawOp]
  capture_active : Bool
  capture_released : Bool
}

///|
pub struct Control {
  mut props : ControlProps
  style : ControlStyle
  mut hovered : Bool
  mut focused : Bool
  mut pressed : Bool
  mut checked : Bool
  mut value : Double
  mut drag_active : Bool
  mut drag_start_value : Double
  mut drag_changed : Bool
}

///|
fn control_validate(props : ControlProps) -> Result[Unit, String] {
  if props.id <= 0 {
    return Err("control id must be positive")
  }
  if props.bounds.w < 0.0 || props.bounds.h < 0.0 {
    return Err("control bounds must be non-negative")
  }
  if props.kind is Slider {
    if !@c.r3_is_finite(props.min) || !@c.r3_is_finite(props.max) ||
      props.min >= props.max {
      return Err("slider min/max must be finite with min < max")
    }
    if !@c.r3_is_finite(props.step) || props.step <= 0.0 {
      return Err("slider step must be positive and finite")
    }
  }
  Ok(())
}

///|
pub fn Control::new(
  props : ControlProps,
  style : ControlStyle,
) -> Result[Control, String] {
  match control_validate(props) {
    Err(e) => Err(e)
    Ok(_) => {
      let initial = if props.kind is Slider {
        props.value.max(props.min).min(props.max)
      } else {
        props.value
      }
      Ok({
        props,
        style,
        hovered: false,
        focused: false,
        pressed: false,
        checked: props.checked,
        value: initial,
        drag_active: false,
        drag_start_value: initial,
        drag_changed: false,
      })
    }
  }
}

///|
pub fn Control::new_button(
  id : Int32,
  label : String,
  bounds : @c.Rect,
  style : ControlStyle,
) -> Result[Control, String] {
  Control::new({
    id,
    kind: Button,
    label,
    bounds,
    min: 0.0,
    max: 0.0,
    step: 1.0,
    value: 0.0,
    checked: false,
    disabled: false,
  }, style)
}

///|
pub fn Control::new_checkbox(
  id : Int32,
  label : String,
  bounds : @c.Rect,
  checked : Bool,
  style : ControlStyle,
) -> Result[Control, String] {
  Control::new({
    id,
    kind: Checkbox,
    label,
    bounds,
    min: 0.0,
    max: 0.0,
    step: 1.0,
    value: 0.0,
    checked,
    disabled: false,
  }, style)
}

///|
pub fn Control::new_slider(
  id : Int32,
  bounds : @c.Rect,
  min : Double,
  max : Double,
  step : Double,
  value : Double,
  style : ControlStyle,
) -> Result[Control, String] {
  Control::new({
    id,
    kind: Slider,
    label: "",
    bounds,
    min,
    max,
    step,
    value,
    checked: false,
    disabled: false,
  }, style)
}

///|
pub fn Control::id(self : Control) -> Int32 {
  self.props.id
}

///|
pub fn Control::kind(self : Control) -> ControlKind {
  self.props.kind
}

///|
pub fn Control::is_hovered(self : Control) -> Bool {
  self.hovered
}

///|
pub fn Control::is_focused(self : Control) -> Bool {
  self.focused
}

///|
pub fn Control::is_pressed(self : Control) -> Bool {
  self.pressed
}

///|
pub fn Control::is_dragging(self : Control) -> Bool {
  self.drag_active
}

///|
pub fn Control::checked(self : Control) -> Bool {
  self.checked
}

///|
pub fn Control::value(self : Control) -> Double {
  self.value
}

///|
pub fn Control::set_disabled(self : Control, disabled : Bool) -> Unit {
  self.props = { ..self.props, disabled, }
  if disabled {
    self.pressed = false
    self.drag_active = false
    self.drag_changed = false
  }
}

///|
pub fn Control::set_bounds(self : Control, bounds : @c.Rect) -> Unit {
  self.props = { ..self.props, bounds, }
}

///|
fn Control::slider_snap(self : Control, raw : Double) -> Double {
  let clamped = raw.max(self.props.min).min(self.props.max)
  let step = self.props.step
  let steps = ((clamped - self.props.min) / step).round()
  (self.props.min + steps * step).max(self.props.min).min(self.props.max)
}

///|
fn Control::slider_value_at(self : Control, x : Double) -> Double {
  let b = self.props.bounds
  if b.w <= 0.0 {
    return self.props.min
  }
  let t = ((x - b.x) / b.w).max(0.0).min(1.0)
  self.slider_snap(self.props.min + t * (self.props.max - self.props.min))
}

///|
fn Control::control_activate_event(self : Control) -> ControlAction {
  match self.props.kind {
    Button => Activate(self.props.id)
    Checkbox => {
      self.checked = !self.checked
      Toggle(self.checked)
    }
    Label => None
    Slider => None
  }
}

///|
pub fn Control::handle_event(
  self : Control,
  ev : ControlEvent,
) -> ControlOutput {
  let mut action : ControlAction = None
  let mut released = false
  if self.props.disabled {
    match ev {
      PointerDown(_, _) | PointerMove(_, _) | PointerUp(_, _) | KeyDown(_) =>
        ()
      Hover(v) => self.hovered = v
      Focus(v) =>
        if !v {
          self.focused = false
        }
      Blur =>
        {
          self.focused = false
          self.pressed = false
        }
      PointerCancel => {
        if self.drag_active {
          self.drag_active = false
          released = true
          self.value = self.drag_start_value
          self.drag_changed = false
        }
        self.pressed = false
      }
    }
    return {
      action: None,
      commands: self.draw(),
      capture_active: self.drag_active,
      capture_released: released,
    }
  }
  match ev {
    Hover(v) => self.hovered = v
    Focus(v) => self.focused = v
    Blur => {
      self.focused = false
      self.pressed = false
      if self.drag_active {
        self.drag_active = false
        released = true
        self.drag_changed = false
      }
    }
    PointerDown(x, _y) => {
      self.pressed = true
      if self.props.kind is Slider {
        self.drag_active = true
        self.drag_start_value = self.value
        self.drag_changed = false
        self.value = self.slider_value_at(x)
      }
    }
    PointerMove(x, _y) =>
      if self.drag_active && self.props.kind is Slider {
        let next = self.slider_value_at(x)
        if next != self.value {
          self.value = next
          self.drag_changed = true
        }
      }
    PointerUp(x, _y) => {
      let was_pressed = self.pressed
      self.pressed = false
      if self.props.kind is Slider {
        if self.drag_active {
          let next = self.slider_value_at(x)
          if next != self.value {
            self.value = next
            self.drag_changed = true
          }
          self.drag_active = false
          released = true
          if self.value != self.drag_start_value {
            action = ValueChanged(self.value)
          }
          self.drag_changed = false
        }
      } else if was_pressed {
        action = self.control_activate_event()
      }
    }
    PointerCancel => {
      self.pressed = false
      if self.drag_active {
        self.drag_active = false
        released = true
        self.value = self.drag_start_value
        self.drag_changed = false
      }
    }
    KeyDown(code) =>
      if self.focused && (code == 13 || code == 32) {
        match self.props.kind {
          Slider => ()
          _ => action = self.control_activate_event()
        }
      }
  }
  {
    action,
    commands: self.draw(),
    capture_active: self.drag_active,
    capture_released: released,
  }
}

///|
fn Control::control_fill_color(self : Control) -> UInt32 {
  let t = self.style.theme
  if self.props.disabled {
    return t.disabled
  }
  match self.props.kind {
    Button | Checkbox =>
      if self.pressed {
        t.primary
      } else if self.hovered {
        t.hover
      } else {
        t.surface
      }
    Slider => t.surface
    Label => t.background
  }
}

///|
pub fn Control::draw(self : Control) -> Array[@c.DrawOp] {
  let out : Array[@c.DrawOp] = []
  let b = self.props.bounds
  let t = self.style.theme
  if b.w <= 0.0 || b.h <= 0.0 {
    return out
  }
  match self.props.kind {
    Label => {
      let color = if self.props.disabled { t.disabled } else { t.text }
      out.push(@c.DrawOp::Text(self.props.label, b, t.font_size, color))
    }
    Button => {
      out.push(@c.DrawOp::Fill(b, self.control_fill_color()))
      if self.focused {
        let ring = @c.Rect::{
          x: b.x,
          y: b.y,
          w: b.w,
          h: t.border_width,
        }
        out.push(@c.DrawOp::Fill(ring, t.primary))
      }
      if b.w > 2.0 * t.padding && b.h > t.padding {
        let inner = @c.Rect::{
          x: b.x + t.padding,
          y: b.y + t.padding / 2.0,
          w: b.w - 2.0 * t.padding,
          h: b.h - t.padding,
        }
        let color = if self.props.disabled { t.disabled } else { t.on_primary }
        out.push(@c.DrawOp::Text(self.props.label, inner, t.font_size, color))
      }
    }
    Checkbox => {
      let box_size = (b.h - 2.0).max(8.0).min(b.w)
      let box = @c.Rect::{ x: b.x, y: b.y, w: box_size, h: box_size }
      out.push(@c.DrawOp::Fill(box, self.control_fill_color()))
      if self.checked {
        let inner = @c.Rect::{
          x: box.x + 3.0,
          y: box.y + 3.0,
          w: (box.w - 6.0).max(0.0),
          h: (box.h - 6.0).max(0.0),
        }
        out.push(@c.DrawOp::Fill(inner, t.primary))
      }
      let label_rect = @c.Rect::{
        x: box.x + box.w + t.gap,
        y: b.y,
        w: (b.w - box.w - t.gap).max(0.0),
        h: b.h,
      }
      let color = if self.props.disabled { t.disabled } else { t.text }
      out.push(@c.DrawOp::Text(self.props.label, label_rect, t.font_size, color))
    }
    Slider => {
      let track_h = 4.0
      let track_y = b.y + (b.h - track_h) / 2.0
      let track = @c.Rect::{ x: b.x, y: track_y, w: b.w, h: track_h }
      out.push(@c.DrawOp::Fill(track, t.border))
      let span = self.props.max - self.props.min
      let ratio = if span > 0.0 {
        ((self.value - self.props.min) / span).max(0.0).min(1.0)
      } else {
        0.0
      }
      let filled = @c.Rect::{ x: b.x, y: track_y, w: b.w * ratio, h: track_h }
      out.push(@c.DrawOp::Fill(filled, t.primary))
      let knob_w = 12.0
      let knob_x = (b.x + b.w * ratio - knob_w / 2.0).max(b.x).min(b.x + b.w - knob_w)
      let knob = @c.Rect::{ x: knob_x, y: b.y, w: knob_w, h: b.h }
      let knob_color = if self.props.disabled {
        t.disabled
      } else if self.pressed || self.hovered {
        t.primary
      } else {
        t.surface
      }
      out.push(@c.DrawOp::Fill(knob, knob_color))
    }
  }
  out
}

///|
pub fn Control::hit(self : Control, x : Double, y : Double) -> Bool {
  let b = self.props.bounds
  b.w > 0.0 && b.h > 0.0 && x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h
}
