///|
/// Real Windows/DXGI/D3D11 tests. These run against the actual machine's DXGI
/// adapters and D3D11 runtime; printed availability lines distinguish hardware
/// availability from explicit WARP and injected-loss recovery. The injected
/// loss flag only simulates the loss *signal*; release/recreate uses real D3D11
/// objects. Actual driver-removal (`DXGI_ERROR_DEVICE_REMOVED` from the OS) is
/// not forced by these tests.

///|
/// Test-only hooks exported by the native stub for lifetime/loss verification.
extern "C" fn cairn_dxgi_device_test_inject_lost(handle : UInt64) = "cairn_dxgi_device_test_inject_lost"

///|
extern "C" fn cairn_dxgi_test_live_devices() -> Int32 = "cairn_dxgi_test_live_devices"

///|
extern "C" fn cairn_dxgi_test_live_windows() -> Int32 = "cairn_dxgi_test_live_windows"

///|
extern "C" fn cairn_dxgi_test_create_hidden_hwnd(
  width : Int32,
  height : Int32,
) -> UInt64 = "cairn_dxgi_test_create_hidden_hwnd"

///|
extern "C" fn cairn_dxgi_test_destroy_hwnd(hwnd : UInt64) = "cairn_dxgi_test_destroy_hwnd"

///|
extern "C" fn cairn_dxgi_test_addref_release_borrowed(
  device_ptr : UInt64,
  swapchain_ptr : UInt64,
) -> Int32 = "cairn_dxgi_test_addref_release_borrowed"

///|
fn print_reasons(reasons : Array[FallbackReason]) -> Unit {
  for reason in reasons {
    println("  fallback: \{reason.to_string()}")
  }
}

///|
fn reasons_have_device_lost(
  reasons : Array[FallbackReason],
  hresult : Int32,
) -> Bool {
  let mut found = false
  for reason in reasons {
    match reason {
      DeviceLost(err) => if err.hresult == hresult { found = true }
      _ => ()
    }
  }
  found
}

///|
fn reasons_have_explicit_warp(reasons : Array[FallbackReason]) -> Bool {
  let mut found = false
  for reason in reasons {
    match reason {
      ExplicitWarpRequested => found = true
      _ => ()
    }
  }
  found
}

///|
test "real DXGI enumeration records LUID, feature level, and reasons" {
  match enumerate_adapters() {
    Err(err) => {
      println("DXGI_ENUMERATION_ERROR: \{err.to_string()}")
      assert_true(false)
    }
    Ok(adapters) => {
      println("DXGI adapter count=\{adapters.length()}")
      for adapter in adapters {
        let kind_name = match adapter.kind {
          Hardware => "hardware"
          Software => "software"
        }
        println(
          "  adapter[\{adapter.index}] desc=[\{adapter.description}] luid=(high=\{adapter.luid.high},low=\{adapter.luid.low}) kind=\{kind_name} feature_level=\{adapter.feature_level_name} probe_hr=\{adapter.probe_hresult}",
        )
        if adapter.is_hardware() {
          assert_true(adapter.description.length() > 0)
        }
        if adapter.probe_hresult < 0 || adapter.feature_level <= 0 {
          assert_eq(adapter.feature_level, 0)
          assert_true(adapter.fallback_reasons.length() > 0)
        } else {
          assert_true(adapter.feature_level >= FEATURE_LEVEL_9_1)
        }
      }
      match enumerate_hardware_adapters() {
        Err(err) => {
          println("DXGI_HARDWARE_ENUM_ERROR: \{err.to_string()}")
          assert_true(false)
        }
        Ok(hardware) => {
          let mut probed_ok = 0
          for adapter in hardware {
            assert_true(adapter.is_hardware())
            if adapter.feature_level > 0 {
              probed_ok += 1
            }
          }
          println(
            "DXGI hardware adapters=\{hardware.length()} probed_ok=\{probed_ok}",
          )
          if hardware.length() == 0 {
            println(
              "DXGI_HARDWARE_UNAVAILABLE: no DXGI hardware adapter reported",
            )
          } else if probed_ok == 0 {
            println(
              "DXGI_HARDWARE_UNAVAILABLE: hardware adapter present but feature level probe failed",
            )
          } else {
            println(
              "DXGI_HARDWARE_AVAILABLE: \{probed_ok} hardware adapter(s) probed",
            )
            assert_true(probed_ok > 0)
          }
        }
      }
    }
  }
}

