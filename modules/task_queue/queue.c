/*
 * Task queue native bounded task queue.
 *
 * All worker-thread state lives in C heap memory. MoonBit heap pointers are
 * only borrowed during synchronous FFI calls and are copied into or out of
 * owned native byte buffers before control returns to MoonBit.
 */

#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
#else
#include <errno.h>
#include <pthread.h>
#include <time.h>
#endif

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <moonbit.h>

#ifdef _WIN32

typedef SRWLOCK cairn_task_mutex_t;
typedef CONDITION_VARIABLE cairn_task_cond_t;
typedef HANDLE cairn_task_thread_t;

static void cairn_task_mutex_init(cairn_task_mutex_t *m) { InitializeSRWLock(m); }
static void cairn_task_mutex_destroy(cairn_task_mutex_t *m) { (void)m; }
static void cairn_task_mutex_lock(cairn_task_mutex_t *m) { AcquireSRWLockExclusive(m); }
static void cairn_task_mutex_unlock(cairn_task_mutex_t *m) { ReleaseSRWLockExclusive(m); }

static void cairn_task_cond_init(cairn_task_cond_t *c) { InitializeConditionVariable(c); }
static void cairn_task_cond_destroy(cairn_task_cond_t *c) { (void)c; }
static void cairn_task_cond_wait(cairn_task_cond_t *c, cairn_task_mutex_t *m) {
  SleepConditionVariableSRW(c, m, INFINITE, 0);
}
static void cairn_task_cond_timedwait_ms(cairn_task_cond_t *c, cairn_task_mutex_t *m, int32_t ms) {
  if (ms < 0) {
    ms = 0;
  }
  SleepConditionVariableSRW(c, m, (DWORD)ms, 0);
}
static void cairn_task_cond_broadcast(cairn_task_cond_t *c) { WakeAllConditionVariable(c); }

#define CAIRN_TASK_THREAD_RET DWORD WINAPI
#define CAIRN_TASK_THREAD_ARG LPVOID
#define CAIRN_TASK_THREAD_RETURN return 0;
typedef DWORD(WINAPI *cairn_task_thread_entry_t)(LPVOID);

static int cairn_task_thread_create(cairn_task_thread_t *t, cairn_task_thread_entry_t fn, void *arg) {
  HANDLE h = CreateThread(NULL, 0, fn, arg, 0, NULL);
  if (h == NULL) {
    return -1;
  }
  *t = h;
  return 0;
}
static void cairn_task_thread_join(cairn_task_thread_t t) {
  WaitForSingleObject(t, INFINITE);
  CloseHandle(t);
}
static void cairn_task_sleep_ms(int32_t ms) {
  if (ms > 0) {
    Sleep((DWORD)ms);
  }
}

#else

typedef pthread_mutex_t cairn_task_mutex_t;
typedef pthread_cond_t cairn_task_cond_t;
typedef pthread_t cairn_task_thread_t;

static void cairn_task_mutex_init(cairn_task_mutex_t *m) { pthread_mutex_init(m, NULL); }
static void cairn_task_mutex_destroy(cairn_task_mutex_t *m) { pthread_mutex_destroy(m); }
static void cairn_task_mutex_lock(cairn_task_mutex_t *m) { pthread_mutex_lock(m); }
static void cairn_task_mutex_unlock(cairn_task_mutex_t *m) { pthread_mutex_unlock(m); }

static void cairn_task_cond_init(cairn_task_cond_t *c) { pthread_cond_init(c, NULL); }
static void cairn_task_cond_destroy(cairn_task_cond_t *c) { pthread_cond_destroy(c); }
static void cairn_task_cond_wait(cairn_task_cond_t *c, cairn_task_mutex_t *m) {
  pthread_cond_wait(c, m);
}
static void cairn_task_cond_timedwait_ms(cairn_task_cond_t *c, cairn_task_mutex_t *m, int32_t ms) {
  if (ms < 0) {
    ms = 0;
  }
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  ts.tv_sec += ms / 1000;
  ts.tv_nsec += (long)(ms % 1000) * 1000000L;
  if (ts.tv_nsec >= 1000000000L) {
    ts.tv_sec += 1;
    ts.tv_nsec -= 1000000000L;
  }
  pthread_cond_timedwait(c, m, &ts);
}
static void cairn_task_cond_broadcast(cairn_task_cond_t *c) { pthread_cond_broadcast(c); }

