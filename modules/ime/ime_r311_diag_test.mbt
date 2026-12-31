// D01 / R3.1.1 diagnostics, HIMC acquisition, captured IMM structures and
// per-path reporting tests.
//
// These tests only create hidden windows and drive them with simulated
// WM_IME_* messages; they never open dialogs, never steal focus, never touch
// the system input-method settings and never fabricate a handle.

///|
fn r311_expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn r311_capability_blocked(what : String) -> Bool {
  let cap = ime_environment_capability()
  println("D01_IME_CAPABILITY " + cap.to_string())
  if !cap.himc_supported() {
    println(
      "D01_IME_BLOCKED " +
      what +
      " reason=session_has_no_imm32_context probe=" +
      cap.to_string(),
    )
    true
  } else {
    false
  }
}

///|
fn r311_rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn r311_round(v : Double) -> Int32 {
  if v >= 0.0 {
    (v + 0.5).to_int()
  } else {
    (v - 0.5).to_int()
  }
}

///|
fn r311_open(
  r : Result[@ime.ImeWindowHost, @ime.ImeHostError],
  what : String,
) -> @ime.ImeWindowHost raise {
  match r {
    Ok(h) => h
    Err(e) => {
      fail(what + ": open failed: " + e.message())
      abort("unreachable")
    }
  }
}

///|
fn r311_diag(
  host : @ime.ImeWindowHost,
  what : String,
) -> @ime.ImeHostDiagnostics raise {
  match host.diagnostics() {
    Ok(d) => d
    Err(e) => {
      fail(what + ": diagnostics failed: " + e.message())
      abort("unreachable")
    }
  }
}

///|
fn r311_stats(
  host : @ime.ImeWindowHost,
  what : String,
) -> @ime.ImeHostStats raise {
  match host.stats() {
    Ok(s) => s
    Err(e) => {
      fail(what + ": stats failed: " + e.message())
      abort("unreachable")
    }
  }
}

///|
fn r311_unit(r : Result[Unit, @ime.ImeHostError], what : String) -> Unit raise {
  match r {
    Ok(_) => ()
    Err(e) => fail(what + " failed: " + e.message())
  }
}

///|
fn r311_live_equal(a : @ime.ImeLiveCounters, b : @ime.ImeLiveCounters) -> Bool {
  a.live_hosts == b.live_hosts &&
  a.live_windows == b.live_windows &&
  a.live_himc == b.live_himc &&
  a.live_tsf_thread_mgrs == b.live_tsf_thread_mgrs &&
  a.live_tsf_doc_mgrs == b.live_tsf_doc_mgrs &&
  a.live_tsf_contexts == b.live_tsf_contexts &&
  a.live_tsf_sinks == b.live_tsf_sinks &&
  a.live_com_inits == b.live_com_inits
}

///|
fn r311_expect_live_same(
  before : @ime.ImeLiveCounters,
  after : @ime.ImeLiveCounters,
  what : String,
) -> Unit raise {
  if !r311_live_equal(before, after) {
    fail(
      what +
      " leaked native resources: before=" +
      before.to_string() +
      " after=" +
      after.to_string(),
    )
  }
}

///|
fn r311_drain(host : @ime.ImeWindowHost) -> Unit {
  ignore(host.poll_events())
}