///|
test "real hardware flip swapchain: create, resize, present, borrowed pointers, dispose" {
  let devices_before = cairn_dxgi_test_live_devices()
  let windows_before = cairn_dxgi_test_live_windows()
  match create_device(DeviceOptions::new(640, 480)) {
    Err(err) => {
      println("DXGI_DEVICE_CREATE_FAILED: \{err.to_string()}")
      print_reasons(err.fallback_reasons)
      assert_true(false)
    }
    Ok(device) => {
      let info = device.info()
      println(
        "DXGI device: is_warp=\{info.is_warp} adapter=[\{info.adapter.description}] luid=(high=\{info.adapter.luid.high},low=\{info.adapter.luid.low}) feature_level=\{info.feature_level_name} swap_effect=\{info.swap_effect_name} format=\{info.format_name} buffers=\{info.buffer_count} owns_window=\{info.owns_window}",
      )
      print_reasons(info.fallback_reasons)
      assert_eq(info.width, 640)
      assert_eq(info.height, 480)
      assert_eq(info.format, DXGI_FORMAT_B8G8R8A8_UNORM)
      assert_eq(info.buffer_count, 2)
      assert_true(
        info.swap_effect == SWAP_EFFECT_FLIP_DISCARD ||
        info.swap_effect == SWAP_EFFECT_FLIP_SEQUENTIAL,
      )
      assert_true(info.feature_level > 0)
      assert_true(info.adapter.description.length() > 0)
      assert_true(info.owns_window)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before + 1)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before + 1)
      let device_ptr = device.borrowed_device_ptr()
      let swapchain_ptr = device.borrowed_swapchain_ptr()
      assert_true(device_ptr != 0UL)
      assert_true(swapchain_ptr != 0UL)
      // Borrowed ID3D11Device*/IDXGISwapChain1* are real COM interfaces and
      // support the AddRef/Release contract expected of the Direct2D renderer and texture pool.
      assert_eq(cairn_dxgi_test_addref_release_borrowed(device_ptr, swapchain_ptr), 1)
      // Healthy recovery is a no-op.
      match device.recover() {
        Ok(NotNeeded) => assert_true(true)
        Ok(Recovered(_)) => assert_true(false)
        Err(err) => {
          println(err.to_string())
          assert_true(false)
        }
      }
      match device.resize(800, 600) {
        Ok(_) => {
          assert_eq(device.width(), 800)
          assert_eq(device.height(), 600)
          assert_eq(device.info().width, 800)
          assert_eq(device.info().height, 600)
          assert_eq(device.borrowed_device_ptr(), device_ptr)
          assert_eq(device.borrowed_swapchain_ptr(), swapchain_ptr)
        }
        Err(err) => {
          println("DXGI_RESIZE_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      match device.present() {
        Ok(outcome) => {
          println(
            "DXGI present hresult=\{outcome.hresult} occluded=\{outcome.occluded}",
          )
          assert_true(outcome.hresult >= 0)
        }
        Err(err) => {
          println("DXGI_PRESENT_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      match device.device_status() {
        Ready => assert_true(true)
        _ => assert_true(false)
      }
      device.dispose()
      device.dispose()
      assert_true(device.is_disposed())
      assert_eq(device.borrowed_device_ptr(), 0UL)
      assert_eq(device.borrowed_swapchain_ptr(), 0UL)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before)
      match device.present() {
        Ok(_) => assert_true(false)
        Err(err) => {
          match err.stage {
            DeviceDisposed => assert_true(true)
            _ => assert_true(false)
          }
          assert_eq(err.hresult, HRESULT_E_HANDLE)
        }
      }
    }
  }
}

///|
test "real explicit WARP flip swapchain: create, resize, present, dispose" {
  let devices_before = cairn_dxgi_test_live_devices()
  let windows_before = cairn_dxgi_test_live_windows()
  match create_device(DeviceOptions::warp(320, 200)) {
    Err(err) => {
      println("DXGI_WARP_CREATE_FAILED: \{err.to_string()}")
      print_reasons(err.fallback_reasons)
      assert_true(false)
    }
    Ok(device) => {
      let info = device.info()
      println(
        "DXGI warp device: is_warp=\{info.is_warp} adapter=[\{info.adapter.description}] feature_level=\{info.feature_level_name} swap_effect=\{info.swap_effect_name}",
      )
      print_reasons(info.fallback_reasons)
      assert_true(info.is_warp)
      assert_true(
        info.swap_effect == SWAP_EFFECT_FLIP_DISCARD ||
        info.swap_effect == SWAP_EFFECT_FLIP_SEQUENTIAL,
      )
      assert_eq(info.width, 320)
      assert_eq(info.height, 200)
      assert_eq(info.format, DXGI_FORMAT_B8G8R8A8_UNORM)
      assert_true(info.adapter.description.length() > 0)
      assert_true(reasons_have_explicit_warp(info.fallback_reasons))
      assert_true(device.borrowed_device_ptr() != 0UL)
      assert_true(device.borrowed_swapchain_ptr() != 0UL)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before + 1)
      match device.resize(400, 240) {
        Ok(_) => {
          assert_eq(device.width(), 400)
          assert_eq(device.height(), 240)
        }
        Err(err) => {
          println("DXGI_WARP_RESIZE_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      match device.present() {
        Ok(outcome) => assert_true(outcome.hresult >= 0)
        Err(err) => {
          println("DXGI_WARP_PRESENT_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      device.dispose()
      assert_eq(cairn_dxgi_test_live_devices(), devices_before)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before)
    }
  }
}

///|
test "real injected device loss: status/present/resize errors and recovery recreation" {
  let devices_before = cairn_dxgi_test_live_devices()
  let windows_before = cairn_dxgi_test_live_windows()
  match create_device(DeviceOptions::new(320, 200)) {
    Err(err) => {
      println("DXGI_LOSS_CREATE_FAILED: \{err.to_string()}")
      print_reasons(err.fallback_reasons)
      assert_true(false)
    }
    Ok(device) => {
      assert_eq(cairn_dxgi_test_live_devices(), devices_before + 1)
      cairn_dxgi_device_test_inject_lost(device.native_handle)
      match device.device_status() {
        Lost(reason) => {
          assert_eq(reason.hresult, HRESULT_DXGI_ERROR_DEVICE_REMOVED)
          match reason.stage {
            DeviceStatus => assert_true(true)
            _ => assert_true(false)
          }
        }
        _ => assert_true(false)
      }
      match device.present() {
        Ok(_) => assert_true(false)
        Err(err) => {
          assert_eq(err.hresult, HRESULT_DXGI_ERROR_DEVICE_REMOVED)
          match err.stage {
            Present => assert_true(true)
            _ => assert_true(false)
          }
        }
      }
      match device.resize(400, 300) {
        Ok(_) => assert_true(false)
        Err(err) => {
          assert_eq(err.hresult, HRESULT_DXGI_ERROR_DEVICE_REMOVED)
          match err.stage {
            SwapChainResize => assert_true(true)
            _ => assert_true(false)
          }
        }
      }
      let recovered_info = match device.recover() {
        Ok(Recovered(info)) => {
          println(
            "DXGI recovered: recovery_count=\{info.recovery_count} is_warp=\{info.is_warp} adapter=[\{info.adapter.description}]",
          )
          info
        }
        Ok(NotNeeded) => {
          println("DXGI_RECOVER_UNEXPECTED_NOT_NEEDED")
          assert_true(false)
          device.info()
        }
        Err(err) => {
          println("DXGI_RECOVER_FAILED: \{err.to_string()}")
          print_reasons(err.fallback_reasons)
          assert_true(false)
          device.info()
        }
      }
      assert_false(device.is_disposed())
      assert_eq(device.info().recovery_count, 1)
      assert_eq(recovered_info.recovery_count, 1)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before + 1)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before + 1)
      assert_true(
        reasons_have_device_lost(
          device.info().fallback_reasons,
          HRESULT_DXGI_ERROR_DEVICE_REMOVED,
        ),
      )
      assert_true(device.borrowed_device_ptr() != 0UL)
      assert_true(device.borrowed_swapchain_ptr() != 0UL)
      match device.device_status() {
        Ready => assert_true(true)
        _ => assert_true(false)
      }
      match device.resize(640, 360) {
        Ok(_) => {
          assert_eq(device.width(), 640)
          assert_eq(device.height(), 360)
        }
        Err(err) => {
          println("DXGI_RECOVERED_RESIZE_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      match device.present() {
        Ok(outcome) => assert_true(outcome.hresult >= 0)
        Err(err) => {
          println("DXGI_RECOVERED_PRESENT_FAILED: \{err.to_string()}")
          assert_true(false)
        }
      }
      device.dispose()
      assert_eq(cairn_dxgi_test_live_devices(), devices_before)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before)
    }
  }
}

///|
test "real external HWND is borrowed and survives DXGI device disposal" {
  let devices_before = cairn_dxgi_test_live_devices()
  let windows_before = cairn_dxgi_test_live_windows()
  let hwnd = cairn_dxgi_test_create_hidden_hwnd(256, 128)
  assert_true(hwnd != 0UL)
  assert_eq(cairn_dxgi_test_live_windows(), windows_before + 1)
  let options = { ..DeviceOptions::new(256, 128), hwnd, }
  match create_device(options) {
    Err(err) => {
      println("DXGI_EXTERNAL_HWND_CREATE_FAILED: \{err.to_string()}")
      print_reasons(err.fallback_reasons)
      cairn_dxgi_test_destroy_hwnd(hwnd)
      assert_true(false)
    }
    Ok(device) => {
      assert_false(device.info().owns_window)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before + 1)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before + 1)
      device.dispose()
      assert_eq(cairn_dxgi_test_live_devices(), devices_before)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before + 1)
      cairn_dxgi_test_destroy_hwnd(hwnd)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before)
    }
  }
}

///|
test "real invalid external HWND reports WindowCreate stage and HRESULT" {
  let devices_before = cairn_dxgi_test_live_devices()
  let windows_before = cairn_dxgi_test_live_windows()
  let options = { ..DeviceOptions::new(64, 64), hwnd: 0x12345UL, }
  match create_device(options) {
    Ok(device) => {
      device.dispose()
      assert_true(false)
    }
    Err(err) => {
      println("DXGI invalid hwnd error: \{err.to_string()}")
      match err.stage {
        WindowCreate => assert_true(true)
        _ => {
          println("unexpected stage=\{err.stage.to_string()}")
          assert_true(false)
        }
      }
      assert_true(err.hresult < 0)
      assert_eq(cairn_dxgi_test_live_devices(), devices_before)
      assert_eq(cairn_dxgi_test_live_windows(), windows_before)
    }
  }
}
