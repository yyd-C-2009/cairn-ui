// R5 background kernel computation: a self-spawned child process runs the
// linked shared kernel and returns the JSON response file, keeping long fits
// and large imports off the UI thread. The child uses the same executable in
// `--kernel-worker` mode; results still flow through parse_kernel_response and
// the document/generation/version stale checks.

///|
pub fn AppRuntime::set_async_compute(self : AppRuntime, enabled : Bool) -> Unit {
  self.async_compute = enabled
}

///|
fn AppRuntime::start_async_compute(self : AppRuntime, gen : Int64) -> Bool {
  let dir = r5_temp_dir()
  if dir == "" {
    return false
  }
  self.compute_serial = self.compute_serial + 1L
  let stem = "\\job_" +
    r5_now_ms().to_string() +
    "_" +
    self.compute_serial.to_string()
  let req_path = dir + stem + "_req.json"
  let resp_path = dir + stem + "_resp.json"
  let req = build_run_request(self.model.doc)
  match @runtime.r4_write_document_file(req_path, req, false, false) {
    Err(_) => return false
    Ok(_) => ()
  }
  let handle = r5_spawn_worker(req_path, resp_path)
  if handle == 0L {
    ignore(r5_remove_file(req_path))
    return false
  }
  self.compute_handle = handle
  self.compute_gen = gen
  self.compute_req_path = req_path
  self.compute_resp_path = resp_path
  self.compute_doc_id = self.model.doc.id
  self.compute_version = self.model.doc.version
  self.model.status = "计算中…"
  self.dirty = true
  true
}

///|
fn AppRuntime::poll_async_compute(self : AppRuntime, _now_ms : Int64) -> Bool {
  if self.compute_handle == 0L {
    return false
  }
  let st = r5_poll_worker(self.compute_handle)
  if st == 0 {
    return false
  }
  let handle = self.compute_handle
  self.compute_handle = 0L
  r5_close_worker(handle)
  let gen = self.compute_gen
  let doc_id = self.compute_doc_id
  let version = self.compute_version
  let req_path = self.compute_req_path
  let resp_path = self.compute_resp_path
  self.compute_req_path = ""
  self.compute_resp_path = ""
  ignore(r5_remove_file(req_path))
  if st != 1 {
    ignore(r5_remove_file(resp_path))
    self.model.running = false
    self.model.banner = "计算失败: 后台内核进程异常退出"
    self.model.status = "计算失败"
    self.dirty = true
    return true
  }
  let res = @runtime.r4_read_document_file(resp_path)
  ignore(r5_remove_file(resp_path))
  match res {
    Ok(f) => {
      let (digits, notation) = self.model.doc.display_options()
      match parse_kernel_response(f.text, digits, notation, doc_id, version) {
        Ok(outcome) => self.finish_compute(outcome, gen)
        Err(e) => {
          self.model.running = false
          self.model.banner = "计算失败: " + e
          self.model.status = "计算失败"
          self.dirty = true
        }
      }
    }
    Err(e) => {
      self.model.running = false
      self.model.banner = "计算失败: 读取后台结果失败: " + e
      self.model.status = "计算失败"
      self.dirty = true
    }
  }
  true
}

///|
fn AppRuntime::shutdown_async_compute(self : AppRuntime) -> Unit {
  if self.compute_handle != 0L {
    r5_terminate_worker(self.compute_handle)
    r5_close_worker(self.compute_handle)
    self.compute_handle = 0L
  }
  if self.compute_req_path != "" {
    ignore(r5_remove_file(self.compute_req_path))
    self.compute_req_path = ""
  }
  if self.compute_resp_path != "" {
    ignore(r5_remove_file(self.compute_resp_path))
    self.compute_resp_path = ""
  }
}
