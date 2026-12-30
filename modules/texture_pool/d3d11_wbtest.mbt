///|
fn real_d3d11_device() -> D3D11Device? {
  match D3D11Device::create_hardware() {
    Ok(d) => {
      println("[texture_pool][d3d11] created HARDWARE device")
      Some(d)
    }
    Err(herr) => {
      println(
        "[texture_pool][d3d11] HARDWARE unavailable: stage=" +
        herr.stage +
        " hresult=" +
        herr.hresult.to_string(),
      )
      match D3D11Device::create_warp() {
        Ok(d) => {
          println("[texture_pool][d3d11] created WARP device")
          Some(d)
        }
        Err(werr) => {
          println(
            "[texture_pool][d3d11] WARP unavailable: stage=" +
            werr.stage +
            " hresult=" +
            werr.hresult.to_string(),
          )
          println("[texture_pool][d3d11] SKIP real device tests on this machine")
          None
        }
      }
    }
  }
}

///|
fn real_pool(
  dev : D3D11Device,
  budget : Int64,
  slots : Int32,
) -> TexturePool[D3D11Device] {
  let cfg = t_cfg(budget, slots)
  match TexturePool::new(dev, cfg) {
    Ok(p) => p
    Err(err) => {
      match err {
        DeviceError(e) =>
          println(
            "[texture_pool][d3d11] pool creation failed: " +
            e.stage +
            " hr=" +
            e.hresult.to_string(),
          )
        _ => println("[texture_pool][d3d11] pool creation failed with non-device error")
      }
      abort("real device pool creation should succeed")
    }
  }
}

///|
fn real_kind_name(dev : D3D11Device) -> String {
  match dev.kind() {
    Hardware => "HARDWARE"
    Warp => "WARP"
    Borrowed => "BORROWED"
  }
}

///|
test "d3d11: from_borrowed rejects null handle" {
  match D3D11Device::from_borrowed(0UL) {
    Err(err) => {
      assert_eq(err.stage, "D3D11Device::from_borrowed")
      assert_eq(err.hresult, -2147024809)
    }
    Ok(_) => fail("null borrowed device must fail")
  }
}

///|
test "d3d11: real device lifecycle, borrowed AddRef, in-use protection and reset" {
  match real_d3d11_device() {
    None => ()
    Some(dev) => {
      println("[texture_pool][d3d11] test device kind=" + real_kind_name(dev))
      let removed = dev.device_removed_reason()
      assert_eq(removed, 0)
      let base_refs = dev.com_ref_count()
      let live_base = d3d11_live_texture_count()
      println(
        "[texture_pool][d3d11] base device refcount=" +
        base_refs.to_string() +
        " live textures=" +
        live_base.to_string(),
      )
      assert_eq(base_refs > 0, true)
      // Borrowed handle rule: from_borrowed AddRefs immediately and the
      // wrapper releases exactly that reference when release_owned is called.
      let raw = dev.raw_handle()
      let borrowed = match D3D11Device::from_borrowed(raw) {
        Ok(b) => b
        Err(err) =>
          abort(
            "from_borrowed should AddRef a valid device: " +
            err.stage +
            " hr=" +
            err.hresult.to_string(),
          )
      }
      assert_eq(dev.com_ref_count(), base_refs + 1)
      assert_eq(borrowed.kind() is Borrowed, true)
      let after_borrowed = borrowed.release_owned()
      assert_eq(after_borrowed, base_refs)
      assert_eq(dev.com_ref_count(), base_refs)
      // New pool AddRefs the device once.
      let pool = real_pool(dev, 4096L, 4)
      assert_eq(dev.com_ref_count(), base_refs + 1)
      let a = expect_id(pool.create(t_rgba(16, 16))) // 1024
      let b = expect_id(pool.create(t_r8(32, 8))) // 256
      let c = expect_id(pool.create(t_bgra(8, 8))) // 256
      assert_eq(pool.used_bytes(), 1536L)
      assert_eq(d3d11_live_texture_count(), live_base + 3)
      let ha = expect_handle(pool.native_handle(a))
      let hb = expect_handle(pool.native_handle(b))
      let hc = expect_handle(pool.native_handle(c))
      assert_eq(ha != 0UL, true)
      assert_eq(hb != 0UL, true)
      assert_eq(hc != 0UL, true)
      assert_eq(cairn_texture_texture_refcount(ha), 1)
      assert_eq(cairn_texture_texture_refcount(hb), 1)
      assert_eq(cairn_texture_texture_refcount(hc), 1)
      // Pin holds a lease reference and blocks release/reset/close.
      let pinned_handle = expect_handle(pool.pin(a))
      assert_eq(pinned_handle, ha)
      assert_eq(cairn_texture_texture_refcount(ha), 2)
      assert_eq(pool.stats().pinned_resources, 1)
      match pool.release(a) {
        Err(ResourceInUse(_)) => ()
        _ => fail("release of pinned real texture should fail")
      }
      match pool.reset() {
        Err(ResourcesInUse(n)) => assert_eq(n, 1)
        _ => fail("reset with pinned real texture should fail")
      }
      match pool.close() {
        Err(ResourcesInUse(n)) => assert_eq(n, 1)
        _ => fail("close with pinned real texture should fail")
      }
      assert_eq(cairn_texture_texture_refcount(ha), 2)
      // Oversized request rejected without changing live real textures.
      expect_budget(pool.create(t_rgba(64, 64))) // 16384 > 4096
      assert_eq(pool.is_valid(a), true)
      assert_eq(pool.used_bytes(), 1536L)
      // Unpin then explicit release drops the real texture refcount to zero.
      expect_unit(pool.unpin(a))
      assert_eq(cairn_texture_texture_refcount(ha), 1)
      expect_unit(pool.release(a))
      assert_eq(pool.is_valid(a), false)
      assert_eq(d3d11_live_texture_count(), live_base + 2)
      assert_eq(pool.used_bytes(), 512L)
      // Device reset releases all remaining real textures and invalidates IDs.
      let report = expect_reset(pool.reset())
      assert_eq(report.released_resources, 2)
      assert_eq(report.released_bytes, 512L)
      assert_eq(d3d11_live_texture_count(), live_base)
      assert_eq(pool.is_valid(b), false)
      assert_eq(pool.is_valid(c), false)
      assert_eq(pool.used_bytes(), 0L)
      // Pool is reusable on the same real device after reset.
      let d = expect_id(pool.create(t_rgba(8, 8)))
      assert_eq(d.slot, a.slot)
      assert_eq(d.generation > a.generation, true)
      let hd = expect_handle(pool.native_handle(d))
      assert_eq(hd != 0UL, true)
      assert_eq(cairn_texture_texture_refcount(hd), 1)
      expect_unit(pool.close())
      assert_eq(d3d11_live_texture_count(), live_base)
      assert_eq(dev.com_ref_count(), base_refs)
      let remaining = dev.release_owned()
      assert_eq(remaining, base_refs - 1)
      println(
        "[texture_pool][d3d11] real lifecycle test completed; final release_owned=" +
        remaining.to_string(),
      )
    }
  }
}

