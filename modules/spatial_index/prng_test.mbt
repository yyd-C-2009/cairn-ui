///|
test "prng fixed seed deterministic" {
  let a = @spatial_index.Prng::new(12345L)
  let b = @spatial_index.Prng::new(12345L)
  let c = @spatial_index.Prng::new(12346L)
  let mut different = false
  for _ in 0..<128 {
    let x = a.next_double()
    let y = b.next_double()
    let z = c.next_double()
    if x != y {
      fail("same seed must produce same sequence")
    }
    if x != z {
      different = true
    }
    if x < 0.0 || x >= 1.0 {
      fail("next_double out of [0,1)")
    }
  }
  if !different {
    fail("different seeds should differ")
  }
  for _ in 0..<200 {
    let v = a.next_int_range(-5, 7)
    if v < -5 || v >= 7 {
      fail("next_int_range out of bounds")
    }
    let d = a.next_double_range(-3.5, 2.5)
    if d < -3.5 || d >= 2.5 {
      fail("next_double_range out of bounds")
    }
  }
  // Degenerate ranges return the low bound.
  if a.next_int_range(4, 4) != 4 || a.next_int_range(5, 2) != 5 {
    fail("empty integer range should return lo")
  }
  if a.next_double_range(1.0, 1.0) != 1.0 {
    fail("empty double range should return lo")
  }
  // Seed 0 is remapped and still produces a valid sequence.
  let z0 = @spatial_index.Prng::new(0L)
  let z1 = @spatial_index.Prng::new(0L)
  for _ in 0..<16 {
    let x = z0.next_double()
    if x != z1.next_double() {
      fail("zero seed must still be deterministic")
    }
    if x < 0.0 || x >= 1.0 {
      fail("zero seed out of range")
    }
  }
}
