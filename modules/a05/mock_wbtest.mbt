///|
fn t_desc(width : Int32, height : Int32, format : TextureFormat) -> TextureDesc {
  match TextureDesc::new(width, height, format) {
    Ok(d) => d
    Err(_) => abort("test descriptor should be valid")
  }
}

///|
fn t_rgba(width : Int32, height : Int32) -> TextureDesc {
  t_desc(width, height, RGBA8)
}

///|
fn t_bgra(width : Int32, height : Int32) -> TextureDesc {
  t_desc(width, height, BGRA8)
}

///|
fn t_r8(width : Int32, height : Int32) -> TextureDesc {
  t_desc(width, height, R8)
}

///|
fn t_cfg(budget : Int64, slots : Int32) -> PoolConfig {
  match PoolConfig::new(budget, slots) {
    Ok(c) => c
    Err(_) => abort("test pool config should be valid")
  }
}

///|
fn t_pool(
  dev : MockDevice,
  budget : Int64,
  slots : Int32,
) -> TexturePool[MockDevice] {
  match TexturePool::new(dev, t_cfg(budget, slots)) {
    Ok(p) => p
    Err(_) => abort("test pool creation should succeed")
  }
}

///|
fn expect_id(r : Result[@c.ResourceId, TextureError]) -> @c.ResourceId {
  match r {
    Ok(v) => v
    Err(_) => abort("expected Ok(ResourceId)")
  }
}

///|
fn expect_handle(r : Result[UInt64, TextureError]) -> UInt64 {
  match r {
    Ok(v) => v
    Err(_) => abort("expected Ok(handle)")
  }
}

///|
fn expect_unit(r : Result[Unit, TextureError]) -> Unit {
  match r {
    Ok(v) => v
    Err(_) => abort("expected Ok(())")
  }
}

///|
fn expect_reset(r : Result[ResetReport, TextureError]) -> ResetReport {
  match r {
    Ok(v) => v
    Err(_) => abort("expected Ok(ResetReport)")
  }
}

///|
fn expect_invalid_handle_u64(r : Result[UInt64, TextureError]) -> Unit {
  match r {
    Err(InvalidHandle(_)) => ()
    _ => abort("expected Err(InvalidHandle)")
  }
}

///|
fn expect_invalid_handle_unit(r : Result[Unit, TextureError]) -> Unit {
  match r {
    Err(InvalidHandle(_)) => ()
    _ => abort("expected Err(InvalidHandle)")
  }
}

///|
fn expect_budget(r : Result[@c.ResourceId, TextureError]) -> Unit {
  match r {
    Err(BudgetExceeded(_, _)) => ()
    _ => abort("expected Err(BudgetExceeded)")
  }
}

///|
test "mock: pool device ref and close release resources" {
  let dev = MockDevice::new()
  assert_eq(dev.current_device_refs(), 1)
  let pool = t_pool(dev, 4096L, 4)
  assert_eq(dev.current_device_refs(), 2)
  let id = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(pool.is_valid(id), true)
  let handle = expect_handle(pool.native_handle(id))
  assert_eq(handle != 0UL, true)
  assert_eq(dev.live_texture_count(), 1)
  assert_eq(dev.refs_of_texture(handle), 1)
  let st = pool.stats()
  assert_eq(st.allocations, 1L)
  assert_eq(st.live_resources, 1)
  assert_eq(st.pinned_resources, 0)
  assert_eq(st.used_bytes, 1024L)
  assert_eq(st.peak_bytes, 1024L)
  assert_eq(st.closed, false)
  expect_unit(pool.close())
  assert_eq(pool.is_closed(), true)
  assert_eq(pool.is_valid(id), false)
  assert_eq(dev.current_device_refs(), 1)
  assert_eq(dev.live_texture_count(), 0)
  assert_eq(dev.released_texture_count(), 1)
  assert_eq(dev.bad_operation_count(), 0)
  let st2 = pool.stats()
  assert_eq(st2.closed, true)
  assert_eq(st2.live_resources, 0)
  assert_eq(st2.used_bytes, 0L)
  // Operations after close fail with PoolClosed.
  match pool.close() {
    Err(PoolClosed) => ()
    _ => fail("second close should return PoolClosed")
  }
  match pool.create(t_rgba(8, 8)) {
    Err(PoolClosed) => ()
    _ => fail("create after close should return PoolClosed")
  }
  match pool.native_handle(id) {
    Err(PoolClosed) => ()
    _ => fail("native_handle after close should return PoolClosed")
  }
  assert_eq(pool.is_valid(id), false)
  match pool.reset() {
    Err(PoolClosed) => ()
    _ => fail("reset after close should return PoolClosed")
  }
}

