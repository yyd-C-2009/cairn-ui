///|
pub struct PoolEntry {
  id : @c.ResourceId
  desc : TextureDesc
  bytes : Int64
  handle : UInt64
  pin_count : Int32
  last_used : Int64
}

///|
pub struct PoolSlot {
  mut generation : Int32
  mut entry : PoolEntry?
}

///|
/// Device-bound texture pool with generation-based ResourceId handles, a byte
/// budget, and least-recently-used eviction of unpinned resources.
///
/// A newly created pool AddRefs its device once; `close` or `rebind_device`
/// releases that reference. Every texture handle is released by the pool when
/// the resource is evicted, released, reset or closed. Pinned resources are
/// protected from eviction/reset/close until unpinned.
pub struct TexturePool[T] {
  mut device : T
  config : PoolConfig
  slots : Array[PoolSlot]
  mut used_bytes : Int64
  mut next_tick : Int64
  mut hits : Int64
  mut misses : Int64
  mut allocations : Int64
  mut evictions : Int64
  mut releases : Int64
  mut resets : Int64
  mut rebinds : Int64
  mut peak_bytes : Int64
  mut closed : Bool
}

///|
fn[T] pool_tick(pool : TexturePool[T]) -> Int64 {
  pool.next_tick = pool.next_tick + 1L
  pool.next_tick
}

///|
fn[T] pool_locate(
  pool : TexturePool[T],
  id : @c.ResourceId,
) -> Result[Int32, TextureError] {
  if pool.closed {
    return Err(PoolClosed)
  }
  if id.slot < 0 || id.slot >= pool.slots.length() {
    return Err(InvalidHandle(id))
  }
  let slot = pool.slots[id.slot]
  if slot.generation != id.generation {
    return Err(InvalidHandle(id))
  }
  match slot.entry {
    None => Err(InvalidHandle(id))
    Some(entry) =>
      if entry.id.slot == id.slot && entry.id.generation == id.generation {
        Ok(id.slot)
      } else {
        Err(InvalidHandle(id))
      }
  }
}

///|
fn int_list_contains(list : Array[Int32], value : Int32) -> Bool {
  let mut found = false
  for i in 0..<list.length() {
    if list[i] == value {
      found = true
    }
  }
  found
}

///|
fn[T] pool_find_lru_unpinned(
  pool : TexturePool[T],
  skip : Array[Int32],
) -> Int32? {
  let mut best : Int32 = -1
  let mut best_tick : Int64 = 0L
  for i in 0..<pool.slots.length() {
    if !int_list_contains(skip, i) {
      match pool.slots[i].entry {
        Some(entry) =>
          if entry.pin_count == 0 && (best < 0 || entry.last_used < best_tick) {
            best = i
            best_tick = entry.last_used
          }
        None => ()
      }
    }
  }
  if best < 0 {
    None
  } else {
    Some(best)
  }
}