///|
test "d3d11: real pool budget LRU and eviction reference counts" {
  match real_d3d11_device() {
    None => ()
    Some(dev) => {
      println("[texture_pool][d3d11] LRU test device kind=" + real_kind_name(dev))
      let base_refs = dev.com_ref_count()
      let live_base = d3d11_live_texture_count()
      let pool = real_pool(dev, 2048L, 4)
      let a = expect_id(pool.create(t_rgba(16, 16))) // tick 1, 1024 bytes
      let b = expect_id(pool.create(t_rgba(16, 16))) // tick 2, 1024 bytes
      let ha = expect_handle(pool.native_handle(a))
      let hb = expect_handle(pool.native_handle(b))
      assert_eq(cairn_texture_texture_refcount(ha), 1)
      assert_eq(cairn_texture_texture_refcount(hb), 1)
      assert_eq(d3d11_live_texture_count(), live_base + 2)
      let _ = expect_handle(pool.pin(a)) // tick 3, pinned
      let c = expect_id(pool.create(t_rgba(16, 16))) // evicts b, not pinned a
      assert_eq(pool.is_valid(a), true)
      assert_eq(pool.is_valid(b), false)
      assert_eq(pool.is_valid(c), true)
      assert_eq(d3d11_live_texture_count(), live_base + 2)
      assert_eq(cairn_texture_texture_refcount(ha), 2)
      let hc = expect_handle(pool.native_handle(c))
      assert_eq(cairn_texture_texture_refcount(hc), 1)
      assert_eq(pool.stats().evictions, 1L)
      assert_eq(pool.used_bytes(), 2048L)
      expect_unit(pool.unpin(a))
      assert_eq(cairn_texture_texture_refcount(ha), 1)
      let d = expect_id(pool.create(t_rgba(16, 16))) // evicts a (older than c)
      assert_eq(pool.is_valid(a), false)
      assert_eq(pool.is_valid(c), true)
      assert_eq(pool.is_valid(d), true)
      assert_eq(d3d11_live_texture_count(), live_base + 2)
      assert_eq(cairn_texture_texture_refcount(hc), 1)
      assert_eq(pool.stats().evictions, 2L)
      let hd = expect_handle(pool.native_handle(d))
      assert_eq(cairn_texture_texture_refcount(hd), 1)
      expect_budget(pool.create(t_rgba(64, 64)))
      assert_eq(pool.is_valid(c), true)
      assert_eq(pool.is_valid(d), true)
      assert_eq(pool.used_bytes(), 2048L)
      let report = expect_reset(pool.reset())
      assert_eq(report.released_resources, 2)
      assert_eq(report.released_bytes, 2048L)
      assert_eq(d3d11_live_texture_count(), live_base)
      expect_unit(pool.close())
      assert_eq(dev.com_ref_count(), base_refs)
      let remaining = dev.release_owned()
      assert_eq(remaining, base_refs - 1)
      println(
        "[texture_pool][d3d11] real LRU test completed; final release_owned=" +
        remaining.to_string(),
      )
    }
  }
}