///|
fn r311_Rect_opt_eq(
  opt : @c.Rect?,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Bool {
  match opt {
    None => false
    Some(r) =>
      (r.x - x).abs() <= 0.000001 &&
      (r.y - y).abs() <= 0.000001 &&
      (r.w - w).abs() <= 0.000001 &&
      (r.h - h).abs() <= 0.000001
  }
}

// CFS_POINT = 0x0002, CFS_CANDIDATEPOS = 0x0040 from imm.h.

///|
const R311_CFS_POINT : Int32 = 2

///|
const R311_CFS_CANDIDATEPOS : Int32 = 64

///|
test "ime r311 diag: creation-thread identity, locale, desktop, control probe" {
  let before = @ime.ime_live_counters()
  // Independent minimal same-thread control window, separate from any host.
  let control = @ime.ime_probe_control_window()
  println(control.summary())
  if control.created {
    r311_expect(control.is_window, "control window not a window after create")
    r311_expect(control.same_thread, "control window not on the calling thread")
    r311_expect(control.destroyed, "control window was not destroyed")
    if control.himc_nonnull {
      r311_expect(
        control.release_ok,
        "control window: ImmReleaseContext not paired with ImmGetContext",
      )
    }
  } else {
    println(
      "D01_IME_BLOCKED control_window_create_error=" +
      control.create_error.to_string(),
    )
  }
  let host = r311_open(
    @ime.ImeWindowHost::open_hidden_auto(
      "Cairn IME diag probe", 320.0, 200.0, true,
    ),
    "diag probe",
  )
  defer host.close()
  let d = r311_diag(host, "diag probe")
  println(d.to_string())
  // Identity recorded on the creating thread.
  r311_expect(d.hwnd_value != 0, "diagnostics lost the HWND")
  r311_expect(host.hwnd() != 0UL, "host hwnd is null")
  r311_expect(
    d.is_window && d.hwnd_is_window,
    "HWND is not reported as a window",
  )
  r311_expect(d.class_name_ok, "window class name was not verified")
  r311_expect(d.class_registered, "window class registration was not recorded")
  // Initialisation order: DPI awareness, class registration, window creation,
  // diagnostics, control probe, path selection, context acquisition.
  r311_expect(
    d.init_order_mask == 127,
    "initialisation order incomplete: mask=" + d.init_order_mask.to_string(),
  )
  r311_expect(
    d.dpi_awareness_result == 1,
    "DPI awareness step did not run before window creation: " +
    d.dpi_awareness_result.to_string(),
  )
  // "Interactive desktop" is a recorded fact, not an assumption.
  println(
    "D01_IME_DESKTOP interactive_desktop=" +
    d.interactive_desktop().to_string() +
    " winsta_visible=" +
    d.winsta_visible.to_string() +
    " desktop_flags=" +
    d.desktop_visible.to_string() +
    " input_desktop_ok=" +
    d.input_desktop_ok.to_string() +
    " session=" +
    d.session_id.to_string(),
  )
  r311_expect(d.session_id >= 0, "session id was not recorded")
  r311_expect(
    d.same_thread &&
    d.window_thread_id != 0 &&
    d.window_thread_id == d.calling_thread_id,
    "window thread and calling thread not recorded as equal",
  )
  // Input area settings must be recorded, not assumed.
  r311_expect(d.user_lcid != 0, "user locale not recorded")
  r311_expect(d.system_lcid != 0, "system locale not recorded")
  r311_expect(d.user_uilang != 0, "UI language not recorded")
  r311_expect(d.layout_langid != 0, "keyboard layout LANGID not recorded")
  r311_expect(
    d.desktop_visible >= -1 && d.desktop_visible <= 1,
    "thread desktop visibility not recorded",
  )
  r311_expect(
    d.winsta_visible >= -1 && d.winsta_visible <= 1,
    "window station visibility not recorded",
  )
  // Control window recorded inside the host must be the same kind of probe.
  r311_expect(d.ctrl.created, "host did not record its control-window probe")
  r311_expect(d.ctrl.is_window, "host control window not a window")
  r311_expect(d.ctrl.same_thread, "host control window not same-thread")
  r311_expect(d.ctrl.destroyed, "host control window was not destroyed")
  // Separate path reports: TSF activation succeeded but the text pipeline does
  // not exist, so auto must not claim TSF and must use IMM32.
  r311_expect(
    host.actual_path() == @ime.ImeBackend::Imm32,
    "auto path is not IMM32",
  )
  r311_expect(
    d.actual_path == @ime.ImeBackend::Imm32,
    "diagnostics path mismatch",
  )
  r311_expect(d.tsf_attempted, "auto(prefer_tsf) did not attempt TSF")
  r311_expect(d.tsf_activated, "TSF Activate did not succeed in this session")
  r311_expect(
    !d.tsf_text_store_available,
    "TSF reported a text store although no ITfTextStoreACP exists",
  )
  r311_expect(
    d.tsf_composition_events == 0,
    "TSF reported composition events although none can arrive",
  )
  r311_expect(
    !d.tsf_candidate_positioning,
    "TSF reported candidate positioning although none is implemented",
  )
  r311_expect(d.imm32_fallback_used, "IMM32 fallback was not reported")
  r311_expect(
    d.auto_select_reason == 2,
    "auto did not record TSF-not-composable",
  )
  // The HIMC probe ran before and after TSF activation.
  r311_expect(
    d.host_himc_after_tsf_probed,
    "no HIMC probe after TSF activation",
  )
  println(
    "D01_IME_TSF_PROBE before_tsf_himc=" +
    d.host_himc_before_tsf.to_string() +
    " after_tsf_himc=" +
    d.host_himc_after_tsf.to_string() +
    " changed_by_tsf=" +
    d.host_himc_changed_by_tsf.to_string() +
    " before_err=" +
    d.host_himc_before_tsf_error.to_string() +
    " after_err=" +
    d.host_himc_after_tsf_error.to_string(),
  )
  // A reference window that works must not be contradicted by the host.
  if control.created && control.himc_nonnull {
    r311_expect(
      d.himc_borrow_ok > 0 && d.imm32_composable,
      "control window obtained a default HIMC but the host did not",
    )
  }
  if d.ctrl.himc_nonnull {
    r311_expect(
      d.himc_borrow_ok > 0,
      "host control probe obtained a default HIMC but the host borrow failed",
    )
  }
  if !d.imm32_composable {
    // No context anywhere in this session: keep the raw evidence and mark it.
    println(
      "D01_IME_BLOCKED no input context in this session: borrow_err=" +
      d.himc_borrow_last_error.to_string() +
      " private_err=" +
      d.himc_private_last_error.to_string() +
      " create_err=" +
      d.himc_private_create_error.to_string() +
      " control_himc=" +
      d.ctrl.himc_nonnull.to_string() +
      " control_private=" +
      d.ctrl.private_ok.to_string(),
    )
    r311_expect(
      d.himc_borrow_attempts > 0,
      "no context recorded without a borrow attempt",
    )
  }
  host.close()
  host.close()
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "diagnostics probe")
}