///|
fn[T : TextureDevice] pool_create_resource(
  pool : TexturePool[T],
  desc : TextureDesc,
  bytes : Int64,
) -> Result[@c.ResourceId, TextureError] {
  if pool.closed {
    return Err(PoolClosed)
  }
  if bytes > pool.config.budget_bytes {
    return Err(BudgetExceeded(bytes, pool.config.budget_bytes))
  }
  let mut free_slot : Int32 = -1
  let mut exhausted_slot : Int32 = -1
  for i in 0..<pool.slots.length() {
    match pool.slots[i].entry {
      None =>
        if pool.slots[i].generation < 2147483647 {
          if free_slot < 0 {
            free_slot = i
          }
        } else if exhausted_slot < 0 {
          exhausted_slot = i
        }
      Some(_) => ()
    }
  }
  let victims : Array[Int32] = []
  let mut sim_used = pool.used_bytes
  let mut target_slot = free_slot
  if target_slot < 0 {
    match pool_find_lru_unpinned(pool, victims) {
      Some(idx) => {
        victims.push(idx)
        target_slot = idx
        match pool.slots[idx].entry {
          Some(entry) => sim_used = sim_used - entry.bytes
          None => ()
        }
      }
      None =>
        if exhausted_slot >= 0 {
          return Err(GenerationExhausted(exhausted_slot))
        } else {
          return Err(SlotLimitExceeded(pool.slots.length()))
        }
    }
  }
  while sim_used + bytes > pool.config.budget_bytes {
    match pool_find_lru_unpinned(pool, victims) {
      Some(idx) => {
        victims.push(idx)
        match pool.slots[idx].entry {
          Some(entry) => sim_used = sim_used - entry.bytes
          None => ()
        }
      }
      None =>
        return Err(BudgetExceeded(sim_used + bytes, pool.config.budget_bytes))
    }
  }
  let mut target_is_victim = false
  for v in victims {
    if v == target_slot {
      target_is_victim = true
    }
  }
  let base_gen = pool.slots[target_slot].generation
  let gen_after_invalidate = if target_is_victim {
    if base_gen < 2147483647 {
      base_gen + 1
    } else {
      base_gen
    }
  } else {
    base_gen
  }
  if gen_after_invalidate >= 2147483647 {
    return Err(GenerationExhausted(target_slot))
  }
  let new_generation = gen_after_invalidate + 1
  match pool.device.create_texture(desc) {
    Err(err) => Err(DeviceError(err))
    Ok(handle) => {
      for v in victims {
        match pool.slots[v].entry {
          Some(entry) => {
            let _ = pool.device.texture_release(entry.handle)
            pool.used_bytes = pool.used_bytes - entry.bytes
            pool.evictions = pool.evictions + 1
          }
          None => ()
        }
        pool.slots[v].entry = None
        let g = pool.slots[v].generation
        if g < 2147483647 {
          pool.slots[v].generation = g + 1
        }
      }
      pool.slots[target_slot].generation = new_generation
      let id : @c.ResourceId = {
        slot: target_slot,
        generation: new_generation,
      }
      let tick = pool_tick(pool)
      let entry : PoolEntry = {
        id,
        desc,
        bytes,
        handle,
        pin_count: 0,
        last_used: tick,
      }
      pool.slots[target_slot].entry = Some(entry)
      pool.used_bytes = pool.used_bytes + bytes
      if pool.used_bytes > pool.peak_bytes {
        pool.peak_bytes = pool.used_bytes
      }
      pool.allocations = pool.allocations + 1
      Ok(id)
    }
  }
}

///|
fn[T : TextureDevice] pool_release_all(pool : TexturePool[T]) -> ResetReport {
  let mut count = 0
  let mut bytes = 0L
  for i in 0..<pool.slots.length() {
    match pool.slots[i].entry {
      Some(entry) => {
        let _ = pool.device.texture_release(entry.handle)
        count = count + 1
        bytes = bytes + entry.bytes
      }
      None => ()
    }
    pool.slots[i].entry = None
    let g = pool.slots[i].generation
    if g < 2147483647 {
      pool.slots[i].generation = g + 1
    }
  }
  pool.used_bytes = 0L
  { released_resources: count, released_bytes: bytes, }
}

///|
fn[T] pool_count_pinned(pool : TexturePool[T]) -> Int32 {
  let mut count = 0
  for i in 0..<pool.slots.length() {
    match pool.slots[i].entry {
      Some(entry) => if entry.pin_count > 0 { count = count + 1 }
      None => ()
    }
  }
  count
}

///|
pub fn[T : TextureDevice] TexturePool::new(
  device : T,
  config : PoolConfig,
) -> Result[TexturePool[T], TextureError] {
  if config.budget_bytes <= 0 {
    return Err(InvalidConfiguration("budget_bytes must be positive"))
  }
  if config.max_slots <= 0 {
    return Err(InvalidConfiguration("max_slots must be positive"))
  }
  let refs = device.device_add_ref()
  if refs <= 0 {
    return Err(
      DeviceError({
        hresult: -2147467259,
        stage: "TexturePool::new",
        message: "device_add_ref failed",
      }),
    )
  }
  let slots : Array[PoolSlot] = []
  for _ in 0..<config.max_slots {
    slots.push({ generation: 0, entry: None, })
  }
  let pool : TexturePool[T] = {
    device,
    config,
    slots,
    used_bytes: 0L,
    next_tick: 0L,
    hits: 0L,
    misses: 0L,
    allocations: 0L,
    evictions: 0L,
    releases: 0L,
    resets: 0L,
    rebinds: 0L,
    peak_bytes: 0L,
    closed: false,
  }
  Ok(pool)
}

