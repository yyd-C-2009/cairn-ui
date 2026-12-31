/*
 * Cairn UI DirectWrite - DirectWrite FFI stub.
 *
 * DirectWrite's public header (dwrite.h) is C++-only, while MoonBit's native
 * C stub is compiled as C11. This file therefore declares the minimal COM
 * vtable slots and GUID we use, matching the Windows SDK 10.0.26100 dwrite.h
 * interface layouts. No C++ runtime or extra third-party library is needed.
 */

#include "moonbit.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#pragma comment(lib, "dwrite.lib")

typedef struct {
  uint32_t data1;
  uint16_t data2;
  uint16_t data3;
  uint8_t data4[8];
} cairn_guid;

static const cairn_guid cairn_iid_idwrite_factory = {
    0xb859ee5aU, 0xd838U, 0x4b5bU,
    {0xa2U, 0xe8U, 0x1aU, 0xdcU, 0x7dU, 0x93U, 0xdbU, 0x48U}};

/* DWriteCreateFactory exported by dwrite.lib / dwrite.dll. */
__declspec(dllimport) HRESULT WINAPI DWriteCreateFactory(
    int32_t factory_type,
    const cairn_guid *iid,
    void **factory);

/* Minimal DirectWrite ABI structs (matching dwrite.h field order). */
typedef struct {
  uint32_t length;
  uint32_t trailing_whitespace_length;
  uint32_t newline_length;
  float height;
  float baseline;
  int32_t is_trimmed;
} cairn_line_metrics;

typedef struct {
  float left;
  float top;
  float width;
  float width_including_trailing_whitespace;
  float height;
  float layout_width;
  float layout_height;
  uint32_t max_bidi_reordering_depth;
  uint32_t line_count;
} cairn_text_metrics;

typedef struct {
  uint32_t text_position;
  uint32_t length;
  float left;
  float top;
  float width;
  float height;
  uint32_t bidi_level;
  int32_t is_text;
  int32_t is_trimmed;
} cairn_hit_test_metrics;

typedef HRESULT(STDMETHODCALLTYPE *cairn_hit_test_point_fn)(
    void *self,
    float point_x,
    float point_y,
    int32_t *is_trailing_hit,
    int32_t *is_inside,
    cairn_hit_test_metrics *metrics);
typedef HRESULT(STDMETHODCALLTYPE *cairn_hit_test_text_position_fn)(
    void *self,
    uint32_t text_position,
    int32_t is_trailing_hit,
    float *point_x,
    float *point_y,
    cairn_hit_test_metrics *metrics);
typedef HRESULT(STDMETHODCALLTYPE *cairn_hit_test_text_range_fn)(
    void *self,
    uint32_t text_position,
    uint32_t text_length,
    float origin_x,
    float origin_y,
    cairn_hit_test_metrics *metrics,
    uint32_t max_metrics_count,
    uint32_t *actual_metrics_count);

/* DirectWrite interface vtable slot indices from dwrite.h. */
#define SLOT_RELEASE 2u
#define SLOT_FACTORY_CREATE_TEXT_FORMAT 15u
#define SLOT_FACTORY_CREATE_TEXT_LAYOUT 18u
#define SLOT_FORMAT_SET_WORD_WRAPPING 5u
/*
 * IDWriteTextLayout adds GetMaxWidth/GetMaxHeight before its getters, so
 * GetLineMetrics/GetMetrics are slots 59/60 (including IUnknown + the 25
 * IDWriteTextFormat methods + 32 IDWriteTextLayout methods before them).
 */
#define SLOT_LAYOUT_GET_LINE_METRICS 59u
#define SLOT_LAYOUT_GET_METRICS 60u
#define SLOT_LAYOUT_HIT_TEST_POINT 64u
#define SLOT_LAYOUT_HIT_TEST_TEXT_POSITION 65u
#define SLOT_LAYOUT_HIT_TEST_TEXT_RANGE 66u

#define DWRITE_FACTORY_TYPE_SHARED 0
#define DWRITE_FONT_WEIGHT_NORMAL 400
#define DWRITE_FONT_STYLE_NORMAL 0
#define DWRITE_FONT_STRETCH_NORMAL 5
#define DWRITE_WORD_WRAPPING_NO_WRAP 1
#define DWRITE_WORD_WRAPPING_EMERGENCY_BREAK 2

#define CAIRN_S_OK ((int32_t)0)
#define CAIRN_E_INVALIDARG ((int32_t)0x80070057L)
#define CAIRN_E_HANDLE ((int32_t)0x80070006L)
#define CAIRN_E_OUTOFMEMORY ((int32_t)0x8007000EL)

typedef uint32_t(STDMETHODCALLTYPE *cairn_release_fn)(void *self);
typedef HRESULT(STDMETHODCALLTYPE *cairn_create_text_format_fn)(
    void *self,
    const uint16_t *font_family,
    void *font_collection,
    int32_t font_weight,
    int32_t font_style,
    int32_t font_stretch,
    float font_size,
    const uint16_t *locale_name,
    void **out_format);
typedef HRESULT(STDMETHODCALLTYPE *cairn_create_text_layout_fn)(
    void *self,
    const uint16_t *text,
    uint32_t text_length,
    void *text_format,
    float max_width,
    float max_height,
    void **out_layout);
typedef HRESULT(STDMETHODCALLTYPE *cairn_set_word_wrapping_fn)(
    void *self,
    int32_t word_wrapping);
typedef HRESULT(STDMETHODCALLTYPE *cairn_get_line_metrics_fn)(
    void *self,
    cairn_line_metrics *line_metrics,
    uint32_t max_line_count,
    uint32_t *actual_line_count);
typedef HRESULT(STDMETHODCALLTYPE *cairn_get_metrics_fn)(
    void *self,
    cairn_text_metrics *text_metrics);