///|
test "mock: generation invalidates released and fabricated handles" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 8192L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(a.generation > 0, true)
  expect_unit(pool.release(a))
  assert_eq(pool.is_valid(a), false)
  assert_eq(dev.live_texture_count(), 0)
  assert_eq(pool.used_bytes(), 0L)
  expect_invalid_handle_u64(pool.pin(a))
  expect_invalid_handle_unit(pool.release(a))
  expect_invalid_handle_unit(pool.unpin(a))
  expect_invalid_handle_unit(pool.touch(a))
  expect_invalid_handle_u64(pool.native_handle(a))
  match pool.descriptor_of(a) {
    Err(InvalidHandle(_)) => ()
    _ => fail("descriptor_of stale handle should fail")
  }
  // Reusing the lowest free slot must bump the generation.
  let b = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(b.slot, a.slot)
  assert_eq(b.generation > a.generation, true)
  assert_eq(pool.is_valid(b), true)
  expect_invalid_handle_u64(pool.pin(a))
  // Wrong generation with the live slot.
  let wrong_gen : @c.ResourceId = {
    slot: b.slot,
    generation: b.generation + 1,
  }
  expect_invalid_handle_u64(pool.pin(wrong_gen))
  expect_invalid_handle_u64(pool.native_handle(wrong_gen))
  // Both slot and generation must match; cross-wiring two live handles fails.
  let c = expect_id(pool.create(t_rgba(8, 8)))
  let wrong_slot_live_gen : @c.ResourceId = {
    slot: b.slot,
    generation: c.generation,
  }
  let wrong_gen_live_slot : @c.ResourceId = {
    slot: c.slot,
    generation: b.generation,
  }
  expect_invalid_handle_u64(pool.pin(wrong_slot_live_gen))
  expect_invalid_handle_u64(pool.pin(wrong_gen_live_slot))
  let negative_slot : @c.ResourceId = { slot: -1, generation: 1, }
  let out_of_range : @c.ResourceId = { slot: 99, generation: 1, }
  expect_invalid_handle_u64(pool.pin(negative_slot))
  expect_invalid_handle_u64(pool.pin(out_of_range))
  assert_eq(pool.is_valid(negative_slot), false)
  assert_eq(pool.is_valid(out_of_range), false)
  assert_eq(pool.is_valid(wrong_slot_live_gen), false)
  // Stats were not disturbed by invalid operations.
  assert_eq(dev.bad_operation_count(), 0)
  assert_eq(pool.stats().live_resources, 2)
  // Explicit release and reuse keeps generations monotonic.
  expect_unit(pool.release(b))
  let d = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(d.slot, b.slot)
  assert_eq(d.generation > b.generation, true)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.is_valid(d), true)
  expect_unit(pool.close())
}