///|
test "ime r311 diag: HIMC borrow lifecycle, blur, repeated close" {
  if r311_capability_blocked("HIMC borrow lifecycle") {
    return
  }
  let before = @ime.ime_live_counters()
  let host = r311_open(
    @ime.ImeWindowHost::open_hidden_forced(
      "Cairn IME himc lifecycle",
      320.0,
      200.0,
      @ime.ImeBackend::Imm32,
    ),
    "himc lifecycle",
  )
  defer host.close()
  let d0 = r311_diag(host, "himc lifecycle open")
  println("D01_IME_HIMC_OPEN " + d0.to_string())
  r311_expect(
    d0.himc_private_allowed,
    "standalone host should allow a private ctx",
  )
  r311_expect(
    d0.himc_borrow_attempts > 0,
    "creation did not probe the default HIMC",
  )
  if d0.himc_borrow_ok > 0 {
    // Borrow works: the host must never create a private context.
    r311_expect(d0.himc_source == 1, "borrowed context source not recorded")
    r311_expect(
      d0.himc_private_created_count == 0,
      "private context created although the default HIMC was available",
    )
  }
  // Focus acquires the context.
  r311_unit(host.test_focus(), "focus")
  r311_drain(host)
  let d_focus = r311_diag(host, "himc lifecycle focus")
  r311_expect(d_focus.himc_held, "focus did not hold an input context")
  r311_expect(
    d_focus.himc_source == 1 || d_focus.himc_source == 2,
    "focus context source not recorded",
  )
  // Candidate apply borrows and releases around the call when not held.
  let cand = r311_rect(10.0, 20.0, 32.0, 18.0)
  r311_unit(
    host.set_candidate_window_dpi(cand, @ime.ImeCoordSpace::Client),
    "candidate",
  )
  let d_cand = r311_diag(host, "himc lifecycle candidate")
  r311_expect(d_cand.himc_held, "held context lost across candidate apply")
  r311_expect(
    d_cand.himc_private_created_count <= 1,
    "re-entrant duplicate private context creation",
  )
  r311_expect(
    d_cand.himc_reentrant_blocked == 0,
    "unexpected re-entrant acquisition",
  )
  // Blur releases the held context with a paired ImmReleaseContext.
  r311_unit(host.test_blur(), "blur")
  r311_drain(host)
  let d_blur = r311_diag(host, "himc lifecycle blur")
  let st_blur = r311_stats(host, "himc lifecycle blur")
  r311_expect(!d_blur.himc_held, "blur kept holding the input context")
  r311_expect(
    st_blur.imm_get_ok == st_blur.imm_release_ok &&
    st_blur.imm_get_fail == 0 &&
    st_blur.imm_release_fail == 0,
    "ImmGetContext/ImmReleaseContext not paired: get_ok=" +
    st_blur.imm_get_ok.to_string() +
    " get_fail=" +
    st_blur.imm_get_fail.to_string() +
    " rel_ok=" +
    st_blur.imm_release_ok.to_string() +
    " rel_fail=" +
    st_blur.imm_release_fail.to_string() +
    " get_err=" +
    d_blur.imm_get_last_error.to_string() +
    " rel_err=" +
    d_blur.imm_release_last_error.to_string(),
  )
  // Refocus reuses the same context: no duplicate creation on any path.
  r311_unit(host.test_focus(), "second focus")
  r311_drain(host)
  r311_unit(host.test_start(), "start")
  r311_drain(host)
  r311_unit(host.test_update("ni", 2), "update")
  r311_drain(host)
  r311_unit(
    host.set_candidate_window_dpi(cand, @ime.ImeCoordSpace::Client),
    "candidate 2",
  )
  let d2 = r311_diag(host, "himc lifecycle refocus")
  r311_expect(d2.himc_held, "refocus did not re-acquire a context")
  r311_expect(
    d2.himc_private_created_count <= 1,
    "context re-created on refocus: created=" +
    d2.himc_private_created_count.to_string(),
  )
  r311_expect(
    d2.himc_reentrant_blocked == 0,
    "re-entrant acquisition was blocked",
  )
  // Destroy releases the borrowed handle, restores the original association
  // and destroys only a context this host created.
  r311_unit(host.destroy_window(), "destroy_window")
  r311_drain(host)
  let d_destroy = r311_diag(host, "himc lifecycle destroy")
  r311_expect(d_destroy.destroyed, "window not marked destroyed")
  r311_expect(!d_destroy.himc_held, "destroy kept holding an input context")
  r311_expect(
    d_destroy.himc_restore_calls == d_destroy.himc_private_destroy_calls,
    "restore and destroy-once count disagree",
  )
  r311_expect(
    d_destroy.himc_private_destroy_calls <= 1,
    "private context destroyed more than once",
  )
  if d_destroy.himc_private_created_count > 0 {
    r311_expect(
      d_destroy.himc_restore_calls == 1 && d_destroy.himc_restore_ok,
      "private context association was not restored on destroy",
    )
    r311_expect(
      d_destroy.himc_private_destroy_ok == 1,
      "own private context was not destroyed exactly once",
    )
  }
  // Repeated destroy and repeated close must stay safe and idempotent.
  match host.destroy_window() {
    Err(e) =>
      r311_expect(
        e.stage == @ime.ImeHostStage::InvalidHandle,
        "second destroy stage: " + e.stage.name(),
      )
    Ok(_) => fail("second destroy_window unexpectedly succeeded")
  }
  host.close()
  host.close()
  match host.diagnostics() {
    Err(e) =>
      r311_expect(
        e.stage == @ime.ImeHostStage::InvalidHandle,
        "diagnostics after close: " + e.stage.name(),
      )
    Ok(_) => fail("diagnostics after close unexpectedly succeeded")
  }
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "HIMC lifecycle")
}