typedef struct {
  void *layout;
  int32_t generation;
  int32_t in_use;
  int32_t is_empty;
} cairn_layout_slot;

typedef struct {
  void *factory;
  uint16_t *font_family;
  uint16_t *locale;
  cairn_layout_slot *slots;
  int32_t slot_capacity;
  int32_t live_layouts;
  int32_t created_layouts;
  int32_t released_layouts;
  int32_t measure_calls;
  int32_t measure_failures;
} cairn_engine;

static void **cairn_vtbl(void *object) {
  return *(void ***)object;
}

static void cairn_com_release(void *object) {
  if (object != NULL) {
    void **vtbl = cairn_vtbl(object);
    ((cairn_release_fn)vtbl[SLOT_RELEASE])(object);
  }
}

/*
 * Decodes UTF-8 bytes to a NUL-terminated UTF-16 buffer for DirectWrite.
 * Supplementary characters become surrogate pairs; malformed input is
 * replaced with U+FFFD, one byte consumed per malformed sequence.
 */
static uint16_t *cairn_utf8_to_utf16(
    const uint8_t *src,
    int32_t len,
    int32_t *out_len) {
  if (len < 0 || (len > 0 && src == NULL)) {
    return NULL;
  }
  size_t cap = (size_t)len + 1u;
  uint16_t *dst = (uint16_t *)malloc(cap * sizeof(uint16_t));
  if (dst == NULL) {
    return NULL;
  }
  int32_t i = 0;
  int32_t n = 0;
  while (i < len) {
    uint8_t b0 = src[i];
    uint32_t cp = 0xFFFDu;
    int32_t step = 1;
    if (b0 < 0x80u) {
      cp = (uint32_t)b0;
      step = 1;
    } else if ((b0 & 0xE0u) == 0xC0u && i + 1 < len &&
               (src[i + 1] & 0xC0u) == 0x80u) {
      uint32_t c = ((uint32_t)(b0 & 0x1Fu) << 6) |
                   (uint32_t)(src[i + 1] & 0x3Fu);
      if (c >= 0x80u) {
        cp = c;
        step = 2;
      }
    } else if ((b0 & 0xF0u) == 0xE0u && i + 2 < len &&
               (src[i + 1] & 0xC0u) == 0x80u &&
               (src[i + 2] & 0xC0u) == 0x80u) {
      uint32_t c = ((uint32_t)(b0 & 0x0Fu) << 12) |
                   ((uint32_t)(src[i + 1] & 0x3Fu) << 6) |
                   (uint32_t)(src[i + 2] & 0x3Fu);
      if (c >= 0x800u && !(c >= 0xD800u && c <= 0xDFFFu)) {
        cp = c;
        step = 3;
      }
    } else if ((b0 & 0xF8u) == 0xF0u && i + 3 < len &&
               (src[i + 1] & 0xC0u) == 0x80u &&
               (src[i + 2] & 0xC0u) == 0x80u &&
               (src[i + 3] & 0xC0u) == 0x80u) {
      uint32_t c = ((uint32_t)(b0 & 0x07u) << 18) |
                   ((uint32_t)(src[i + 1] & 0x3Fu) << 12) |
                   ((uint32_t)(src[i + 2] & 0x3Fu) << 6) |
                   (uint32_t)(src[i + 3] & 0x3Fu);
      if (c >= 0x10000u && c <= 0x10FFFFu) {
        cp = c;
        step = 4;
      }
    }
    i += step;
    if (cp <= 0xFFFFu) {
      dst[n++] = (uint16_t)cp;
    } else {
      uint32_t v = cp - 0x10000u;
      dst[n++] = (uint16_t)(0xD800u + (v >> 10));
      dst[n++] = (uint16_t)(0xDC00u + (v & 0x3FFu));
    }
  }
  dst[n] = 0;
  if (out_len != NULL) {
    *out_len = n;
  }
  return dst;
}

static int32_t cairn_validate_font_size(double font_size) {
  /* Rejects <= 0, NaN, infinity and absurd values before narrowing to float. */
  if (!(font_size > 0.0) || !(font_size <= 100000.0)) {
    return 0;
  }
  return 1;
}

/*
 * Converts the public max_width contract to a DirectWrite layout box.
 * max_width <= 0 (or NaN) means unbounded single-line measurement.
 */
static int32_t cairn_max_width_constrained(double max_width) {
  return (max_width > 0.0) && (max_width < 10000000.0);
}

static float cairn_layout_max_width(double max_width, int32_t *constrained) {
  if (cairn_max_width_constrained(max_width)) {
    *constrained = 1;
    return (float)max_width;
  }
  *constrained = 0;
  return 10000000.0f;
}

static HRESULT cairn_create_text_format(
    cairn_engine *engine,
    float font_size,
    void **out_format) {
  void **factory_vtbl = cairn_vtbl(engine->factory);
  cairn_create_text_format_fn create_format =
      (cairn_create_text_format_fn)factory_vtbl[SLOT_FACTORY_CREATE_TEXT_FORMAT];
  return create_format(
      engine->factory,
      engine->font_family,
      NULL,
      DWRITE_FONT_WEIGHT_NORMAL,
      DWRITE_FONT_STYLE_NORMAL,
      DWRITE_FONT_STRETCH_NORMAL,
      font_size,
      engine->locale,
      out_format);
}

/*
 * Creates an IDWriteTextLayout and extracts its metrics in one call.
 * The temporary format and layout COM objects are always released before
 * returning, including on error paths.
 */