#define CAIRN_TASK_THREAD_RET void *
#define CAIRN_TASK_THREAD_ARG void *
#define CAIRN_TASK_THREAD_RETURN return NULL;
typedef void *(*cairn_task_thread_entry_t)(void *);

static int cairn_task_thread_create(cairn_task_thread_t *t, cairn_task_thread_entry_t fn, void *arg) {
  return pthread_create(t, NULL, fn, arg);
}
static void cairn_task_thread_join(cairn_task_thread_t t) { pthread_join(t, NULL); }
static void cairn_task_sleep_ms(int32_t ms) {
  if (ms > 0) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
  }
}

#endif

static int64_t cairn_task_monotonic_us_impl(void) {
#ifdef _WIN32
  LARGE_INTEGER freq;
  LARGE_INTEGER counter;
  if (!QueryPerformanceFrequency(&freq) || freq.QuadPart <= 0) {
    return 0;
  }
  QueryPerformanceCounter(&counter);
  int64_t f = (int64_t)freq.QuadPart;
  int64_t c = (int64_t)counter.QuadPart;
  return (c / f) * 1000000LL + ((c % f) * 1000000LL) / f;
#else
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t)ts.tv_sec * 1000000LL + (int64_t)(ts.tv_nsec / 1000L);
#endif
}

static uint64_t cairn_task_fnv1a64_impl(const uint8_t *data, int32_t len) {
  uint64_t h = 14695981039346656037ULL;
  for (int32_t i = 0; i < len; i++) {
    h ^= (uint64_t)data[i];
    h *= 1099511628211ULL;
  }
  return h;
}

#define TaskQueue_OK 0
#define CAIRN_TASK_ERR_INVALID (-1)
#define CAIRN_TASK_ERR_CLOSED (-2)
#define CAIRN_TASK_ERR_FULL (-3)
#define CAIRN_TASK_ERR_OOM (-4)
#define CAIRN_TASK_ERR_SEQ (-5)
#define CAIRN_TASK_ERR_TIMEOUT (-6)

typedef struct Task {
  int64_t id;
  int64_t frame_seq; /* 0 for a normal task, >0 for a latest-frame task */
  int64_t delay_us;
  uint8_t *payload;
  int32_t payload_len;
  int32_t cancelled;
  int32_t replaced;
  int32_t terminal_counted;
  struct Task *next;
} Task;

typedef struct Completion {
  int64_t task_id;
  int64_t frame_seq;
  int32_t status; /* 0 = Succeeded, 1 = Cancelled */
  uint64_t checksum;
  int64_t finished_us;
  uint8_t *payload;
  int32_t payload_len;
  struct Completion *next;
} Completion;

typedef struct Worker {
  struct TaskQueue *queue;
  cairn_task_thread_t thread;
  Task *current;
  int32_t started;
} Worker;

typedef struct TaskQueue {
  cairn_task_mutex_t lock;
  cairn_task_cond_t cv;
  int32_t capacity;
  int32_t comp_capacity;
  int32_t worker_count;
  int32_t pending_count;
  int32_t running_count;
  int32_t comp_count;
  int32_t closing;
  int32_t workers_joined;
  int64_t next_task_id;
  int64_t last_frame_seq;
  int64_t submitted;
  int64_t completed;
  int64_t cancelled;
  int64_t replaced;
  int64_t failed;
  int64_t full_rejects;
  int64_t held_bytes;
  Task *head;
  Task *tail;
  Task *latest_pending;
  Completion *comp_head;
  Completion *comp_tail;
  Worker *workers;
} TaskQueue;

static TaskQueue *cairn_task_get_queue(int64_t handle) {
  if (handle <= 0) {
    return NULL;
  }
  return (TaskQueue *)(intptr_t)handle;
}