///|
test "d3d11: real device replacement with rebind_device" {
  match real_d3d11_device() {
    None => ()
    Some(dev1) =>
      match real_d3d11_device() {
        None => ()
        Some(dev2) => {
          let base1 = dev1.com_ref_count()
          let base2 = dev2.com_ref_count()
          let live_base = d3d11_live_texture_count()
          let pool = real_pool(dev1, 2048L, 2)
          assert_eq(dev1.com_ref_count(), base1 + 1)
          let a = expect_id(pool.create(t_rgba(16, 16)))
          let b = expect_id(pool.create(t_rgba(16, 16)))
          let ha = expect_handle(pool.native_handle(a))
          let hb = expect_handle(pool.native_handle(b))
          assert_eq(cairn_texture_texture_refcount(ha), 1)
          assert_eq(cairn_texture_texture_refcount(hb), 1)
          assert_eq(d3d11_live_texture_count(), live_base + 2)
          let _ = expect_handle(pool.pin(a))
          match pool.rebind_device(dev2) {
            Err(ResourcesInUse(n)) => assert_eq(n, 1)
            _ => fail("rebind with pinned real resource should fail")
          }
          // Pinned check prevents AddRef of the new device.
          assert_eq(dev2.com_ref_count(), base2)
          expect_unit(pool.unpin(a))
          let report = expect_reset(pool.rebind_device(dev2))
          assert_eq(report.released_resources, 2)
          assert_eq(report.released_bytes, 2048L)
          assert_eq(d3d11_live_texture_count(), live_base)
          assert_eq(dev1.com_ref_count(), base1)
          assert_eq(dev2.com_ref_count(), base2 + 1)
          assert_eq(pool.is_valid(a), false)
          assert_eq(pool.is_valid(b), false)
          assert_eq(pool.stats().rebinds, 1L)
          let c = expect_id(pool.create(t_rgba(16, 16)))
          let hc = expect_handle(pool.native_handle(c))
          assert_eq(hc != 0UL, true)
          assert_eq(cairn_texture_texture_refcount(hc), 1)
          expect_unit(pool.close())
          assert_eq(d3d11_live_texture_count(), live_base)
          assert_eq(dev2.com_ref_count(), base2)
          let rem1 = dev1.release_owned()
          let rem2 = dev2.release_owned()
          assert_eq(rem1, base1 - 1)
          assert_eq(rem2, base2 - 1)
          println("[texture_pool][d3d11] real rebind test completed")
        }
      }
  }
}

///|
test "d3d11: real CreateTexture2D failure preserves HRESULT and stage" {
  match real_d3d11_device() {
    None => ()
    Some(dev) => {
      let base_refs = dev.com_ref_count()
      let live_base = d3d11_live_texture_count()
      let pool = real_pool(dev, 2000000000L, 2)
      match pool.create(t_desc(20000, 20000, RGBA8)) {
        Err(DeviceError(err)) => {
          println(
            "[texture_pool][d3d11] expected CreateTexture2D failure: stage=" +
            err.stage +
            " hresult=" +
            err.hresult.to_string(),
          )
          assert_eq(err.stage, "ID3D11Device::CreateTexture2D")
          assert_eq(err.hresult != 0, true)
        }
        _ => fail("oversized real texture should fail with DeviceError")
      }
      // A failed real creation must not allocate a slot or leak any texture.
      assert_eq(pool.stats().allocations, 0L)
      assert_eq(pool.stats().live_resources, 0)
      assert_eq(pool.used_bytes(), 0L)
      assert_eq(d3d11_live_texture_count(), live_base)
      expect_unit(pool.close())
      assert_eq(dev.com_ref_count(), base_refs)
      let remaining = dev.release_owned()
      assert_eq(remaining, base_refs - 1)
    }
  }
}