static HRESULT cairn_build_layout(
    cairn_engine *engine,
    const uint16_t *text,
    int32_t text_len,
    double font_size,
    double max_width,
    void **out_layout,
    int32_t *out_empty) {
  static const uint16_t empty_text[1] = {0};
  *out_layout = NULL;
  *out_empty = text_len == 0;
  if (!cairn_validate_font_size(font_size)) {
    return CAIRN_E_INVALIDARG;
  }
  if (text_len < 0) {
    return CAIRN_E_INVALIDARG;
  }
  if (text == NULL) {
    if (text_len != 0) {
      return CAIRN_E_INVALIDARG;
    }
    text = empty_text;
  }
  void *format = NULL;
  HRESULT hr = cairn_create_text_format(engine, (float)font_size, &format);
  if (FAILED(hr) || format == NULL) {
    if (format != NULL) {
      cairn_com_release(format);
    }
    return FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
  }
  int32_t constrained = 0;
  float layout_max_width = cairn_layout_max_width(max_width, &constrained);
  void **format_vtbl = cairn_vtbl(format);
  cairn_set_word_wrapping_fn set_wrapping =
      (cairn_set_word_wrapping_fn)format_vtbl[SLOT_FORMAT_SET_WORD_WRAPPING];
  hr = set_wrapping(
      format,
      constrained ? DWRITE_WORD_WRAPPING_EMERGENCY_BREAK
                  : DWRITE_WORD_WRAPPING_NO_WRAP);
  if (FAILED(hr)) {
    cairn_com_release(format);
    return hr;
  }
  void **factory_vtbl = cairn_vtbl(engine->factory);
  cairn_create_text_layout_fn create_layout =
      (cairn_create_text_layout_fn)factory_vtbl[SLOT_FACTORY_CREATE_TEXT_LAYOUT];
  void *layout = NULL;
  hr = create_layout(
      engine->factory,
      text,
      (uint32_t)text_len,
      format,
      layout_max_width,
      10000000.0f,
      &layout);
  cairn_com_release(format);
  if (FAILED(hr) || layout == NULL) {
    if (layout != NULL) {
      cairn_com_release(layout);
    }
    return FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
  }
  *out_layout = layout;
  return CAIRN_S_OK;
}

static HRESULT cairn_extract_metrics(
    void *layout,
    int32_t is_empty,
    double *out_width,
    double *out_height,
    double *out_baseline,
    int32_t *out_lines) {
  if (is_empty) {
    *out_width = 0.0;
    *out_height = 0.0;
    *out_baseline = 0.0;
    *out_lines = 0;
    return CAIRN_S_OK;
  }
  cairn_text_metrics metrics;
  memset(&metrics, 0, sizeof(metrics));
  void **layout_vtbl = cairn_vtbl(layout);
  cairn_get_metrics_fn get_metrics =
      (cairn_get_metrics_fn)layout_vtbl[SLOT_LAYOUT_GET_METRICS];
  HRESULT hr = get_metrics(layout, &metrics);
  if (FAILED(hr)) {
    return hr;
  }
  float width = metrics.width;
  if (!(width >= 0.0f)) {
    width = 0.0f;
  }
  float height = metrics.height;
  if (!(height >= 0.0f)) {
    height = 0.0f;
  }
  int32_t lines =
      metrics.line_count > 0x7fffffffU ? 0x7fffffff
                                       : (int32_t)metrics.line_count;
  double baseline = 0.0;
  cairn_get_line_metrics_fn get_line_metrics =
      (cairn_get_line_metrics_fn)layout_vtbl[SLOT_LAYOUT_GET_LINE_METRICS];
  uint32_t needed = 0;
  (void)get_line_metrics(layout, NULL, 0, &needed);
  if (needed > 0) {
    size_t alloc_count = needed;
    if (alloc_count > 1000000u) {
      /* We only need the first line's baseline. */
      alloc_count = 1u;
    }
    cairn_line_metrics *line_metrics =
        (cairn_line_metrics *)malloc(alloc_count * sizeof(cairn_line_metrics));
    if (line_metrics != NULL) {
      uint32_t actual = 0;
      HRESULT line_hr = get_line_metrics(
          layout, line_metrics, (uint32_t)alloc_count, &actual);
      if ((SUCCEEDED(line_hr) || actual > 0) &&
          line_metrics[0].baseline >= 0.0f) {
        baseline = (double)line_metrics[0].baseline;
      }
      free(line_metrics);
    }
  }
  *out_width = (double)width;
  *out_height = (double)height;
  *out_baseline = baseline;
  *out_lines = lines;
  return CAIRN_S_OK;
}

static cairn_engine *cairn_as_engine(int64_t handle) {
  return (cairn_engine *)(intptr_t)handle;
}

static int32_t cairn_find_or_grow_slot(cairn_engine *engine) {
  for (int32_t i = 0; i < engine->slot_capacity; ++i) {
    if (!engine->slots[i].in_use) {
      return i;
    }
  }
  int32_t new_capacity =
      engine->slot_capacity > 0 ? engine->slot_capacity * 2 : 4;
  if (new_capacity <= engine->slot_capacity) {
    return -1;
  }
  cairn_layout_slot *new_slots = (cairn_layout_slot *)realloc(
      engine->slots, (size_t)new_capacity * sizeof(cairn_layout_slot));
  if (new_slots == NULL) {
    return -1;
  }
  for (int32_t i = engine->slot_capacity; i < new_capacity; ++i) {
    new_slots[i].layout = NULL;
    new_slots[i].generation = 1;
    new_slots[i].in_use = 0;
    new_slots[i].is_empty = 0;
  }
  int32_t slot = engine->slot_capacity;
  engine->slots = new_slots;
  engine->slot_capacity = new_capacity;
  return slot;
}

static int32_t cairn_validate_handle(
    cairn_engine *engine,
    int32_t slot,
    int32_t generation) {
  if (slot < 0 || slot >= engine->slot_capacity) {
    return 0;
  }
  cairn_layout_slot *entry = &engine->slots[slot];
  return entry->in_use && entry->layout != NULL &&
         entry->generation == generation;
}