///|
test "mock: budget overflow rejects oversized texture without mutation" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 4096L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(pool.used_bytes(), 1024L)
  expect_budget(pool.create(t_rgba(64, 64))) // 16384 > 4096 budget
  match pool.create(t_rgba(64, 64)) {
    Err(BudgetExceeded(needed, budget)) => {
      assert_eq(needed, 16384L)
      assert_eq(budget, 4096L)
    }
    _ => fail("expected BudgetExceeded(16384, 4096)")
  }
  // A must not have been evicted by a request that can never fit.
  assert_eq(pool.is_valid(a), true)
  assert_eq(pool.stats().evictions, 0L)
  assert_eq(pool.stats().allocations, 1L)
  assert_eq(pool.used_bytes(), 1024L)
  assert_eq(dev.created_texture_count(), 1)
  assert_eq(dev.live_texture_count(), 1)
  // Invalid descriptors and configs are rejected before allocation.
  match pool.create({ width: 0, height: 16, format: RGBA8, }) {
    Err(InvalidDescriptor(_)) => ()
    _ => fail("zero width should be InvalidDescriptor")
  }
  match pool.create({ width: 16, height: -1, format: RGBA8, }) {
    Err(InvalidDescriptor(_)) => ()
    _ => fail("negative height should be InvalidDescriptor")
  }
  match TextureDesc::new(2147483647, 2147483647, RGBA8) {
    Err(InvalidDescriptor(_)) => ()
    _ => fail("overflowing texture size should be InvalidDescriptor")
  }
  match PoolConfig::new(0L, 4) {
    Err(InvalidConfiguration(_)) => ()
    _ => fail("zero budget config should fail")
  }
  match PoolConfig::new(1024L, 0) {
    Err(InvalidConfiguration(_)) => ()
    _ => fail("zero slot config should fail")
  }
  let dev_before = dev.current_device_refs()
  match TexturePool::new(dev, { budget_bytes: 0L, max_slots: 4, }) {
    Err(InvalidConfiguration(_)) => ()
    _ => fail("pool with zero budget should fail")
  }
  assert_eq(dev.current_device_refs(), dev_before)
  expect_unit(pool.close())
}

///|
test "mock: budget LRU evicts oldest unpinned resource" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 2048L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16))) // tick 1
  let b = expect_id(pool.create(t_rgba(16, 16))) // tick 2
  assert_eq(pool.used_bytes(), 2048L)
  let handle_a = expect_handle(pool.native_handle(a))
  let c = expect_id(pool.create(t_rgba(16, 16))) // evicts a
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(b), true)
  assert_eq(pool.is_valid(c), true)
  assert_eq(dev.refs_of_texture(handle_a), 0)
  assert_eq(dev.live_texture_count(), 2)
  assert_eq(pool.used_bytes(), 2048L)
  assert_eq(pool.stats().evictions, 1L)
  assert_eq(pool.stats().allocations, 3L)
  assert_eq(pool.stats().peak_bytes, 2048L)
  expect_u64_rejected(pool.pin(a))
  let d = expect_id(pool.create(t_rgba(16, 16))) // evicts b (next LRU)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.is_valid(d), true)
  assert_eq(pool.stats().evictions, 2L)
  // Touching c makes d the LRU entry even though d was allocated later.
  expect_unit(pool.touch(c))
  let e = expect_id(pool.create(t_rgba(16, 16))) // evicts d
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.is_valid(d), false)
  assert_eq(pool.is_valid(e), true)
  assert_eq(pool.stats().evictions, 3L)
  assert_eq(pool.stats().live_resources, 2)
  assert_eq(pool.used_bytes(), 2048L)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}

///|
fn expect_u64_rejected(r : Result[UInt64, TextureError]) -> Unit {
  match r {
    Err(InvalidHandle(_)) => ()
    _ => abort("expected Err(InvalidHandle)")
  }
}

