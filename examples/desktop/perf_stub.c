#include <moonbit.h>
#include <stdint.h>

#ifdef _WIN32
#include <windows.h>

MOONBIT_FFI_EXPORT
int64_t cairn_example_process_cpu_us(void) {
  FILETIME creation, exit_time, kernel_time, user_time;
  if (!GetProcessTimes(
        GetCurrentProcess(),
        &creation,
        &exit_time,
        &kernel_time,
        &user_time)) {
    return -1;
  }
  ULARGE_INTEGER kernel;
  ULARGE_INTEGER user;
  kernel.LowPart = kernel_time.dwLowDateTime;
  kernel.HighPart = kernel_time.dwHighDateTime;
  user.LowPart = user_time.dwLowDateTime;
  user.HighPart = user_time.dwHighDateTime;
  return (int64_t)((kernel.QuadPart + user.QuadPart) / 10LL);
}

#else

MOONBIT_FFI_EXPORT
int64_t cairn_example_process_cpu_us(void) {
  return -1;
}

#endif