static void cairn_bump_generation(int32_t *generation) {
  if (*generation == 0x7fffffff) {
    *generation = 1;
  } else {
    *generation = *generation + 1;
  }
}
#endif /* _WIN32 */

MOONBIT_FFI_EXPORT
int64_t cairn_dwrite_engine_create(
    moonbit_bytes_t family,
    int32_t family_len,
    moonbit_bytes_t locale,
    int32_t locale_len,
    int32_t *out_hr) {
#ifdef _WIN32
  if (out_hr != NULL) {
    *out_hr = CAIRN_S_OK;
  }
  if (family_len < 0 || locale_len < 0) {
    if (out_hr != NULL) {
      *out_hr = CAIRN_E_INVALIDARG;
    }
    return 0;
  }
  cairn_engine *engine = (cairn_engine *)calloc(1, sizeof(cairn_engine));
  if (engine == NULL) {
    if (out_hr != NULL) {
      *out_hr = CAIRN_E_OUTOFMEMORY;
    }
    return 0;
  }
  int32_t family_u16_len = 0;
  int32_t locale_u16_len = 0;
  engine->font_family =
      cairn_utf8_to_utf16(family, family_len, &family_u16_len);
  engine->locale =
      cairn_utf8_to_utf16(locale, locale_len, &locale_u16_len);
  if (engine->font_family == NULL || engine->locale == NULL) {
    free(engine->font_family);
    free(engine->locale);
    free(engine);
    if (out_hr != NULL) {
      *out_hr = CAIRN_E_OUTOFMEMORY;
    }
    return 0;
  }
  void *factory = NULL;
  HRESULT hr = DWriteCreateFactory(
      DWRITE_FACTORY_TYPE_SHARED, &cairn_iid_idwrite_factory, &factory);
  if (FAILED(hr) || factory == NULL) {
    free(engine->font_family);
    free(engine->locale);
    free(engine);
    if (out_hr != NULL) {
      *out_hr = FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
    }
    return 0;
  }
  engine->factory = factory;
  /* Validate the requested family and locale eagerly and release the probe. */
  void *probe_format = NULL;
  hr = cairn_create_text_format(engine, 12.0f, &probe_format);
  if (probe_format != NULL) {
    cairn_com_release(probe_format);
  }
  if (FAILED(hr)) {
    cairn_com_release(factory);
    free(engine->font_family);
    free(engine->locale);
    free(engine);
    if (out_hr != NULL) {
      *out_hr = hr;
    }
    return 0;
  }
  return (int64_t)(intptr_t)engine;
#else
  (void)family;
  (void)family_len;
  (void)locale;
  (void)locale_len;
  if (out_hr != NULL) {
    *out_hr = CAIRN_E_INVALIDARG;
  }
  return 0;
#endif
}

MOONBIT_FFI_EXPORT
void cairn_dwrite_engine_destroy(int64_t engine_handle) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return;
  }
  if (engine->slots != NULL) {
    for (int32_t i = 0; i < engine->slot_capacity; ++i) {
      if (engine->slots[i].layout != NULL) {
        cairn_com_release(engine->slots[i].layout);
        engine->slots[i].layout = NULL;
        engine->slots[i].in_use = 0;
        cairn_bump_generation(&engine->slots[i].generation);
      }
    }
    free(engine->slots);
  }
  if (engine->factory != NULL) {
    cairn_com_release(engine->factory);
  }
  free(engine->font_family);
  free(engine->locale);
  free(engine);