static Completion *cairn_task_get_completion(int64_t handle) {
  if (handle <= 0) {
    return NULL;
  }
  return (Completion *)(intptr_t)handle;
}

static Task *cairn_task_alloc_task(const uint8_t *src, int32_t len, int64_t delay_us,
                            int64_t frame_seq) {
  Task *t = (Task *)calloc(1, sizeof(Task));
  if (!t) {
    return NULL;
  }
  if (len > 0) {
    t->payload = (uint8_t *)malloc((size_t)len);
    if (!t->payload) {
      free(t);
      return NULL;
    }
    if (src) {
      memcpy(t->payload, src, (size_t)len);
    }
  }
  t->payload_len = len;
  t->delay_us = delay_us;
  t->frame_seq = frame_seq;
  return t;
}

static void cairn_task_discard_unowned_task(Task *t) {
  if (!t) {
    return;
  }
  if (t->payload) {
    free(t->payload);
  }
  free(t);
}

static void cairn_task_discard_counted_task_locked(TaskQueue *q, Task *t) {
  if (!t) {
    return;
  }
  if (t->payload) {
    free(t->payload);
  }
  q->held_bytes -= (int64_t)t->payload_len;
  if (q->held_bytes < 0) {
    q->held_bytes = 0;
  }
  free(t);
}

static void cairn_task_enqueue_normal_locked(TaskQueue *q, Task *t) {
  t->id = q->next_task_id++;
  t->next = NULL;
  if (q->tail) {
    q->tail->next = t;
  } else {
    q->head = t;
  }
  q->tail = t;
  q->pending_count++;
  q->held_bytes += (int64_t)t->payload_len;
  q->submitted++;
}

static Task *cairn_task_pop_next_locked(TaskQueue *q) {
  Task *t = q->latest_pending;
  if (t) {
    q->latest_pending = NULL;
    q->pending_count--;
    cairn_task_cond_broadcast(&q->cv);
    return t;
  }
  t = q->head;
  if (t) {
    q->head = t->next;
    if (!q->head) {
      q->tail = NULL;
    }
    t->next = NULL;
    q->pending_count--;
    cairn_task_cond_broadcast(&q->cv);
    return t;
  }
  return NULL;
}

static Completion *cairn_task_pop_completion_locked(TaskQueue *q) {
  Completion *c = q->comp_head;
  if (!c) {
    return NULL;
  }
  q->comp_head = c->next;
  if (!q->comp_head) {
    q->comp_tail = NULL;
  }
  c->next = NULL;
  q->comp_count--;
  q->held_bytes -= (int64_t)c->payload_len;
  if (q->held_bytes < 0) {
    q->held_bytes = 0;
  }
  return c;
}

static void cairn_task_shutdown_locked(TaskQueue *q) {
  q->closing = 1;

  Task *t = q->head;
  while (t) {
    Task *next = t->next;
    if (!t->terminal_counted) {
      t->terminal_counted = 1;
      q->failed++;
    }
    cairn_task_discard_counted_task_locked(q, t);
    t = next;
  }
  q->head = NULL;
  q->tail = NULL;

  if (q->latest_pending) {
    if (!q->latest_pending->terminal_counted) {
      q->latest_pending->terminal_counted = 1;
      q->failed++;
    }
    cairn_task_discard_counted_task_locked(q, q->latest_pending);
    q->latest_pending = NULL;
  }
  q->pending_count = 0;

  for (int32_t i = 0; i < q->worker_count; i++) {
    if (q->workers[i].current) {
      q->workers[i].current->cancelled = 1;
    }
  }
  cairn_task_cond_broadcast(&q->cv);
}