///|
test "ime r311 diag: private HIMC created once, restored and destroyed" {
  let before = @ime.ime_live_counters()
  // Injected fault: the borrow step reports "no default context" so the real
  // ImmCreateContext / ImmAssociateContext / re-get / restore path runs.
  let host = r311_open(
    @ime.ImeWindowHost::open_hidden_forced(
      "Cairn IME private ctx",
      320.0,
      200.0,
      @ime.ImeBackend::Imm32,
    ),
    "private ctx",
  )
  defer host.close()
  r311_unit(
    host.set_inject_borrow_unavailable(true),
    "inject borrow unavailable",
  )
  r311_unit(host.test_focus(), "focus")
  r311_drain(host)
  let d1 = r311_diag(host, "private ctx focus")
  println("D01_IME_PRIVATE_CTX " + d1.to_string())
  r311_expect(d1.himc_borrow_injected >= 1, "borrow injection was not used")
  r311_expect(
    d1.himc_private_attempts >= 1,
    "private context was never attempted",
  )
  if d1.himc_private_ok > 0 {
    r311_expect(d1.himc_source == 2, "private context source not recorded")
    r311_expect(
      d1.himc_private_created_count == 1,
      "private context created more than once: " +
      d1.himc_private_created_count.to_string(),
    )
    r311_expect(
      d1.himc_associate_calls == 1,
      "association called more than once",
    )
    r311_expect(
      d1.himc_associate_ok > 0,
      "association not recorded as effective",
    )
    r311_expect(
      d1.himc_reget_ok && d1.himc_reget_matched,
      "re-acquired context did not verify the association",
    )
    r311_expect(d1.himc_owns_private, "private context not recorded as owned")
    // The candidate path works through the private context.
    let cand = r311_rect(10.0, 20.0, 32.0, 18.0)
    r311_unit(
      host.set_candidate_window_dpi(cand, @ime.ImeCoordSpace::Client),
      "candidate via private ctx",
    )
    let d2 = r311_diag(host, "private ctx candidate")
    r311_expect(
      d2.comp_form_called &&
      d2.cand_form_called &&
      d2.comp_form_ret &&
      d2.cand_form_ret,
      "private context candidate forms were not applied",
    )
    // Repeated acquisition paths must not create a second context.
    for _ in 0..<3 {
      r311_unit(host.test_blur(), "blur")
      r311_drain(host)
      r311_unit(host.test_focus(), "refocus")
      r311_drain(host)
      r311_unit(host.test_start(), "start")
      r311_drain(host)
      r311_unit(host.test_update("zz", 2), "update")
      r311_drain(host)
      r311_unit(host.test_cancel(), "cancel")
      r311_drain(host)
      r311_unit(
        host.set_candidate_window_dpi(cand, @ime.ImeCoordSpace::Client),
        "candidate loop",
      )
    }
    let d3 = r311_diag(host, "private ctx loop")
    r311_expect(
      d3.himc_private_created_count == 1,
      "duplicate private context created in the loop: " +
      d3.himc_private_created_count.to_string(),
    )
    r311_expect(
      d3.himc_associate_calls == 1,
      "re-associated a second time: " + d3.himc_associate_calls.to_string(),
    )
    r311_expect(
      d3.himc_reentrant_blocked == 0,
      "re-entrant acquisition happened",
    )
    // Destroy restores the original association, then destroys only our own.
    r311_unit(host.destroy_window(), "destroy")
    r311_drain(host)
    let d4 = r311_diag(host, "private ctx destroy")
    println("D01_IME_PRIVATE_CTX_DESTROY " + d4.to_string())
    r311_expect(d4.himc_restore_calls == 1, "original association not restored")
    r311_expect(d4.himc_restore_ok, "association restore was not verified")
    r311_expect(
      d4.himc_private_destroy_calls == 1 && d4.himc_private_destroy_ok == 1,
      "own private context not destroyed exactly once",
    )
    r311_expect(
      !d4.himc_owns_private && !d4.himc_private_associated,
      "private context ownership not cleared after destroy",
    )
  } else {
    // Environment unavailable (or host refused to create a private context):
    // keep the raw evidence. GetLastError/error codes may legitimately be 0
    // when ImmCreateContext returns NULL, so do not assert they are non-zero.
    println(
      "D01_IME_BLOCKED private context unavailable: attempts=" +
      d1.himc_private_attempts.to_string() +
      " private_err=" +
      d1.himc_private_last_error.to_string() +
      " create_err=" +
      d1.himc_private_create_error.to_string() +
      " reget_ok=" +
      d1.himc_reget_ok.to_string() +
      " created_count=" +
      d1.himc_private_created_count.to_string() +
      " owns_private=" +
      d1.himc_owns_private.to_string() +
      " associated=" +
      d1.himc_private_associated.to_string(),
    )
    r311_expect(
      d1.himc_private_attempts >= 1,
      "HOST ERROR: allowed private context branch was not attempted",
    )
    r311_expect(
      d1.himc_private_created_count == 0 && !d1.himc_owns_private &&
      !d1.himc_private_associated,
      "HOST ERROR: failed private context left ownership/association state: created=" +
      d1.himc_private_created_count.to_string() +
      " owns=" +
      d1.himc_owns_private.to_string() +
      " associated=" +
      d1.himc_private_associated.to_string(),
    )
    match
      host.set_candidate_window_dpi(
        r311_rect(10.0, 20.0, 32.0, 18.0),
        @ime.ImeCoordSpace::Client,
      ) {
      Err(e) =>
        r311_expect(
          e.stage == @ime.ImeHostStage::ImmContext,
          "candidate without context failed at the wrong stage: " +
          e.stage.name(),
        )
      Ok(_) => fail("candidate apply succeeded without any input context")
    }
    r311_unit(host.destroy_window(), "destroy")
  }
  host.close()
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "private context test")
}