///|
test "mock: in-use protection blocks eviction, release, reset and close" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 1024L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16)))
  let handle = expect_handle(pool.pin(a))
  assert_eq(handle, expect_handle(pool.native_handle(a)))
  assert_eq(dev.refs_of_texture(handle), 2) // pool ref + pin lease ref
  assert_eq(pool.stats().pinned_resources, 1)
  // Budget is full and the only resource is pinned: no eviction possible.
  expect_budget(pool.create(t_rgba(16, 16)))
  assert_eq(pool.stats().live_resources, 1)
  assert_eq(pool.stats().evictions, 0L)
  assert_eq(pool.used_bytes(), 1024L)
  // Explicit release is refused while pinned.
  match pool.release(a) {
    Err(ResourceInUse(id)) => assert_eq(id.generation, a.generation)
    _ => fail("release of pinned resource should fail")
  }
  match pool.reset() {
    Err(ResourcesInUse(n)) => assert_eq(n, 1)
    _ => fail("reset with pinned resource should fail")
  }
  match pool.close() {
    Err(ResourcesInUse(n)) => assert_eq(n, 1)
    _ => fail("close with pinned resource should fail")
  }
  assert_eq(pool.is_closed(), false)
  assert_eq(pool.is_valid(a), true)
  assert_eq(pool.stats().resets, 0L)
  // Recursive pin counts protect until all leases are released.
  let handle2 = expect_handle(pool.pin(a))
  assert_eq(handle2, handle)
  assert_eq(dev.refs_of_texture(handle), 3)
  expect_unit(pool.unpin(a))
  assert_eq(dev.refs_of_texture(handle), 2)
  match pool.release(a) {
    Err(ResourceInUse(_)) => ()
    _ => fail("still pinned after one unpin")
  }
  expect_unit(pool.unpin(a))
  assert_eq(dev.refs_of_texture(handle), 1)
  assert_eq(pool.stats().pinned_resources, 0)
  match pool.unpin(a) {
    Err(NotPinned(id)) => assert_eq(id.slot, a.slot)
    _ => fail("unpin without pin should fail with NotPinned")
  }
  expect_unit(pool.release(a))
  assert_eq(dev.refs_of_texture(handle), 0)
  assert_eq(dev.live_texture_count(), 0)
  assert_eq(pool.is_valid(a), false)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}

///|
test "mock: LRU skips pinned entries" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 2048L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16))) // tick 1 (oldest)
  let _ = expect_handle(pool.pin(a)) // tick 2, pinned
  let b = expect_id(pool.create(t_rgba(16, 16))) // tick 3
  let c = expect_id(pool.create(t_rgba(16, 16))) // needs eviction; a pinned -> b evicted
  assert_eq(pool.is_valid(a), true)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.stats().evictions, 1L)
  assert_eq(pool.stats().pinned_resources, 1)
  // Unpinning a makes it evictable again and it is still the LRU entry.
  expect_unit(pool.unpin(a))
  let d = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.is_valid(d), true)
  assert_eq(pool.stats().evictions, 2L)
  assert_eq(pool.stats().live_resources, 2)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}

///|
test "mock: get_or_create cache hits, descriptor matching and LRU touch" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 2048L, 4)
  let x = t_rgba(16, 16) // 1024 bytes
  let y = t_bgra(16, 16) // 1024 bytes, different format
  let big_r8 = t_r8(16, 32) // 512 bytes
  let idx = expect_id(pool.get_or_create(x))
  assert_eq(pool.stats().misses, 1L)
  assert_eq(pool.stats().hits, 0L)
  let idy = expect_id(pool.get_or_create(y))
  assert_eq(pool.stats().misses, 2L)
  assert_eq(pool.used_bytes(), 2048L)
  let idx2 = expect_id(pool.get_or_create(x))
  assert_eq(idx2.slot, idx.slot)
  assert_eq(idx2.generation, idx.generation)
  assert_eq(pool.stats().hits, 1L)
  assert_eq(dev.created_texture_count(), 2)
  // idx was touched, so adding the 512-byte r8 evicts idy instead.
  let idw = expect_id(pool.create(big_r8))
  assert_eq(pool.is_valid(idx), true)
  assert_eq(pool.is_valid(idy), false)
  assert_eq(pool.is_valid(idw), true)
  assert_eq(pool.stats().evictions, 1L)
  assert_eq(pool.used_bytes(), 1536L)
  // Format is part of the cache key: same dimensions, different format.
  let idy2 = expect_id(pool.get_or_create(y))
  assert_eq(pool.stats().misses, 3L)
  assert_eq(pool.is_valid(idy), false)
  assert_eq(idy2.slot, idy.slot)
  assert_eq(idy2.generation > idy.generation, true)
  // y allocation forced eviction of idx because idx was the LRU after touch of y.
  assert_eq(pool.is_valid(idy2), true)
  assert_eq(pool.is_valid(idx), false)
  assert_eq(pool.used_bytes() <= 2048L, true)
  // Backends received the matching format tags.
  let hy = expect_handle(pool.native_handle(idy2))
  assert_eq(dev.texture_format_tag(hy), 1)
  let hw = expect_handle(pool.native_handle(idw))
  assert_eq(dev.texture_format_tag(hw), 2)
  let idxx = expect_id(pool.get_or_create(x))
  assert_eq(pool.stats().misses, 4L)
  let hx = expect_handle(pool.native_handle(idxx))
  assert_eq(dev.texture_format_tag(hx), 0)
  assert_eq(pool.is_valid(idw), false)
  assert_eq(pool.is_valid(idy2), true)
  let dx = match pool.descriptor_of(idxx) {
    Ok(d) => d
    Err(_) => fail("descriptor_of valid cache id failed")
  }
  assert_eq(dx.width, 16)
  assert_eq(dx.height, 16)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}