static CAIRN_TASK_THREAD_RET cairn_task_worker_entry(CAIRN_TASK_THREAD_ARG arg) {
  Worker *w = (Worker *)arg;
  TaskQueue *q = w->queue;

  for (;;) {
    cairn_task_mutex_lock(&q->lock);
    while (!q->closing && q->pending_count == 0) {
      cairn_task_cond_wait(&q->cv, &q->lock);
    }
    if (q->closing) {
      cairn_task_mutex_unlock(&q->lock);
      break;
    }
    Task *t = cairn_task_pop_next_locked(q);
    if (!t) {
      cairn_task_mutex_unlock(&q->lock);
      continue;
    }
    w->current = t;
    q->running_count++;
    cairn_task_mutex_unlock(&q->lock);

    int64_t start_us = cairn_task_monotonic_us_impl();
    int cancelled = 0;
    int closing = 0;
    cairn_task_mutex_lock(&q->lock);
    for (;;) {
      if (q->closing) {
        closing = 1;
        break;
      }
      if (t->cancelled) {
        cancelled = 1;
        break;
      }
      if (t->delay_us <= 0) {
        break;
      }
      int64_t elapsed = cairn_task_monotonic_us_impl() - start_us;
      if (elapsed >= t->delay_us) {
        break;
      }
      int64_t rem_us = t->delay_us - elapsed;
      int64_t wait_ms = (rem_us + 999) / 1000;
      if (wait_ms < 1) {
        wait_ms = 1;
      }
      if (wait_ms > 20) {
        wait_ms = 20;
      }
      cairn_task_cond_timedwait_ms(&q->cv, &q->lock, (int32_t)wait_ms);
    }
    if (!closing && t->cancelled) {
      cancelled = 1;
    }
    cairn_task_mutex_unlock(&q->lock);

    if (closing) {
      cairn_task_mutex_lock(&q->lock);
      w->current = NULL;
      q->running_count--;
      if (!t->terminal_counted) {
        t->terminal_counted = 1;
        if (t->replaced) {
        } else if (t->cancelled) {
          q->cancelled++;
        } else {
          q->failed++;
        }
      }
      cairn_task_discard_counted_task_locked(q, t);
      cairn_task_mutex_unlock(&q->lock);
      continue;
    }

    uint64_t checksum = cairn_task_fnv1a64_impl(t->payload, t->payload_len);

    cairn_task_mutex_lock(&q->lock);
    if (t->cancelled) {
      cancelled = 1;
    }
    if (q->closing) {
      w->current = NULL;
      q->running_count--;
      cairn_task_discard_counted_task_locked(q, t);
      cairn_task_mutex_unlock(&q->lock);
      continue;
    }

    /* Work is finished; from this point cancellation only affects reporting
       of a completion that is already ready. */
    w->current = NULL;
    q->running_count--;

    Completion *c = (Completion *)calloc(1, sizeof(Completion));
    if (!c) {
      if (!t->terminal_counted) {
        t->terminal_counted = 1;
        if (!t->replaced) {
          q->failed++;
        }
      }
      cairn_task_discard_counted_task_locked(q, t);
      cairn_task_mutex_unlock(&q->lock);
      continue;
    }
    c->task_id = t->id;
    c->frame_seq = t->frame_seq;
    c->status = cancelled ? 1 : 0;
    c->checksum = checksum;
    c->finished_us = cairn_task_monotonic_us_impl();
    c->payload = t->payload;
    c->payload_len = t->payload_len;
    int32_t was_counted = t->terminal_counted;
    int32_t was_replaced = t->replaced;
    /* Ownership of the payload bytes moves from Task to Completion. */
    free(t);

    while (q->comp_count >= q->comp_capacity && !q->closing) {
      cairn_task_cond_wait(&q->cv, &q->lock);
    }
    if (q->closing) {
      if (!was_counted) {
        if (!was_replaced) {
          if (cancelled) {
            q->cancelled++;
          } else {
            q->failed++;
          }
        }
      }
      if (c->payload) {
        free(c->payload);
      }
      q->held_bytes -= (int64_t)c->payload_len;
      if (q->held_bytes < 0) {
        q->held_bytes = 0;
      }
      free(c);
      cairn_task_mutex_unlock(&q->lock);
      continue;
    }

    c->next = NULL;
    if (q->comp_tail) {
      q->comp_tail->next = c;
    } else {
      q->comp_head = c;
    }
    q->comp_tail = c;
    q->comp_count++;
    if (!was_counted && !was_replaced) {
      if (cancelled) {
        q->cancelled++;
      } else {
        q->completed++;
      }
    }
    cairn_task_cond_broadcast(&q->cv);
    cairn_task_mutex_unlock(&q->lock);
  }

  CAIRN_TASK_THREAD_RETURN
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_monotonic_us(void) { return cairn_task_monotonic_us_impl(); }

MOONBIT_FFI_EXPORT
void cairn_task_sleep_us(int64_t us) {
  if (us <= 0) {
    return;
  }
  int64_t ms = (us + 999) / 1000;
  if (ms > 2147483647LL) {
    ms = 2147483647LL;
  }
  cairn_task_sleep_ms((int32_t)ms);
}

MOONBIT_FFI_EXPORT
uint64_t cairn_task_checksum64(moonbit_bytes_t data, int32_t len) {
  if (len < 0 || !data || len > Moonbit_array_length(data)) {
    return 0;
  }
  return cairn_task_fnv1a64_impl((const uint8_t *)data, len);
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_new(int32_t capacity, int32_t worker_count) {
  if (capacity <= 0 || worker_count <= 0 || worker_count > 64 ||
      capacity > 1000000) {
    return 0;
  }
  TaskQueue *q = (TaskQueue *)calloc(1, sizeof(TaskQueue));
  if (!q) {
    return 0;
  }
  q->capacity = capacity;
  int64_t comp_cap = (int64_t)capacity + (int64_t)worker_count;
  if (comp_cap > 2000000) {
    comp_cap = 2000000;
  }
  q->comp_capacity = (int32_t)comp_cap;
  q->worker_count = worker_count;
  q->next_task_id = 1;
  q->last_frame_seq = 0;
  cairn_task_mutex_init(&q->lock);
  cairn_task_cond_init(&q->cv);
  q->workers = (Worker *)calloc((size_t)worker_count, sizeof(Worker));
  if (!q->workers) {
    cairn_task_cond_destroy(&q->cv);
    cairn_task_mutex_destroy(&q->lock);
    free(q);
    return 0;
  }
  for (int32_t i = 0; i < worker_count; i++) {
    q->workers[i].queue = q;
    q->workers[i].current = NULL;
    q->workers[i].started = 0;
    if (cairn_task_thread_create(&q->workers[i].thread, cairn_task_worker_entry,
                          &q->workers[i]) != 0) {
      cairn_task_mutex_lock(&q->lock);
      cairn_task_shutdown_locked(q);
      cairn_task_mutex_unlock(&q->lock);
      for (int32_t j = 0; j < i; j++) {
        if (q->workers[j].started) {
          cairn_task_thread_join(q->workers[j].thread);
        }
      }
      free(q->workers);
      cairn_task_cond_destroy(&q->cv);
      cairn_task_mutex_destroy(&q->lock);
      free(q);
      return 0;
    }
    q->workers[i].started = 1;
  }
  return (int64_t)(intptr_t)q;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_submit(int64_t handle, moonbit_bytes_t payload, int32_t len,
                         int64_t delay_us) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q || delay_us < 0 || len < 0 || !payload ||
      len > Moonbit_array_length(payload)) {
    return CAIRN_TASK_ERR_INVALID;
  }
  Task *t = cairn_task_alloc_task((const uint8_t *)payload, len, delay_us, 0);
  if (!t) {
    return CAIRN_TASK_ERR_OOM;
  }
  cairn_task_mutex_lock(&q->lock);
  if (q->closing) {
    cairn_task_mutex_unlock(&q->lock);
    cairn_task_discard_unowned_task(t);
    return CAIRN_TASK_ERR_CLOSED;
  }
  if (q->pending_count >= q->capacity) {
    q->full_rejects++;
    cairn_task_mutex_unlock(&q->lock);
    cairn_task_discard_unowned_task(t);
    return CAIRN_TASK_ERR_FULL;
  }
  cairn_task_enqueue_normal_locked(q, t);
  int64_t id = t->id;
  cairn_task_cond_broadcast(&q->cv);
  cairn_task_mutex_unlock(&q->lock);
  return id;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_submit_wait(int64_t handle, moonbit_bytes_t payload,
                              int32_t len, int64_t delay_us,
                              int64_t timeout_us) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q || delay_us < 0 || len < 0 || !payload ||
      len > Moonbit_array_length(payload)) {
    return CAIRN_TASK_ERR_INVALID;
  }
  Task *t = cairn_task_alloc_task((const uint8_t *)payload, len, delay_us, 0);
  if (!t) {
    return CAIRN_TASK_ERR_OOM;
  }
  int64_t deadline =
      timeout_us > 0 ? cairn_task_monotonic_us_impl() + timeout_us : 0;
  cairn_task_mutex_lock(&q->lock);
  for (;;) {
    if (q->closing) {
      cairn_task_mutex_unlock(&q->lock);
      cairn_task_discard_unowned_task(t);
      return CAIRN_TASK_ERR_CLOSED;
    }
    if (q->pending_count < q->capacity) {
      break;
    }
    if (timeout_us == 0) {
      q->full_rejects++;
      cairn_task_mutex_unlock(&q->lock);
      cairn_task_discard_unowned_task(t);
      return CAIRN_TASK_ERR_FULL;
    }
    if (timeout_us > 0) {
      int64_t now = cairn_task_monotonic_us_impl();
      if (now >= deadline) {
        q->full_rejects++;
        cairn_task_mutex_unlock(&q->lock);
        cairn_task_discard_unowned_task(t);
        return CAIRN_TASK_ERR_TIMEOUT;
      }
      int64_t rem_us = deadline - now;
      int64_t wait_ms = (rem_us + 999) / 1000;
      if (wait_ms < 1) {
        wait_ms = 1;
      }
      if (wait_ms > 1000) {
        wait_ms = 1000;
      }
      cairn_task_cond_timedwait_ms(&q->cv, &q->lock, (int32_t)wait_ms);
    } else {
      cairn_task_cond_wait(&q->cv, &q->lock);
    }
  }
  cairn_task_enqueue_normal_locked(q, t);
  int64_t id = t->id;
  cairn_task_cond_broadcast(&q->cv);
  cairn_task_mutex_unlock(&q->lock);
  return id;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_submit_latest(int64_t handle, int64_t frame_seq,
                                moonbit_bytes_t payload, int32_t len,
                                int64_t delay_us) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q || delay_us < 0 || len < 0 || !payload ||
      len > Moonbit_array_length(payload)) {
    return CAIRN_TASK_ERR_INVALID;
  }
  if (frame_seq <= 0) {
    return CAIRN_TASK_ERR_SEQ;
  }
  Task *t = cairn_task_alloc_task((const uint8_t *)payload, len, delay_us, frame_seq);
  if (!t) {
    return CAIRN_TASK_ERR_OOM;
  }
  cairn_task_mutex_lock(&q->lock);
  if (q->closing) {
    cairn_task_mutex_unlock(&q->lock);
    cairn_task_discard_unowned_task(t);
    return CAIRN_TASK_ERR_CLOSED;
  }
  if (frame_seq <= q->last_frame_seq) {
    cairn_task_mutex_unlock(&q->lock);
    cairn_task_discard_unowned_task(t);
    return CAIRN_TASK_ERR_SEQ;
  }
  int has_old_pending = q->latest_pending != NULL;
  int occupancy = q->pending_count - (has_old_pending ? 1 : 0);
  if (occupancy >= q->capacity) {
    q->full_rejects++;
    cairn_task_mutex_unlock(&q->lock);
    cairn_task_discard_unowned_task(t);
    return CAIRN_TASK_ERR_FULL;
  }

  q->last_frame_seq = frame_seq;

  if (q->latest_pending) {
    Task *old = q->latest_pending;
    q->latest_pending = NULL;
    q->pending_count--;
    if (!old->terminal_counted) {
      old->terminal_counted = 1;
      q->replaced++;
    }
    cairn_task_discard_counted_task_locked(q, old);
  }

  /* Supersede stale in-flight latest-frame work, if any. */
  for (int32_t i = 0; i < q->worker_count; i++) {
    Task *cur = q->workers[i].current;
    if (cur && cur->frame_seq > 0 && cur->frame_seq < frame_seq &&
        !cur->cancelled) {
      cur->cancelled = 1;
      if (!cur->terminal_counted) {
        cur->terminal_counted = 1;
        cur->replaced = 1;
        q->replaced++;
      }
    }
  }

  t->id = q->next_task_id++;
  q->latest_pending = t;
  q->pending_count++;
  q->held_bytes += (int64_t)t->payload_len;
  q->submitted++;
  int64_t id = t->id;
  cairn_task_cond_broadcast(&q->cv);
  cairn_task_mutex_unlock(&q->lock);
  return id;
}