///|
test "ime r311 diag: no context and private creation refused fails honestly" {
  let before = @ime.ime_live_counters()
  // Private-context policy is fixed BEFORE the window/context are created, so
  // asserting zero creation attempts over the whole host lifetime is valid.
  let host = r311_open(
    @ime.ImeWindowHost::open_hidden_forced_with_private_policy(
      "Cairn IME no ctx", 320.0, 200.0, @ime.ImeBackend::Imm32, false,
    ),
    "no ctx",
  )
  defer host.close()
  let d0 = r311_diag(host, "no ctx open")
  r311_expect(!d0.himc_private_allowed, "private context policy not fixed before create")
  r311_unit(
    host.set_inject_borrow_unavailable(true),
    "inject borrow unavailable",
  )
  r311_unit(host.test_focus(), "focus")
  r311_drain(host)
  let d1 = r311_diag(host, "no ctx focus")
  println("D01_IME_NO_CTX " + d1.to_string())
  r311_expect(
    !d1.himc_last_acquire_ok,
    "acquisition succeeded without a context",
  )
  r311_expect(d1.himc_acquire_calls >= 1, "acquisition was never attempted")
  r311_expect(!d1.himc_held, "no-context host held a context")
  r311_expect(
    d1.himc_private_attempts == 0,
    "private context attempted although it was disallowed",
  )
  r311_expect(
    d1.himc_private_created_count == 0,
    "private context created although it was disallowed",
  )
  r311_expect(
    d1.himc_borrow_injected >= 1,
    "injected missing-context fault was not used",
  )
  // Raw error code is evidence only: GetLastError may legitimately be 0 when
  // an API returns NULL, so do not require a non-zero code here.
  println(
    "D01_IME_NO_CTX_RAW borrow_err=" +
    d1.himc_borrow_last_error.to_string() +
    " last_imm_err=" +
    d1.imm_get_last_error.to_string(),
  )
  // Candidate apply must report the failure, not silently succeed.
  match
    host.set_candidate_window_dpi(
      r311_rect(10.0, 20.0, 32.0, 18.0),
      @ime.ImeCoordSpace::Client,
    ) {
    Err(e) => {
      r311_expect(
        e.stage == @ime.ImeHostStage::ImmContext,
        "candidate failure stage: " + e.stage.name(),
      )
      println("D01_IME_NO_CTX_CANDIDATE_ERR " + e.message())
    }
    Ok(_) => fail("candidate apply succeeded without an input context")
  }
  let st = r311_stats(host, "no ctx stats")
  r311_expect(!st.has_candidate, "candidate staged without an input context")
  r311_expect(
    st.imm_set_candidate_fail == 0 && st.imm_set_composition_fail == 0,
    "IMM apply was attempted without a context",
  )
  r311_expect(
    st.imm_set_candidate_ok == 0 && st.imm_set_composition_ok == 0,
    "IMM apply reported success without a context",
  )
  // The window itself still works, and destroy stays clean.
  r311_unit(host.destroy_window(), "destroy")
  r311_drain(host)
  host.close()
  host.close()
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "no-context test")
}