#else
  (void)engine_handle;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_measure(
    int64_t engine_handle,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL || text_len < 0) {
    return CAIRN_E_INVALIDARG;
  }
  engine->measure_calls += 1;
  if (!cairn_validate_font_size(font_size)) {
    engine->measure_failures += 1;
    return CAIRN_E_INVALIDARG;
  }
  if (text_len == 0) {
    /* Empty text is normalized to an all-zero layout without font access. */
    out_doubles[0] = 0.0;
    out_doubles[1] = 0.0;
    out_doubles[2] = 0.0;
    out_ints[0] = 0;
    return CAIRN_S_OK;
  }
  int32_t text_u16_len = 0;
  uint16_t *text_u16 = cairn_utf8_to_utf16(text, text_len, &text_u16_len);
  if (text_u16 == NULL) {
    engine->measure_failures += 1;
    return CAIRN_E_OUTOFMEMORY;
  }
  if (text_u16_len == 0) {
    free(text_u16);
    out_doubles[0] = 0.0;
    out_doubles[1] = 0.0;
    out_doubles[2] = 0.0;
    out_ints[0] = 0;
    return CAIRN_S_OK;
  }
  void *layout = NULL;
  int32_t is_empty = 0;
  HRESULT hr = cairn_build_layout(
      engine,
      text_u16,
      text_u16_len,
      font_size,
      max_width,
      &layout,
      &is_empty);
  free(text_u16);
  if (FAILED(hr) || layout == NULL) {
    engine->measure_failures += 1;
    return FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
  }
  double width = 0.0;
  double height = 0.0;
  double baseline = 0.0;
  int32_t lines = 0;
  hr = cairn_extract_metrics(
      layout, is_empty, &width, &height, &baseline, &lines);
  cairn_com_release(layout);
  if (FAILED(hr)) {
    engine->measure_failures += 1;
    return hr;
  }
  out_doubles[0] = width;
  out_doubles[1] = height;
  out_doubles[2] = baseline;
  out_ints[0] = lines;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)text;
  (void)text_len;
  (void)font_size;
  (void)max_width;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_create(
    int64_t engine_handle,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_ints == NULL || text_len < 0) {
    return CAIRN_E_INVALIDARG;
  }
  int32_t text_u16_len = 0;
  uint16_t *text_u16 = cairn_utf8_to_utf16(text, text_len, &text_u16_len);
  if (text_u16 == NULL) {
    return CAIRN_E_OUTOFMEMORY;
  }
  void *layout = NULL;
  int32_t is_empty = 0;
  HRESULT hr = cairn_build_layout(
      engine,
      text_u16,
      text_u16_len,
      font_size,
      max_width,
      &layout,
      &is_empty);
  free(text_u16);
  if (FAILED(hr) || layout == NULL) {
    return FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
  }
  int32_t slot = cairn_find_or_grow_slot(engine);
  if (slot < 0) {
    cairn_com_release(layout);
    return CAIRN_E_OUTOFMEMORY;
  }
  cairn_layout_slot *entry = &engine->slots[slot];
  entry->layout = layout;
  entry->in_use = 1;
  entry->is_empty = is_empty;
  engine->live_layouts += 1;
  engine->created_layouts += 1;
  out_ints[0] = slot;
  out_ints[1] = entry->generation;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)text;
  (void)text_len;
  (void)font_size;
  (void)max_width;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_metrics(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  cairn_layout_slot *entry = &engine->slots[slot];
  double width = 0.0;
  double height = 0.0;
  double baseline = 0.0;
  int32_t lines = 0;
  HRESULT hr = cairn_extract_metrics(
      entry->layout, entry->is_empty, &width, &height, &baseline, &lines);
  if (FAILED(hr)) {
    return hr;
  }
  out_doubles[0] = width;
  out_doubles[1] = height;
  out_doubles[2] = baseline;
  out_ints[0] = lines;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_release(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  cairn_layout_slot *entry = &engine->slots[slot];
  cairn_com_release(entry->layout);
  entry->layout = NULL;
  entry->in_use = 0;
  entry->is_empty = 0;
  cairn_bump_generation(&entry->generation);
  engine->live_layouts -= 1;
  engine->released_layouts += 1;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  return CAIRN_E_INVALIDARG;
#endif
}

static HRESULT cairn_build_ephemeral_layout(
    cairn_engine *engine,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    void **out_layout,
    int32_t *out_u16_len) {
  int32_t u16_len = 0;
  uint16_t *u16;
  int32_t is_empty = 0;
  HRESULT hr;
  *out_layout = NULL;
  *out_u16_len = 0;
  if (text_len < 0 || engine == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_font_size(font_size)) {
    return CAIRN_E_INVALIDARG;
  }
  u16 = cairn_utf8_to_utf16(text, text_len, &u16_len);
  if (u16 == NULL) {
    return CAIRN_E_OUTOFMEMORY;
  }
  hr = cairn_build_layout(
      engine, u16, u16_len, font_size, max_width, out_layout, &is_empty);
  free(u16);
  *out_u16_len = u16_len;
  if (FAILED(hr) || *out_layout == NULL) {
    return FAILED(hr) ? hr : CAIRN_E_INVALIDARG;
  }
  return CAIRN_S_OK;
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_hit_test_point(
    int64_t engine_handle,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    double point_x,
    double point_y,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  void *layout = NULL;
  int32_t u16_len = 0;
  cairn_hit_test_metrics metrics;
  int32_t trailing = 0;
  int32_t inside = 0;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  HRESULT hr = cairn_build_ephemeral_layout(
      engine, text, text_len, font_size, max_width, &layout, &u16_len);
  if (FAILED(hr)) {
    return hr;
  }
  memset(&metrics, 0, sizeof(metrics));
  if (u16_len == 0) {
    hr = CAIRN_S_OK;
  } else {
    void **vtbl = cairn_vtbl(layout);
    cairn_hit_test_point_fn fn =
        (cairn_hit_test_point_fn)vtbl[SLOT_LAYOUT_HIT_TEST_POINT];
    hr = fn(
        layout,
        (float)point_x,
        (float)point_y,
        &trailing,
        &inside,
        &metrics);
  }
  cairn_com_release(layout);
  if (FAILED(hr)) {
    return hr;
  }
  out_doubles[0] = (double)metrics.left;
  out_doubles[1] = (double)metrics.top;
  out_doubles[2] = (double)metrics.width;
  out_doubles[3] = (double)metrics.height;
  out_ints[0] = (int32_t)metrics.text_position;
  out_ints[1] = (int32_t)metrics.length;
  out_ints[2] = trailing ? 1 : 0;
  out_ints[3] = inside ? 1 : 0;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)text;
  (void)text_len;
  (void)font_size;
  (void)max_width;
  (void)point_x;
  (void)point_y;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_hit_test_text_position(
    int64_t engine_handle,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    int32_t text_position,
    int32_t trailing_hit,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  void *layout = NULL;
  int32_t u16_len = 0;
  cairn_hit_test_metrics metrics;
  float point_x = 0.0f;
  float point_y = 0.0f;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL || text_position < 0) {
    return CAIRN_E_INVALIDARG;
  }
  HRESULT hr = cairn_build_ephemeral_layout(
      engine, text, text_len, font_size, max_width, &layout, &u16_len);
  if (FAILED(hr)) {
    return hr;
  }
  memset(&metrics, 0, sizeof(metrics));
  if (u16_len == 0) {
    hr = CAIRN_S_OK;
  } else {
    uint32_t pos = (uint32_t)text_position;
    if (pos > (uint32_t)u16_len) {
      pos = (uint32_t)u16_len;
    }
    void **vtbl = cairn_vtbl(layout);
    cairn_hit_test_text_position_fn fn =
        (cairn_hit_test_text_position_fn)
            vtbl[SLOT_LAYOUT_HIT_TEST_TEXT_POSITION];
    hr = fn(
        layout,
        pos,
        trailing_hit ? TRUE : FALSE,
        &point_x,
        &point_y,
        &metrics);
  }
  cairn_com_release(layout);
  if (FAILED(hr)) {
    return hr;
  }
  out_doubles[0] = (double)point_x;
  out_doubles[1] = (double)point_y;
  out_doubles[2] = (double)metrics.left;
  out_doubles[3] = (double)metrics.top;
  out_doubles[4] = (double)metrics.width;
  out_doubles[5] = (double)metrics.height;
  out_ints[0] = (int32_t)metrics.text_position;
  out_ints[1] = (int32_t)metrics.length;
  out_ints[2] = (int32_t)metrics.bidi_level;
  out_ints[3] = metrics.is_text ? 1 : 0;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)text;
  (void)text_len;
  (void)font_size;
  (void)max_width;
  (void)text_position;
  (void)trailing_hit;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_hit_test_text_range(
    int64_t engine_handle,
    moonbit_bytes_t text,
    int32_t text_len,
    double font_size,
    double max_width,
    int32_t start,
    int32_t length,
    double origin_x,
    double origin_y,
    int32_t max_rects,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  void *layout = NULL;
  int32_t u16_len = 0;
  cairn_hit_test_metrics *metrics = NULL;
  uint32_t actual = 0;
  int32_t i;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL || start < 0 || length < 0 ||
      max_rects <= 0 || max_rects > 256) {
    return CAIRN_E_INVALIDARG;
  }
  HRESULT hr = cairn_build_ephemeral_layout(
      engine, text, text_len, font_size, max_width, &layout, &u16_len);
  if (FAILED(hr)) {
    return hr;
  }
  out_ints[0] = 0;
  out_ints[1] = 0;
  if (u16_len == 0 || length == 0) {
    cairn_com_release(layout);
    return CAIRN_S_OK;
  }
  metrics = (cairn_hit_test_metrics *)calloc(
      (size_t)max_rects, sizeof(cairn_hit_test_metrics));
  if (metrics == NULL) {
    cairn_com_release(layout);
    return CAIRN_E_OUTOFMEMORY;
  }
  {
    uint32_t pos = (uint32_t)start;
    uint32_t len = (uint32_t)length;
    if (pos > (uint32_t)u16_len) {
      pos = (uint32_t)u16_len;
    }
    if (len > (uint32_t)u16_len - pos) {
      len = (uint32_t)u16_len - pos;
    }
    void **vtbl = cairn_vtbl(layout);
    cairn_hit_test_text_range_fn fn =
        (cairn_hit_test_text_range_fn)vtbl[SLOT_LAYOUT_HIT_TEST_TEXT_RANGE];
    hr = fn(
        layout,
        pos,
        len,
        (float)origin_x,
        (float)origin_y,
        metrics,
        (uint32_t)max_rects,
        &actual);
  }
  cairn_com_release(layout);
  if (FAILED(hr) && actual == 0) {
    free(metrics);
    return hr;
  }
  out_ints[0] = (int32_t)actual;
  out_ints[1] = (int32_t)actual;
  {
    uint32_t limit = actual;
    if (limit > (uint32_t)max_rects) {
      limit = (uint32_t)max_rects;
    }
    for (i = 0; i < (int32_t)limit; ++i) {
      out_doubles[i * 4 + 0] = (double)metrics[i].left;
      out_doubles[i * 4 + 1] = (double)metrics[i].top;
      out_doubles[i * 4 + 2] = (double)metrics[i].width;
      out_doubles[i * 4 + 3] = (double)metrics[i].height;
      out_ints[2 + i * 2 + 0] = (int32_t)metrics[i].text_position;
      out_ints[2 + i * 2 + 1] = (int32_t)metrics[i].length;
    }
  }
  free(metrics);
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)text;
  (void)text_len;
  (void)font_size;
  (void)max_width;
  (void)start;
  (void)length;
  (void)origin_x;
  (void)origin_y;
  (void)max_rects;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_engine_stats(
    int64_t engine_handle,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_ints == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  out_ints[0] = engine->live_layouts;
  out_ints[1] = engine->created_layouts;
  out_ints[2] = engine->released_layouts;
  out_ints[3] = engine->measure_calls;
  out_ints[4] = engine->measure_failures;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}
MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_ext_metrics(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  out_doubles[0] = 0.0;
  out_doubles[1] = 0.0;
  out_doubles[2] = 0.0;
  out_doubles[3] = 0.0;
  out_doubles[4] = 0.0;
  out_ints[0] = 0;
  if (entry->is_empty) {
    return CAIRN_S_OK;
  }
  cairn_text_metrics metrics;
  memset(&metrics, 0, sizeof(metrics));
  void **vtbl = cairn_vtbl(entry->layout);
  cairn_get_metrics_fn get_metrics =
      (cairn_get_metrics_fn)vtbl[SLOT_LAYOUT_GET_METRICS];
  HRESULT hr = get_metrics(entry->layout, &metrics);
  if (FAILED(hr)) {
    return hr;
  }
  out_doubles[0] = (double)metrics.width;
  out_doubles[1] = (double)metrics.width_including_trailing_whitespace;
  out_doubles[2] = (double)metrics.height;
  out_doubles[3] = (double)metrics.layout_width;
  out_doubles[4] = (double)metrics.layout_height;
  out_ints[0] = metrics.line_count > 0x7fffffffU ? 0x7fffffff
                                                : (int32_t)metrics.line_count;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_line_metrics(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    int32_t max_lines,
    int32_t *out_ints,
    double *out_doubles) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  uint32_t needed = 0;
  uint32_t cap;
  uint32_t actual = 0;
  cairn_line_metrics *lines;
  uint32_t i;
  HRESULT hr;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_ints == NULL || out_doubles == NULL || max_lines <= 0 ||
      max_lines > 256) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  out_ints[0] = 0;
  out_ints[1] = 0;
  if (entry->is_empty) {
    return CAIRN_S_OK;
  }
  {
    void **vtbl = cairn_vtbl(entry->layout);
    cairn_get_line_metrics_fn get_line_metrics =
        (cairn_get_line_metrics_fn)vtbl[SLOT_LAYOUT_GET_LINE_METRICS];
    /* A zero-capacity probe reports the required line count via needed. */
    hr = get_line_metrics(entry->layout, NULL, 0, &needed);
    if (FAILED(hr) && !(hr == HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER) && needed > 0)) {
      return hr;
    }
    out_ints[1] = needed > 0x7fffffffU ? 0x7fffffff : (int32_t)needed;
    if (needed == 0) {
      return CAIRN_S_OK;
    }
    /* DirectWrite does not guarantee partial output for a short buffer.
       Fetch the full layout, then copy only the requested prefix. */
    if (needed > 1000000u) return CAIRN_E_OUTOFMEMORY;
    cap = needed;
    lines = (cairn_line_metrics *)calloc(cap, sizeof(cairn_line_metrics));
    if (lines == NULL) {
      return CAIRN_E_OUTOFMEMORY;
    }
    hr = get_line_metrics(entry->layout, lines, cap, &actual);
    if (FAILED(hr)) {
      free(lines);
      return hr;
    }
    if (actual > (uint32_t)max_lines) {
      actual = (uint32_t)max_lines;
    }
    for (i = 0; i < actual; ++i) {
      out_ints[2 + (int32_t)i * 4 + 0] =
          lines[i].length > 0x7fffffffU ? 0x7fffffff : (int32_t)lines[i].length;
      out_ints[2 + (int32_t)i * 4 + 1] =
          lines[i].trailing_whitespace_length > 0x7fffffffU
              ? 0x7fffffff
              : (int32_t)lines[i].trailing_whitespace_length;
      out_ints[2 + (int32_t)i * 4 + 2] =
          lines[i].newline_length > 0x7fffffffU
              ? 0x7fffffff
              : (int32_t)lines[i].newline_length;
      out_ints[2 + (int32_t)i * 4 + 3] = lines[i].is_trimmed ? 1 : 0;
      out_doubles[(int32_t)i * 2 + 0] = (double)lines[i].height;
      out_doubles[(int32_t)i * 2 + 1] = (double)lines[i].baseline;
    }
    out_ints[0] = (int32_t)actual;
    free(lines);
  }
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)max_lines;
  (void)out_ints;
  (void)out_doubles;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_hit_test_point(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    double point_x,
    double point_y,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  cairn_hit_test_metrics metrics;
  int32_t trailing = 0;
  int32_t inside = 0;
  HRESULT hr = CAIRN_S_OK;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  memset(&metrics, 0, sizeof(metrics));
  if (!entry->is_empty) {
    void **vtbl = cairn_vtbl(entry->layout);
    cairn_hit_test_point_fn fn =
        (cairn_hit_test_point_fn)vtbl[SLOT_LAYOUT_HIT_TEST_POINT];
    hr = fn(entry->layout, (float)point_x, (float)point_y, &trailing, &inside,
            &metrics);
    if (FAILED(hr)) {
      return hr;
    }
  }
  out_doubles[0] = (double)metrics.left;
  out_doubles[1] = (double)metrics.top;
  out_doubles[2] = (double)metrics.width;
  out_doubles[3] = (double)metrics.height;
  out_ints[0] = (int32_t)metrics.text_position;
  out_ints[1] = (int32_t)metrics.length;
  out_ints[2] = trailing ? 1 : 0;
  out_ints[3] = inside ? 1 : 0;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)point_x;
  (void)point_y;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_hit_test_text_position(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    int32_t text_position,
    int32_t trailing_hit,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  cairn_hit_test_metrics metrics;
  float point_x = 0.0f;
  float point_y = 0.0f;
  HRESULT hr = CAIRN_S_OK;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL || text_position < 0) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  memset(&metrics, 0, sizeof(metrics));
  if (!entry->is_empty) {
    uint32_t pos = (uint32_t)text_position;
    void **vtbl = cairn_vtbl(entry->layout);
    cairn_hit_test_text_position_fn fn =
        (cairn_hit_test_text_position_fn)
            vtbl[SLOT_LAYOUT_HIT_TEST_TEXT_POSITION];
    hr = fn(entry->layout, pos, trailing_hit ? TRUE : FALSE, &point_x,
            &point_y, &metrics);
    if (FAILED(hr)) {
      return hr;
    }
  }
  out_doubles[0] = (double)point_x;
  out_doubles[1] = (double)point_y;
  out_doubles[2] = (double)metrics.left;
  out_doubles[3] = (double)metrics.top;
  out_doubles[4] = (double)metrics.width;
  out_doubles[5] = (double)metrics.height;
  out_ints[0] = (int32_t)metrics.text_position;
  out_ints[1] = (int32_t)metrics.length;
  out_ints[2] = (int32_t)metrics.bidi_level;
  out_ints[3] = metrics.is_text ? 1 : 0;
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)text_position;
  (void)trailing_hit;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_hit_test_text_range(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    int32_t start,
    int32_t length,
    double origin_x,
    double origin_y,
    int32_t max_rects,
    double *out_doubles,
    int32_t *out_ints) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  cairn_hit_test_metrics *metrics;
  uint32_t actual = 0;
  int32_t i;
  uint32_t limit;
  HRESULT hr;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_doubles == NULL || out_ints == NULL || start < 0 || length < 0 ||
      max_rects <= 0 || max_rects > 256) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  out_ints[0] = 0;
  out_ints[1] = 0;
  if (entry->is_empty || length == 0) {
    return CAIRN_S_OK;
  }
  metrics = (cairn_hit_test_metrics *)calloc(
      (size_t)max_rects, sizeof(cairn_hit_test_metrics));
  if (metrics == NULL) {
    return CAIRN_E_OUTOFMEMORY;
  }
  {
    void **vtbl = cairn_vtbl(entry->layout);
    cairn_hit_test_text_range_fn fn =
        (cairn_hit_test_text_range_fn)vtbl[SLOT_LAYOUT_HIT_TEST_TEXT_RANGE];
    hr = fn(entry->layout, (uint32_t)start, (uint32_t)length, (float)origin_x,
            (float)origin_y, metrics, (uint32_t)max_rects, &actual);
  }
  if (FAILED(hr) && actual == 0) {
    free(metrics);
    return hr;
  }
  out_ints[0] = (int32_t)actual;
  out_ints[1] = (int32_t)actual;
  limit = actual;
  if (limit > (uint32_t)max_rects) {
    limit = (uint32_t)max_rects;
  }
  for (i = 0; i < (int32_t)limit; ++i) {
    out_doubles[i * 4 + 0] = (double)metrics[i].left;
    out_doubles[i * 4 + 1] = (double)metrics[i].top;
    out_doubles[i * 4 + 2] = (double)metrics[i].width;
    out_doubles[i * 4 + 3] = (double)metrics[i].height;
    out_ints[2 + i * 2 + 0] = (int32_t)metrics[i].text_position;
    out_ints[2 + i * 2 + 1] = (int32_t)metrics[i].length;
  }
  free(metrics);
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)start;
  (void)length;
  (void)origin_x;
  (void)origin_y;
  (void)max_rects;
  (void)out_doubles;
  (void)out_ints;
  return CAIRN_E_INVALIDARG;
