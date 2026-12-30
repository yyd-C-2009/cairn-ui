///|
/// Small deterministic PRNG (LCG with 31-bit state) used to generate fixed-seed
/// test data without depending on system randomness.
pub struct Prng {
  mut state : Int64
}

///|
/// Creates a deterministic PRNG for the given seed. Seed 0 is remapped to 1 so
/// the sequence is not stuck.
pub fn Prng::new(seed : Int64) -> Prng {
  let mut s = seed & 0x7fffffffL
  if s == 0L {
    s = 1L
  }
  { state: s, }
}

///|
/// Raw next 31-bit positive integer state value (no overflow for this LCG).
fn Prng::next_raw(self : Prng) -> Int64 {
  self.state = (self.state * 1103515245L + 12345L) & 0x7fffffffL
  self.state
}

///|
/// Uniform double in [0, 1).
pub fn Prng::next_double(self : Prng) -> Double {
  self.next_raw().to_double() / 2147483648.0
}

///|
/// Uniform double in [lo, hi). Returns lo when hi <= lo.
pub fn Prng::next_double_range(self : Prng, lo : Double, hi : Double) -> Double {
  if hi <= lo {
    lo
  } else {
    lo + (hi - lo) * self.next_double()
  }
}

///|
/// Uniform integer in [lo, hi). Returns lo when hi <= lo.
pub fn Prng::next_int_range(self : Prng, lo : Int32, hi : Int32) -> Int32 {
  if hi <= lo {
    lo
  } else {
    let span = hi - lo
    lo + (self.next_raw() % span.to_int64()).to_int()
  }
}