///|
pub fn[T : TextureDevice] TexturePool::create(
  self : TexturePool[T],
  desc : TextureDesc,
) -> Result[@c.ResourceId, TextureError] {
  if self.closed {
    return Err(PoolClosed)
  }
  match desc.byte_size() {
    Err(e) => Err(e)
    Ok(bytes) => pool_create_resource(self, desc, bytes)
  }
}

///|
pub fn[T : TextureDevice] TexturePool::get_or_create(
  self : TexturePool[T],
  desc : TextureDesc,
) -> Result[@c.ResourceId, TextureError] {
  if self.closed {
    return Err(PoolClosed)
  }
  let bytes = match desc.byte_size() {
    Err(e) => return Err(e)
    Ok(b) => b
  }
  let mut best_idx : Int32 = -1
  let mut best_tick : Int64 = 0L
  for i in 0..<self.slots.length() {
    match self.slots[i].entry {
      Some(entry) =>
        if texture_desc_eq(entry.desc, desc) &&
          (best_idx < 0 || entry.last_used > best_tick) {
          best_idx = i
          best_tick = entry.last_used
        }
      None => ()
    }
  }
  if best_idx >= 0 {
    match self.slots[best_idx].entry {
      Some(entry) => {
        let tick = pool_tick(self)
        self.slots[best_idx].entry = Some({
          id: entry.id,
          desc: entry.desc,
          bytes: entry.bytes,
          handle: entry.handle,
          pin_count: entry.pin_count,
          last_used: tick,
        })
        self.hits = self.hits + 1
        return Ok(entry.id)
      }
      None => ()
    }
  }
  self.misses = self.misses + 1
  pool_create_resource(self, desc, bytes)
}

///|
pub fn[T : TextureDevice] TexturePool::pin(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[UInt64, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) => {
      let _ = self.device.texture_add_ref(entry.handle)
      let tick = pool_tick(self)
      self.slots[idx].entry = Some({
        id: entry.id,
        desc: entry.desc,
        bytes: entry.bytes,
        handle: entry.handle,
        pin_count: entry.pin_count + 1,
        last_used: tick,
      })
      Ok(entry.handle)
    }
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T : TextureDevice] TexturePool::unpin(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[Unit, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) =>
      if entry.pin_count <= 0 {
        Err(NotPinned(id))
      } else {
        let _ = self.device.texture_release(entry.handle)
        self.slots[idx].entry = Some({
          id: entry.id,
          desc: entry.desc,
          bytes: entry.bytes,
          handle: entry.handle,
          pin_count: entry.pin_count - 1,
          last_used: entry.last_used,
        })
        Ok(())
      }
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T : TextureDevice] TexturePool::release(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[Unit, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) =>
      if entry.pin_count > 0 {
        Err(ResourceInUse(id))
      } else {
        let _ = self.device.texture_release(entry.handle)
        self.used_bytes = self.used_bytes - entry.bytes
        self.slots[idx].entry = None
        let g = self.slots[idx].generation
        if g < 2147483647 {
          self.slots[idx].generation = g + 1
        }
        self.releases = self.releases + 1
        Ok(())
      }
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T] TexturePool::touch(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[Unit, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) => {
      let tick = pool_tick(self)
      self.slots[idx].entry = Some({
        id: entry.id,
        desc: entry.desc,
        bytes: entry.bytes,
        handle: entry.handle,
        pin_count: entry.pin_count,
        last_used: tick,
      })
      Ok(())
    }
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T] TexturePool::native_handle(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[UInt64, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) => Ok(entry.handle)
    None => Err(InvalidHandle(id))
  }
}