#endif
}

/* R5 paged line metrics: DirectWrite exposes all lines in one call, but the
 * existing public binding caps each response at 256 lines. This range entry
 * lets callers page through long wrapped paragraphs without losing lines
 * after the 256th visual row. */
MOONBIT_FFI_EXPORT
int32_t cairn_dwrite_layout_line_metrics_range(
    int64_t engine_handle,
    int32_t slot,
    int32_t generation,
    int32_t first_line,
    int32_t max_lines,
    int32_t *out_ints,
    double *out_doubles) {
#ifdef _WIN32
  cairn_engine *engine = cairn_as_engine(engine_handle);
  cairn_layout_slot *entry;
  uint32_t needed = 0;
  uint32_t cap;
  uint32_t actual = 0;
  cairn_line_metrics *lines;
  uint32_t i;
  uint32_t first;
  uint32_t available;
  HRESULT hr;
  if (engine == NULL) {
    return CAIRN_E_HANDLE;
  }
  if (out_ints == NULL || out_doubles == NULL || max_lines <= 0 ||
      max_lines > 256 || first_line < 0) {
    return CAIRN_E_INVALIDARG;
  }
  if (!cairn_validate_handle(engine, slot, generation)) {
    return CAIRN_E_HANDLE;
  }
  entry = &engine->slots[slot];
  out_ints[0] = 0;
  out_ints[1] = 0;
  if (entry->is_empty) {
    return CAIRN_S_OK;
  }
  {
    void **vtbl = cairn_vtbl(entry->layout);
    cairn_get_line_metrics_fn get_line_metrics =
        (cairn_get_line_metrics_fn)vtbl[SLOT_LAYOUT_GET_LINE_METRICS];
    hr = get_line_metrics(entry->layout, NULL, 0, &needed);
    if (FAILED(hr) && !(hr == HRESULT_FROM_WIN32(ERROR_INSUFFICIENT_BUFFER) && needed > 0)) {
      return hr;
    }
    out_ints[1] = needed > 0x7fffffffU ? 0x7fffffff : (int32_t)needed;
    if (needed == 0) {
      return CAIRN_S_OK;
    }
    if (needed > 1000000u) return CAIRN_E_OUTOFMEMORY;
    cap = needed;
    lines = (cairn_line_metrics *)calloc(cap, sizeof(cairn_line_metrics));
    if (lines == NULL) {
      return CAIRN_E_OUTOFMEMORY;
    }
    hr = get_line_metrics(entry->layout, lines, cap, &actual);
    if (FAILED(hr)) {
      free(lines);
      return hr;
    }
    first = (uint32_t)first_line;
    available = actual > first ? actual - first : 0;
    if (available > (uint32_t)max_lines) {
      available = (uint32_t)max_lines;
    }
    for (i = 0; i < available; ++i) {
      uint32_t idx = first + i;
      out_ints[2 + (int32_t)i * 4 + 0] =
          lines[idx].length > 0x7fffffffU ? 0x7fffffff : (int32_t)lines[idx].length;
      out_ints[2 + (int32_t)i * 4 + 1] =
          lines[idx].trailing_whitespace_length > 0x7fffffffU
              ? 0x7fffffff
              : (int32_t)lines[idx].trailing_whitespace_length;
      out_ints[2 + (int32_t)i * 4 + 2] =
          lines[idx].newline_length > 0x7fffffffU
              ? 0x7fffffff
              : (int32_t)lines[idx].newline_length;
      out_ints[2 + (int32_t)i * 4 + 3] = lines[idx].is_trimmed ? 1 : 0;
      out_doubles[(int32_t)i * 2 + 0] = (double)lines[idx].height;
      out_doubles[(int32_t)i * 2 + 1] = (double)lines[idx].baseline;
    }
    out_ints[0] = (int32_t)available;
    free(lines);
  }
  return CAIRN_S_OK;
#else
  (void)engine_handle;
  (void)slot;
  (void)generation;
  (void)first_line;
  (void)max_lines;
  (void)out_ints;
  (void)out_doubles;
  return CAIRN_E_INVALIDARG;
#endif
}