///|
fn r311_check_forms(
  d : @ime.ImeHostDiagnostics,
  st : @ime.ImeHostStats,
  dpi : Int32,
  client_x : Double,
  client_y : Double,
  label : String,
) -> Unit raise {
  let exp_x = r311_round(client_x)
  let exp_y = r311_round(client_y)
  r311_expect(d.comp_form_called, label + ": composition form was not passed")
  r311_expect(d.cand_form_called, label + ": candidate form was not passed")
  r311_expect(
    d.comp_form_style == R311_CFS_POINT,
    label +
    ": composition form style is " +
    d.comp_form_style.to_string() +
    ", expected CFS_POINT(2)",
  )
  r311_expect(
    d.cand_form_style == R311_CFS_CANDIDATEPOS,
    label +
    ": candidate form style is " +
    d.cand_form_style.to_string() +
    ", expected CFS_CANDIDATEPOS(64)",
  )
  r311_expect(
    d.comp_form_x == exp_x && d.comp_form_y == exp_y,
    label +
    ": composition point passed as (" +
    d.comp_form_x.to_string() +
    "," +
    d.comp_form_y.to_string() +
    ") expected client physical pixels (" +
    exp_x.to_string() +
    "," +
    exp_y.to_string() +
    ")",
  )
  r311_expect(
    d.cand_form_x == exp_x && d.cand_form_y == exp_y,
    label +
    ": candidate point passed as (" +
    d.cand_form_x.to_string() +
    "," +
    d.cand_form_y.to_string() +
    ") expected client physical pixels (" +
    exp_x.to_string() +
    "," +
    exp_y.to_string() +
    ")",
  )
  r311_expect(
    d.comp_form_ret && d.cand_form_ret,
    label + ": ImmSetCompositionWindow/ImmSetCandidateWindow returned failure",
  )
  r311_expect(d.cand_form_index == 0, label + ": candidate dwIndex not zero")
  r311_expect(st.candidate_apply_dpi == dpi, label + ": applied DPI mismatch")
  // The candidate point must not be the screen rectangle: that was the old bug.
  let origin = st.window_origin_px
  let screen_expect_x = r311_round(origin.0 + client_x)
  let screen_expect_y = r311_round(origin.1 + client_y)
  if screen_expect_x != exp_x || screen_expect_y != exp_y {
    r311_expect(
      d.cand_form_x != screen_expect_x || d.cand_form_y != screen_expect_y,
      label +
      ": candidate form still receives the screen point (" +
      d.cand_form_x.to_string() +
      "," +
      d.cand_form_y.to_string() +
      ")",
    )
  }
}