MOONBIT_FFI_EXPORT
int32_t cairn_task_queue_cancel(int64_t handle, int64_t task_id) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q || task_id <= 0) {
    return CAIRN_TASK_ERR_INVALID;
  }
  cairn_task_mutex_lock(&q->lock);
  if (q->latest_pending && q->latest_pending->id == task_id) {
    Task *t = q->latest_pending;
    q->latest_pending = NULL;
    q->pending_count--;
    q->cancelled++;
    cairn_task_discard_counted_task_locked(q, t);
    cairn_task_cond_broadcast(&q->cv);
    cairn_task_mutex_unlock(&q->lock);
    return 1;
  }
  Task *prev = NULL;
  Task *cur = q->head;
  while (cur) {
    if (cur->id == task_id) {
      if (prev) {
        prev->next = cur->next;
      } else {
        q->head = cur->next;
      }
      if (q->tail == cur) {
        q->tail = prev;
      }
      q->pending_count--;
      q->cancelled++;
      cairn_task_discard_counted_task_locked(q, cur);
      cairn_task_cond_broadcast(&q->cv);
      cairn_task_mutex_unlock(&q->lock);
      return 1;
    }
    prev = cur;
    cur = cur->next;
  }
  for (int32_t i = 0; i < q->worker_count; i++) {
    Task *t = q->workers[i].current;
    if (t && t->id == task_id) {
      t->cancelled = 1;
      cairn_task_cond_broadcast(&q->cv);
      cairn_task_mutex_unlock(&q->lock);
      return 2;
    }
  }
  cairn_task_mutex_unlock(&q->lock);
  return 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_pull_completion(int64_t handle) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q) {
    return 0;
  }
  cairn_task_mutex_lock(&q->lock);
  Completion *c = cairn_task_pop_completion_locked(q);
  if (c) {
    cairn_task_cond_broadcast(&q->cv);
  }
  cairn_task_mutex_unlock(&q->lock);
  if (!c) {
    return 0;
  }
  return (int64_t)(intptr_t)c;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_wait_completion(int64_t handle, int64_t timeout_us) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q) {
    return CAIRN_TASK_ERR_INVALID;
  }
  int64_t deadline =
      timeout_us > 0 ? cairn_task_monotonic_us_impl() + timeout_us : 0;
  cairn_task_mutex_lock(&q->lock);
  for (;;) {
    Completion *c = cairn_task_pop_completion_locked(q);
    if (c) {
      cairn_task_cond_broadcast(&q->cv);
      cairn_task_mutex_unlock(&q->lock);
      return (int64_t)(intptr_t)c;
    }
    if (q->closing) {
      cairn_task_mutex_unlock(&q->lock);
      return CAIRN_TASK_ERR_CLOSED;
    }
    if (timeout_us == 0) {
      cairn_task_mutex_unlock(&q->lock);
      return 0;
    }
    if (timeout_us > 0) {
      int64_t now = cairn_task_monotonic_us_impl();
      if (now >= deadline) {
        cairn_task_mutex_unlock(&q->lock);
        return 0;
      }
      int64_t rem_us = deadline - now;
      int64_t wait_ms = (rem_us + 999) / 1000;
      if (wait_ms < 1) {
        wait_ms = 1;
      }
      if (wait_ms > 1000) {
        wait_ms = 1000;
      }
      cairn_task_cond_timedwait_ms(&q->cv, &q->lock, (int32_t)wait_ms);
    } else {
      cairn_task_cond_wait(&q->cv, &q->lock);
    }
  }
}