///|
/// Upload CPU pixel bytes into a live pooled texture. The byte length must
/// match the resource descriptor; stale or wrong-generation ResourceIds are
/// rejected without touching the backend.
pub fn[T : TextureDevice] TexturePool::upload(
  self : TexturePool[T],
  id : @c.ResourceId,
  data : Bytes,
) -> Result[Unit, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) =>
      match entry.desc.byte_size() {
        Err(e) => Err(e)
        Ok(expected) =>
          if data.length().to_int64() != expected {
            Err(InvalidDescriptor("upload byte length does not match texture"))
          } else {
            match self.device.update_texture(entry.handle, entry.desc, data) {
              Err(err) => Err(DeviceError(err))
              Ok(_) => {
                let tick = pool_tick(self)
                self.slots[idx].entry = Some({
                  id: entry.id,
                  desc: entry.desc,
                  bytes: entry.bytes,
                  handle: entry.handle,
                  pin_count: entry.pin_count,
                  last_used: tick,
                })
                Ok(())
              }
            }
          }
      }
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T] TexturePool::descriptor_of(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Result[TextureDesc, TextureError] {
  let idx = match pool_locate(self, id) {
    Ok(i) => i
    Err(e) => return Err(e)
  }
  match self.slots[idx].entry {
    Some(entry) => Ok(entry.desc)
    None => Err(InvalidHandle(id))
  }
}

///|
pub fn[T] TexturePool::is_valid(
  self : TexturePool[T],
  id : @c.ResourceId,
) -> Bool {
  if self.closed {
    return false
  }
  if id.slot < 0 || id.slot >= self.slots.length() {
    return false
  }
  let slot = self.slots[id.slot]
  if slot.generation != id.generation {
    return false
  }
  match slot.entry {
    Some(entry) =>
      entry.id.slot == id.slot && entry.id.generation == id.generation
    None => false
  }
}

///|
pub fn[T : TextureDevice] TexturePool::reset(
  self : TexturePool[T],
) -> Result[ResetReport, TextureError] {
  if self.closed {
    return Err(PoolClosed)
  }
  let pinned = pool_count_pinned(self)
  if pinned > 0 {
    return Err(ResourcesInUse(pinned))
  }
  let report = pool_release_all(self)
  self.resets = self.resets + 1
  Ok(report)
}

///|
pub fn[T : TextureDevice] TexturePool::rebind_device(
  self : TexturePool[T],
  device : T,
) -> Result[ResetReport, TextureError] {
  if self.closed {
    return Err(PoolClosed)
  }
  let pinned = pool_count_pinned(self)
  if pinned > 0 {
    return Err(ResourcesInUse(pinned))
  }
  let refs = device.device_add_ref()
  if refs <= 0 {
    return Err(
      DeviceError({
        hresult: -2147467259,
        stage: "TexturePool::rebind_device",
        message: "device_add_ref failed",
      }),
    )
  }
  let report = pool_release_all(self)
  let _ = self.device.device_release()
  self.device = device
  self.rebinds = self.rebinds + 1
  Ok(report)
}

///|
pub fn[T : TextureDevice] TexturePool::close(
  self : TexturePool[T],
) -> Result[Unit, TextureError] {
  if self.closed {
    return Err(PoolClosed)
  }
  let pinned = pool_count_pinned(self)
  if pinned > 0 {
    return Err(ResourcesInUse(pinned))
  }
  let _ = pool_release_all(self)
  self.closed = true
  let _ = self.device.device_release()
  Ok(())
}

///|
pub fn[T] TexturePool::stats(self : TexturePool[T]) -> PoolStats {
  let mut live = 0
  let mut pinned = 0
  for i in 0..<self.slots.length() {
    match self.slots[i].entry {
      Some(entry) => {
        live = live + 1
        if entry.pin_count > 0 {
          pinned = pinned + 1
        }
      }
      None => ()
    }
  }
  {
    budget_bytes: self.config.budget_bytes,
    max_slots: self.config.max_slots,
    used_bytes: self.used_bytes,
    peak_bytes: self.peak_bytes,
    live_resources: live,
    pinned_resources: pinned,
    hits: self.hits,
    misses: self.misses,
    allocations: self.allocations,
    evictions: self.evictions,
    releases: self.releases,
    resets: self.resets,
    rebinds: self.rebinds,
    closed: self.closed,
  }
}

///|
pub fn[T] TexturePool::is_closed(self : TexturePool[T]) -> Bool {
  self.closed
}

///|
pub fn[T] TexturePool::budget_bytes(self : TexturePool[T]) -> Int64 {
  self.config.budget_bytes
}

///|
pub fn[T] TexturePool::used_bytes(self : TexturePool[T]) -> Int64 {
  self.used_bytes
}

///|
pub fn[T] TexturePool::live_count(self : TexturePool[T]) -> Int32 {
  self.stats().live_resources
}