///|
test "ime r311 diag: captured IMM structures are client physical pixels" {
  if r311_capability_blocked("captured IMM structures") {
    return
  }
  let before = @ime.ime_live_counters()
  let host = r311_open(
    @ime.ImeWindowHost::open_hidden_forced(
      "Cairn IME forms",
      400.0,
      240.0,
      @ime.ImeBackend::Imm32,
    ),
    "forms",
  )
  defer host.close()
  r311_unit(host.test_focus(), "focus")
  r311_drain(host)
  let st0 = r311_stats(host, "forms origin")
  let vx = st0.virtual_screen_x
  let vy = st0.virtual_screen_y
  // Non-zero window origin on the virtual desktop.
  r311_unit(host.test_move_window(vx + 501, vy + 403), "move non-zero origin")
  let rect = r311_rect(10.0, 20.0, 32.0, 18.0)
  let diags : Array[Int32] = [96, 144, 192]
  for dpi in diags {
    r311_unit(
      host.set_candidate(rect, @ime.ImeCoordSpace::Client, dpi),
      "client dpi",
    )
    let d = r311_diag(host, "forms client")
    let st = r311_stats(host, "forms client")
    let scale = dpi.to_double() / 96.0
    let cx = rect.x * scale
    let cy = rect.y * scale
    r311_check_forms(d, st, dpi, cx, cy, "client dpi=" + dpi.to_string())
    // DIP is scaled exactly once: 192 DPI gives 20/40, never 40/80.
    let exp_w = rect.w * scale
    let exp_h = rect.h * scale
    r311_expect(
      r311_Rect_opt_eq(st.candidate_client_px, cx, cy, exp_w, exp_h),
      "client px wrong at dpi " + dpi.to_string(),
    )
    r311_expect(
      st.client_origin_valid &&
      (st.window_origin_px.0 - vx.to_double()).abs() > 100.0,
      "window origin not moved off the virtual desktop corner",
    )
    println(
      "D01_IME_FORM client dpi=" +
      dpi.to_string() +
      " comp(style=" +
      d.comp_form_style.to_string() +
      ",x=" +
      d.comp_form_x.to_string() +
      ",y=" +
      d.comp_form_y.to_string() +
      ") cand(style=" +
      d.cand_form_style.to_string() +
      ",x=" +
      d.cand_form_x.to_string() +
      ",y=" +
      d.cand_form_y.to_string() +
      ") origin=(" +
      st.window_origin_px.0.to_string() +
      "," +
      st.window_origin_px.1.to_string() +
      ")",
    )
  }
  // Moving the window keeps the client point identical while the screen rect
  // follows the window: the structures are client-based, not screen-based.
  r311_unit(
    host.set_candidate(rect, @ime.ImeCoordSpace::Client, 192),
    "client 192 a",
  )
  let d_a = r311_diag(host, "forms move a")
  let st_a = r311_stats(host, "forms move a")
  r311_unit(host.test_move_window(vx + 1201, vy + 903), "move window again")
  r311_unit(
    host.set_candidate(rect, @ime.ImeCoordSpace::Client, 192),
    "client 192 b",
  )
  let d_b = r311_diag(host, "forms move b")
  let st_b = r311_stats(host, "forms move b")
  r311_check_forms(d_b, st_b, 192, 20.0, 40.0, "client after move 192")
  r311_expect(
    d_a.comp_form_x == d_b.comp_form_x &&
    d_a.comp_form_y == d_b.comp_form_y &&
    d_a.cand_form_x == d_b.cand_form_x &&
    d_a.cand_form_y == d_b.cand_form_y,
    "client-point structures changed when the window moved",
  )
  let moved_x = match st_b.candidate_screen_px {
    Some(r) => r.x
    None => 1.0e9
  }
  match st_a.candidate_screen_px {
    Some(r) =>
      r311_expect(
        (moved_x - r.x).abs() > 100.0,
        "screen rectangle did not follow the moved window",
      )
    None => fail("screen rectangle missing before move")
  }
  // Negative virtual-desktop coordinates (left/top monitor region).
  r311_unit(host.test_move_window(vx - 320, vy - 240), "move negative")
  for dpi in diags {
    r311_unit(
      host.set_candidate(rect, @ime.ImeCoordSpace::Client, dpi),
      "neg client dpi",
    )
    let d = r311_diag(host, "forms negative")
    let st = r311_stats(host, "forms negative")
    let scale = dpi.to_double() / 96.0
    r311_check_forms(
      d,
      st,
      dpi,
      rect.x * scale,
      rect.y * scale,
      "negative origin client dpi=" + dpi.to_string(),
    )
    r311_expect(
      st.window_origin_px.0 < 0.0 || st.window_origin_px.1 < 0.0,
      "window did not move to negative virtual-desktop coordinates",
    )
    r311_expect(
      d.cand_form_x >= 0,
      "candidate form was fed the negative screen coordinate",
    )
  }
  // Screen-space input is converted to client pixels first, then scaled once.
  for dpi in diags {
    r311_unit(
      host.set_candidate(rect, @ime.ImeCoordSpace::Client, dpi),
      "anchor dpi",
    )
    let st = r311_stats(host, "forms screen anchor")
    let origin = st.window_origin_px
    let scale = dpi.to_double() / 96.0
    let client_px_x = 10.0 * scale
    let client_px_y = 20.0 * scale
    // Choose screen DIP whose single scaling lands on origin + client px.
    let screen_dip = r311_rect(
      (origin.0 + client_px_x) * 96.0 / dpi.to_double(),
      (origin.1 + client_px_y) * 96.0 / dpi.to_double(),
      32.0,
      18.0,
    )
    r311_unit(
      host.set_candidate(screen_dip, @ime.ImeCoordSpace::Screen, dpi),
      "screen dpi",
    )
    let d = r311_diag(host, "forms screen")
    let st2 = r311_stats(host, "forms screen")
    r311_check_forms(
      d,
      st2,
      dpi,
      client_px_x,
      client_px_y,
      "screen input dpi=" + dpi.to_string(),
    )
    r311_expect(
      r311_Rect_opt_eq(
        st2.candidate_screen_px,
        origin.0 + client_px_x,
        origin.1 + client_px_y,
        32.0 * scale,
        18.0 * scale,
      ),
      "screen-space candidate px wrong at dpi " + dpi.to_string(),
    )
    r311_expect(
      st2.candidate_apply_space == 2,
      "screen-space input no longer records its input space",
    )
    println(
      "D01_IME_FORM screen dpi=" +
      dpi.to_string() +
      " comp_style=" +
      d.comp_form_style.to_string() +
      " comp=(" +
      d.comp_form_x.to_string() +
      "," +
      d.comp_form_y.to_string() +
      ") cand_style=" +
      d.cand_form_style.to_string() +
      " cand=(" +
      d.cand_form_x.to_string() +
      "," +
      d.cand_form_y.to_string() +
      ")",
    )
  }
  // Candidate events still carry the DIP rectangle and its coordinate space.
  r311_unit(
    host.set_candidate(rect, @ime.ImeCoordSpace::Client, 0),
    "event candidate",
  )
  r311_unit(host.test_start(), "start")
  match host.poll_event() {
    Some(ev) => {
      r311_expect(
        ev.space == @ime.ImeCoordSpace::Client,
        "event space not Client",
      )
      r311_expect(
        r311_Rect_opt_eq(
          Some(
            match ev.candidate {
              Some(r) => r
              None => r311_rect(0.0, 0.0, 0.0, 0.0)
            },
          ),
          rect.x,
          rect.y,
          rect.w,
          rect.h,
        ),
        "event candidate DIP lost",
      )
    }
    None => fail("no Start event after test_start")
  }
  r311_unit(host.destroy_window(), "destroy")
  r311_drain(host)
  let d_end = r311_diag(host, "forms destroy")
  r311_expect(
    d_end.comp_form_called && d_end.cand_form_called,
    "form capture lost",
  )
  r311_expect(
    d_end.imm_set_candidate_last_error == 0 &&
    d_end.imm_set_composition_last_error == 0,
    "IMM candidate/composition last error not clear",
  )
  host.close()
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "forms test")
}