///|
test "mock: slot limit and generation reuse" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 1000000L, 2)
  let a = expect_id(pool.create(t_rgba(8, 8)))
  let b = expect_id(pool.create(t_rgba(8, 8)))
  assert_eq(a.slot != b.slot, true)
  let c = expect_id(pool.create(t_rgba(8, 8))) // no free slot -> evict LRU a
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(b), true)
  assert_eq(pool.is_valid(c), true)
  assert_eq(c.slot, a.slot)
  assert_eq(c.generation > a.generation, true)
  assert_eq(pool.stats().evictions, 1L)
  // Pin both live slots; a third allocation cannot evict anything.
  let _ = expect_handle(pool.pin(b))
  let _ = expect_handle(pool.pin(c))
  match pool.create(t_rgba(8, 8)) {
    Err(SlotLimitExceeded(n)) => assert_eq(n, 2)
    _ => fail("all slots pinned should return SlotLimitExceeded")
  }
  assert_eq(pool.stats().live_resources, 2)
  assert_eq(pool.stats().evictions, 1L)
  expect_unit(pool.unpin(b))
  expect_unit(pool.release(b))
  let d = expect_id(pool.create(t_rgba(8, 8)))
  assert_eq(d.slot, b.slot)
  assert_eq(d.generation > b.generation, true)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.is_valid(d), true)
  expect_unit(pool.unpin(c))
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}

///|
test "mock: device reset invalidates handles and releases all textures" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 4096L, 4)
  let a = expect_id(pool.create(t_rgba(16, 16))) // 1024
  let b = expect_id(pool.create(t_r8(32, 8))) // 256
  let ha = expect_handle(pool.native_handle(a))
  let hb = expect_handle(pool.native_handle(b))
  assert_eq(pool.used_bytes(), 1280L)
  assert_eq(dev.live_texture_count(), 2)
  let _ = expect_handle(pool.pin(a))
  let _ = expect_handle(pool.pin(b))
  match pool.reset() {
    Err(ResourcesInUse(n)) => assert_eq(n, 2)
    _ => fail("reset with two pinned resources must fail")
  }
  expect_unit(pool.unpin(b))
  match pool.reset() {
    Err(ResourcesInUse(n)) => assert_eq(n, 1)
    _ => fail("reset with one pinned resource must fail")
  }
  assert_eq(pool.is_valid(a), true)
  assert_eq(pool.is_valid(b), true)
  assert_eq(pool.used_bytes(), 1280L)
  assert_eq(dev.refs_of_texture(ha), 2)
  assert_eq(dev.refs_of_texture(hb), 1)
  expect_unit(pool.unpin(a))
  assert_eq(dev.refs_of_texture(ha), 1)
  assert_eq(dev.refs_of_texture(hb), 1)
  let report = expect_reset(pool.reset())
  assert_eq(report.released_resources, 2)
  assert_eq(report.released_bytes, 1280L)
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.used_bytes(), 0L)
  assert_eq(pool.live_count(), 0)
  assert_eq(dev.live_texture_count(), 0)
  assert_eq(dev.refs_of_texture(ha), 0)
  assert_eq(dev.refs_of_texture(hb), 0)
  assert_eq(dev.released_texture_count(), 2)
  assert_eq(pool.stats().resets, 1L)
  assert_eq(pool.stats().peak_bytes, 1280L)
  // Pool remains usable on the same device after reset.
  let c = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(c.slot, a.slot)
  assert_eq(c.generation > a.generation, true)
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(c), true)
  assert_eq(pool.used_bytes(), 1024L)
  assert_eq(dev.live_texture_count(), 1)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
  assert_eq(dev.live_texture_count(), 0)
  assert_eq(dev.current_device_refs(), 1)
}