MOONBIT_FFI_EXPORT
void cairn_task_queue_shutdown(int64_t handle) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q) {
    return;
  }
  cairn_task_mutex_lock(&q->lock);
  cairn_task_shutdown_locked(q);
  int should_join = q->workers_joined == 0;
  if (should_join) {
    q->workers_joined = 2;
  }
  cairn_task_mutex_unlock(&q->lock);
  if (should_join) {
    for (int32_t i = 0; i < q->worker_count; i++) {
      if (q->workers[i].started) {
        cairn_task_thread_join(q->workers[i].thread);
      }
    }
    cairn_task_mutex_lock(&q->lock);
    q->workers_joined = 1;
    cairn_task_cond_broadcast(&q->cv);
    cairn_task_mutex_unlock(&q->lock);
  }
}

MOONBIT_FFI_EXPORT
void cairn_task_queue_release(int64_t handle) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q) {
    return;
  }
  cairn_task_queue_shutdown(handle);
  cairn_task_mutex_lock(&q->lock);
  Completion *c = q->comp_head;
  while (c) {
    Completion *next = c->next;
    if (c->payload) {
      free(c->payload);
    }
    free(c);
    c = next;
  }
  q->comp_head = NULL;
  q->comp_tail = NULL;
  q->comp_count = 0;
  q->held_bytes = 0;
  cairn_task_mutex_unlock(&q->lock);
  free(q->workers);
  cairn_task_cond_destroy(&q->cv);
  cairn_task_mutex_destroy(&q->lock);
  free(q);
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_queue_stat(int64_t handle, int32_t which) {
  TaskQueue *q = cairn_task_get_queue(handle);
  if (!q) {
    return -1;
  }
  int64_t v = -1;
  cairn_task_mutex_lock(&q->lock);
  switch (which) {
  case 0:
    v = q->capacity;
    break;
  case 1:
    v = q->worker_count;
    break;
  case 2:
    v = q->pending_count;
    break;
  case 3:
    v = q->latest_pending ? 1 : 0;
    break;
  case 4:
    v = q->running_count;
    break;
  case 5:
    v = q->comp_count;
    break;
  case 6:
    v = q->completed;
    break;
  case 7:
    v = q->cancelled;
    break;
  case 8:
    v = q->replaced;
    break;
  case 9:
    v = q->submitted;
    break;
  case 10:
    v = q->full_rejects;
    break;
  case 11:
    v = q->held_bytes;
    break;
  case 12:
    v = q->failed;
    break;
  default:
    v = -1;
    break;
  }
  cairn_task_mutex_unlock(&q->lock);
  return v;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_completion_task_id(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->task_id : 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_completion_frame_seq(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->frame_seq : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_task_completion_status(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->status : 1;
}

MOONBIT_FFI_EXPORT
uint64_t cairn_task_completion_checksum(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->checksum : 0;
}

MOONBIT_FFI_EXPORT
int64_t cairn_task_completion_finished_us(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->finished_us : 0;
}

MOONBIT_FFI_EXPORT
int32_t cairn_task_completion_payload_len(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  return c ? c->payload_len : 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t cairn_task_completion_payload(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  int32_t len = c ? c->payload_len : 0;
  moonbit_bytes_t out = moonbit_make_bytes_raw(len);
  if (c && len > 0 && c->payload && out) {
    memcpy(out, c->payload, (size_t)len);
  }
  return out;
}

MOONBIT_FFI_EXPORT
void cairn_task_completion_release(int64_t handle) {
  Completion *c = cairn_task_get_completion(handle);
  if (!c) {
    return;
  }
  if (c->payload) {
    free(c->payload);
  }
  free(c);
}
