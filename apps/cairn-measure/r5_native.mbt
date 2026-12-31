// Native path/window helpers for the R5 application.

///|
extern "C" fn r5_exe_dir_ffi() -> Bytes = "cairn_r5_exe_dir"

///|
extern "C" fn r5_app_data_dir_ffi() -> Bytes = "cairn_r5_app_data_dir"

///|
#borrow(rel)
extern "C" fn r5_find_resource_ffi(rel : Bytes, rel_len : Int32) -> Bytes = "cairn_r5_find_resource"

///|
#borrow(out4)
extern "C" fn r5_window_rect_ffi(hwnd : Int64, out4 : FixedArray[Int64]) -> Int32 = "cairn_r5_window_rect"

///|
extern "C" fn r5_set_window_pos_ffi(
  hwnd : Int64,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  maximized : Int32,
) -> Int32 = "cairn_r5_set_window_pos"

///|
extern "C" fn r5_is_maximized_ffi(hwnd : Int64) -> Int32 = "cairn_r5_is_maximized"

///|
pub fn r5_exe_dir() -> String {
  @utf8.decode_lossy(r5_exe_dir_ffi())
}

///|
pub fn r5_app_data_dir() -> String {
  @utf8.decode_lossy(r5_app_data_dir_ffi())
}

///|
pub fn r5_find_resource(relative_path : String) -> String {
  let rel = @utf8.encode(relative_path)
  let out = r5_find_resource_ffi(rel, rel.length())
  @utf8.decode_lossy(out)
}

///|
pub fn r5_window_rect(hwnd : UInt64) -> (Int32, Int32, Int32, Int32)? {
  let out : FixedArray[Int64] = FixedArray::make(4, 0L)
  if r5_window_rect_ffi(hwnd.to_int64(), out) == 1 {
    Some((out[0].to_int(), out[1].to_int(), out[2].to_int(), out[3].to_int()))
  } else {
    None
  }
}

///|
pub fn r5_set_window_pos(
  hwnd : UInt64,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
  maximized : Bool,
) -> Unit {
  ignore(
    r5_set_window_pos_ffi(
      hwnd.to_int64(), x, y, w, h, if maximized { 1 } else { 0 },
    ),
  )
}

///|
pub fn r5_is_maximized(hwnd : UInt64) -> Bool {
  r5_is_maximized_ffi(hwnd.to_int64()) != 0
}

///|
#borrow(title, text)
extern "C" fn r5_confirm_ffi(
  title : Bytes,
  title_len : Int32,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "cairn_r5_confirm"

///|
pub fn confirm_message(title : String, text : String) -> Bool {
  let t = @utf8.encode(title)
  let b = @utf8.encode(text)
  r5_confirm_ffi(t, t.length(), b, b.length()) != 0
}

///|
extern "C" fn r5_sleep_ms_ffi(ms : Int32) -> Unit = "cairn_r5_sleep_ms"

///|
pub fn r5_sleep_ms(ms : Int32) -> Unit {
  r5_sleep_ms_ffi(ms)
}

///|
#borrow(msg)
extern "C" fn r5_debug_log_ffi(msg : Bytes, len : Int32) -> Unit = "cairn_r5_debug_log"

///|
pub fn r5_debug_log(msg : String) -> Unit {
  let b = @utf8.encode(msg)
  r5_debug_log_ffi(b, b.length())
}
///|
extern "C" fn r5_temp_dir_ffi() -> Bytes = "cairn_r5_temp_dir"

///|
#borrow(req_path, resp_path)
extern "C" fn r5_spawn_worker_ffi(
  req_path : Bytes,
  req_len : Int32,
  resp_path : Bytes,
  resp_len : Int32,
) -> Int64 = "cairn_r5_spawn_worker"

///|
extern "C" fn r5_poll_worker_ffi(handle : Int64) -> Int32 = "cairn_r5_poll_worker"

///|
extern "C" fn r5_close_worker_ffi(handle : Int64) -> Unit = "cairn_r5_close_worker"

///|
extern "C" fn r5_terminate_worker_ffi(handle : Int64) -> Unit = "cairn_r5_terminate_worker"

///|
#borrow(path)
extern "C" fn r5_remove_file_ffi(path : Bytes, len : Int32) -> Int32 = "cairn_r5_remove_file"

///|
pub fn r5_temp_dir() -> String {
  @utf8.decode_lossy(r5_temp_dir_ffi())
}

///|
pub fn r5_spawn_worker(req_path : String, resp_path : String) -> Int64 {
  let a = @utf8.encode(req_path)
  let b = @utf8.encode(resp_path)
  r5_spawn_worker_ffi(a, a.length(), b, b.length())
}

///|
pub fn r5_poll_worker(handle : Int64) -> Int32 {
  r5_poll_worker_ffi(handle)
}

///|
pub fn r5_close_worker(handle : Int64) -> Unit {
  r5_close_worker_ffi(handle)
}

///|
pub fn r5_terminate_worker(handle : Int64) -> Unit {
  r5_terminate_worker_ffi(handle)
}

///|
pub fn r5_remove_file(path : String) -> Int32 {
  let b = @utf8.encode(path)
  r5_remove_file_ffi(b, b.length())
}

///|
#borrow(path)
extern "C" fn r5_mkdir_ffi(path : Bytes, len : Int32) -> Int32 = "cairn_r5_mkdir"

///|
#borrow(path)
extern "C" fn r5_file_size_ffi(path : Bytes, len : Int32) -> Int64 = "cairn_r5_file_size"

///|
#borrow(path, data)
extern "C" fn r5_write_bytes_ffi(
  path : Bytes,
  plen : Int32,
  data : Bytes,
  dlen : Int32,
) -> Int32 = "cairn_r5_write_bytes"

///|
#borrow(prog, args, cwd)
extern "C" fn r5_run_program_ffi(
  prog : Bytes,
  plen : Int32,
  args : Bytes,
  alen : Int32,
  cwd : Bytes,
  clen : Int32,
  timeout_ms : Int32,
) -> Int32 = "cairn_r5_run_program"

///|
pub fn r5_mkdir(path : String) -> Bool {
  let b = @utf8.encode(path)
  r5_mkdir_ffi(b, b.length()) != 0
}

///|
pub fn r5_file_size(path : String) -> Int64 {
  let b = @utf8.encode(path)
  r5_file_size_ffi(b, b.length())
}

///|
pub fn r5_write_bytes(path : String, data : Bytes) -> Bool {
  let p = @utf8.encode(path)
  r5_write_bytes_ffi(p, p.length(), data, data.length()) != 0
}

///|
pub fn r5_run_program(
  program : String,
  args : String,
  cwd : String,
  timeout_ms : Int32,
) -> Int32 {
  let p = @utf8.encode(program)
  let a = @utf8.encode(args)
  let c = @utf8.encode(cwd)
  r5_run_program_ffi(p, p.length(), a, a.length(), c, c.length(), timeout_ms)
}