///|
test "mock: rebind device addrefs new and releases old device" {
  let dev1 = MockDevice::new()
  let dev2 = MockDevice::new()
  let dev3 = MockDevice::new()
  let pool = t_pool(dev1, 4096L, 4)
  assert_eq(dev1.current_device_refs(), 2)
  let a = expect_id(pool.create(t_rgba(16, 16)))
  let ha = expect_handle(pool.native_handle(a))
  assert_eq(dev1.live_texture_count(), 1)
  let report = expect_reset(pool.rebind_device(dev2))
  assert_eq(report.released_resources, 1)
  assert_eq(report.released_bytes, 1024L)
  assert_eq(pool.is_valid(a), false)
  assert_eq(dev1.live_texture_count(), 0)
  assert_eq(dev1.refs_of_texture(ha), 0)
  assert_eq(dev1.current_device_refs(), 1)
  assert_eq(dev2.current_device_refs(), 2)
  assert_eq(pool.stats().rebinds, 1L)
  let b = expect_id(pool.create(t_rgba(16, 16)))
  let hb = expect_handle(pool.native_handle(b))
  assert_eq(dev1.created_texture_count(), 1)
  assert_eq(dev2.created_texture_count(), 1)
  assert_eq(dev2.live_texture_count(), 1)
  assert_eq(pool.is_valid(b), true)
  // Rebind is refused while anything is pinned and must not AddRef new device.
  let _ = expect_handle(pool.pin(b))
  match pool.rebind_device(dev3) {
    Err(ResourcesInUse(n)) => assert_eq(n, 1)
    _ => fail("rebind with pinned resource should fail")
  }
  assert_eq(dev3.current_device_refs(), 1)
  assert_eq(dev2.current_device_refs(), 2)
  assert_eq(pool.is_valid(b), true)
  expect_unit(pool.unpin(b))
  let report2 = expect_reset(pool.rebind_device(dev3))
  assert_eq(report2.released_resources, 1)
  assert_eq(dev2.current_device_refs(), 1)
  assert_eq(dev3.current_device_refs(), 2)
  assert_eq(dev2.refs_of_texture(hb), 0)
  assert_eq(pool.is_valid(b), false)
  assert_eq(pool.stats().rebinds, 2L)
  expect_unit(pool.close())
  assert_eq(dev3.current_device_refs(), 1)
  assert_eq(dev1.bad_operation_count(), 0)
  assert_eq(dev2.bad_operation_count(), 0)
  assert_eq(dev3.bad_operation_count(), 0)
}

///|
test "mock: device create failure does not evict or mutate" {
  let dev = MockDevice::new()
  let pool = t_pool(dev, 1024L, 1)
  let a = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(pool.used_bytes(), 1024L)
  dev.inject_create_failure()
  match pool.create(t_rgba(16, 16)) {
    Err(DeviceError(err)) => {
      assert_eq(err.stage, "mock.create_texture")
      assert_eq(err.hresult, -2147467259)
    }
    _ => fail("injected failure should return DeviceError")
  }
  // The LRU eviction planned for the failed allocation must not be applied.
  assert_eq(pool.is_valid(a), true)
  assert_eq(pool.used_bytes(), 1024L)
  assert_eq(pool.stats().live_resources, 1)
  assert_eq(pool.stats().allocations, 1L)
  assert_eq(pool.stats().evictions, 0L)
  assert_eq(dev.live_texture_count(), 1)
  assert_eq(dev.created_texture_count(), 1)
  let b = expect_id(pool.create(t_rgba(16, 16)))
  assert_eq(pool.is_valid(a), false)
  assert_eq(pool.is_valid(b), true)
  assert_eq(pool.stats().allocations, 2L)
  assert_eq(pool.stats().evictions, 1L)
  assert_eq(dev.bad_operation_count(), 0)
  expect_unit(pool.close())
}