///|
test "ime r311 diag: TSF activation, text store, events, candidate, fallback reported separately" {
  let before = @ime.ime_live_counters()
  // 1. auto without preferring TSF must not touch TSF at all.
  let plain = r311_open(
    @ime.ImeWindowHost::open_hidden_auto(
      "Cairn IME auto imm32", 320.0, 200.0, false,
    ),
    "auto imm32",
  )
  defer plain.close()
  let dp = r311_diag(plain, "auto imm32")
  r311_expect(!dp.tsf_attempted, "auto(prefer_tsf=false) attempted TSF")
  r311_expect(!dp.tsf_activated, "auto(prefer_tsf=false) activated TSF")
  r311_expect(
    dp.auto_select_reason == 1,
    "auto(prefer_tsf=false) reason not IMM32-only",
  )
  r311_expect(
    plain.actual_path() == @ime.ImeBackend::Imm32,
    "auto(path) not IMM32",
  )
  r311_expect(
    !dp.imm32_fallback_used,
    "fallback reported without a TSF attempt",
  )
  plain.close()

  // 2. auto preferring TSF: activation is recorded, but the missing text store
  // makes TSF non-composable, so IMM32 is chosen and reported as fallback.
  let auto = r311_open(
    @ime.ImeWindowHost::open_hidden_auto(
      "Cairn IME auto tsf", 320.0, 200.0, true,
    ),
    "auto tsf",
  )
  defer auto.close()
  let da = r311_diag(auto, "auto tsf")
  println("D01_IME_TSF_REPORT auto " + da.to_string())
  r311_expect(
    da.tsf_attempted && da.tsf_activated,
    "TSF not activated on auto probe",
  )
  r311_expect(
    !da.tsf_text_store_available,
    "TSF claimed a text store without ITfTextStoreACP",
  )
  r311_expect(da.tsf_composition_events == 0, "TSF claimed composition events")
  r311_expect(
    !da.tsf_candidate_positioning,
    "TSF claimed candidate positioning",
  )
  r311_expect(
    da.imm32_fallback_used && da.auto_select_reason == 2,
    "fallback not recorded",
  )
  r311_expect(
    auto.actual_path() == @ime.ImeBackend::Imm32,
    "auto path not IMM32",
  )
  r311_expect(
    auto.backend() == @ime.ImeBackend::Imm32,
    "bridge backend not IMM32",
  )
  // The selected path can really complete a composition.
  r311_unit(auto.test_focus(), "auto focus")
  r311_drain(auto)
  r311_unit(auto.test_start(), "auto start")
  r311_unit(auto.test_update("zhong", 5), "auto update")
  r311_unit(auto.test_commit("中"), "auto commit")
  let events = auto.poll_events()
  let mut committed = ""
  let mut source_ok = true
  for ev in events {
    match ev.outcome.action {
      @ime.ImeAction::Commit(text) => {
        committed += text
        if ev.source != @ime.ImeSource::Imm32 {
          source_ok = false
        }
      }
      _ => ()
    }
  }
  r311_expect(
    committed == "中",
    "auto path did not complete a composition: " + committed,
  )
  r311_expect(source_ok, "auto composition event source is not IMM32")
  r311_unit(auto.destroy_window(), "auto destroy")
  r311_drain(auto)
  auto.close()

  // 3. forced TSF without a real text pipeline must fail explicitly.
  match
    @ime.ImeWindowHost::open_hidden_forced(
      "Cairn IME forced tsf",
      320.0,
      200.0,
      @ime.ImeBackend::Tsf,
    ) {
    Ok(h) => {
      h.close()
      fail("forced TSF succeeded without a text store pipeline")
    }
    Err(e) => {
      println("D01_IME_FORCED_TSF " + e.message())
      r311_expect(
        e.stage == @ime.ImeHostStage::TsfTextStore,
        "forced TSF failed at stage " + e.stage.name(),
      )
      r311_expect(
        e.code == @ime.ime_tsf_text_store_unsupported_code(),
        "forced TSF code is " + e.code.to_string(),
      )
      r311_expect(
        e.is_tsf_unavailable(),
        "forced TSF error not marked TSF-unavailable",
      )
      r311_expect(
        e.message().contains("TSF text store"),
        "forced TSF message does not name the missing text store",
      )
    }
  }
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "TSF report test")
}

///|
test "ime r311 diag: mid-creation failure and invalid arguments leave no leaks" {
  let before = @ime.ime_live_counters()
  // Invalid backend selector is rejected before any native work.
  match
    @ime.ImeWindowHost::open_hidden_forced(
      "Cairn IME bad backend",
      320.0,
      200.0,
      @ime.ImeBackend::None,
    ) {
    Ok(h) => {
      h.close()
      fail("open with ImeBackend::None unexpectedly succeeded")
    }
    Err(e) =>
      r311_expect(
        e.stage == @ime.ImeHostStage::InvalidArgument,
        "bad backend stage: " + e.stage.name(),
      )
  }
  // Invalid size is rejected by the native create before a window exists.
  match
    @ime.ImeWindowHost::open_hidden_auto(
      "Cairn IME bad size", 0.0, 200.0, false,
    ) {
    Ok(h) => {
      h.close()
      fail("open with zero width unexpectedly succeeded")
    }
    Err(e) =>
      r311_expect(
        e.stage == @ime.ImeHostStage::InvalidArgument,
        "bad size stage: " + e.stage.name(),
      )
  }
  // Forced TSF fails after the window and TSF objects were created: the
  // partial window plus TSF manager/doc/context/sink must all be released.
  for _ in 0..<2 {
    match
      @ime.ImeWindowHost::open_hidden_forced(
        "Cairn IME tsf failure",
        320.0,
        200.0,
        @ime.ImeBackend::Tsf,
      ) {
      Ok(h) => {
        h.close()
        fail("forced TSF unexpectedly succeeded")
      }
      Err(e) =>
        r311_expect(
          e.stage == @ime.ImeHostStage::TsfTextStore,
          "mid-creation failure stage: " + e.stage.name(),
        )
    }
    let mid = @ime.ime_live_counters()
    r311_expect_live_same(before, mid, "mid-creation failure")
  }
  let after = @ime.ime_live_counters()
  r311_expect_live_same(before, after, "failure test")
}
