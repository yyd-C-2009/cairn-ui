// D03 accessibility native stub: real Win32/UIA provider + independent
// IUIAutomation client used by the MoonBit native tests.
//
// All exported symbols use a fixed-width C ABI. Handles are opaque C pointers
// carried as uint64_t. Strings cross the boundary as UTF-8 moonbit_bytes_t with
// an explicit byte length; no MoonBit GC pointer is stored in C++ or passed to
// another thread.
//
// Lifetime model:
//   * Each host owns one hidden Win32 window and a dedicated UI thread that
//     owns the window message pump. WM_GETOBJECT(UiaRootObjectId) returns the
//     root raw element provider through UiaReturnRawElementProvider.
//   * The semantic tree is an immutable shared snapshot; provider elements
//     hold stable node ids (runtime id = {UiaAppendRuntimeId, session, node})
//     and read the snapshot under a short mutex copy.
//   * Invoke/SetFocus from a non-UI thread are marshaled to the UI thread with
//     SendMessageTimeoutW. The provider never holds its mutex while waiting for
//     the UI thread or while raising UIA events.
//   * close() invalidates the host first, destroys the hidden window and
//     releases the host's root reference while keeping the STA UI thread
//     pumping so late UIA calls still reach the invalidated provider and get
//     UIA_E_ELEMENTNOTAVAILABLE. destroy() disconnects the provider tree,
//     pumps pending COM releases, stops the UI thread and releases the host.
//     Provider methods on an invalidated/removed element return
//     UIA_E_ELEMENTNOTAVAILABLE.

#define _WIN32_WINNT 0x0A00
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <ole2.h>
#include <oleauto.h>
#include <uiautomation.h>
#include <moonbit.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "uiautomationcore.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")

namespace {

constexpr uint32_t kHostMagic = 0x55494148u;   // "UIAH"
constexpr uint32_t kElementMagic = 0x55494145u; // "UIAE"
constexpr uint32_t kResultMagic = 0x55494152u;  // "UIAR"
constexpr uint32_t kClientMagic = 0x55494143u;  // "UIAC"
constexpr uint32_t kClientElemMagic = 0x55494144u; // "UIAD"

constexpr int32_t kStageNone = 0;
constexpr int32_t kStageCoInit = 1;
constexpr int32_t kStageCreateClient = 2;
constexpr int32_t kStageElementFromHandle = 3;
constexpr int32_t kStageFindByName = 4;
constexpr int32_t kStageGetName = 5;
constexpr int32_t kStageGetControlType = 6;
constexpr int32_t kStageGetBool = 7;
constexpr int32_t kStageGetRect = 8;
constexpr int32_t kStageGetRuntimeId = 9;
constexpr int32_t kStageSetFocus = 10;
constexpr int32_t kStageInvoke = 11;
constexpr int32_t kStageCreateWindow = 12;
constexpr int32_t kStageRegisterClass = 13;
constexpr int32_t kStageCreateHost = 14;
constexpr int32_t kStageThread = 15;
constexpr int32_t kStagePublish = 16;
constexpr int32_t kStageClose = 17;
constexpr int32_t kStageProvider = 18;
constexpr int32_t kStageUiaCore = 19;
constexpr int32_t kStageAction = 20;
constexpr int32_t kStageInvalidHandle = 21;
constexpr int32_t kStageArgument = 22;
constexpr int32_t kStageResult = 23;

constexpr uint32_t kPatternInvoke = 1u;
constexpr uint32_t kPatternToggle = 2u;
constexpr uint32_t kPatternRange = 4u;

constexpr int32_t kActionInvoke = 1;
constexpr int32_t kActionFocus = 2;

constexpr UINT kMsgAction = WM_APP + 0x41;
constexpr UINT kMsgPublish = WM_APP + 0x42;
constexpr UINT kMsgQuit = WM_APP + 0x43;
constexpr UINT kMsgCloseWindow = WM_APP + 0x44;

constexpr int32_t kStatUiThreadId = 0;
constexpr int32_t kStatWmGetObjectCount = 1;
constexpr int32_t kStatWmGetObjectUiThread = 2;
constexpr int32_t kStatLateCalls = 3;
constexpr int32_t kStatRemovedCalls = 4;
constexpr int32_t kStatSnapshotPublishes = 5;
constexpr int32_t kStatCrossThreadActions = 6;
constexpr int32_t kStatUiThreadActions = 7;
constexpr int32_t kStatInvokeActions = 8;
constexpr int32_t kStatFocusActions = 9;
constexpr int32_t kStatActionTimeouts = 10;
constexpr int32_t kStatActionMismatches = 11;
constexpr int32_t kStatEventsAttempted = 12;
constexpr int32_t kStatEventsRaised = 13;
constexpr int32_t kStatLastEventHResult = 14;
constexpr int32_t kStatComCreates = 15;
constexpr int32_t kStatComDestroys = 16;
constexpr int32_t kStatComAddRefs = 17;
constexpr int32_t kStatComReleaseCalls = 18;
constexpr int32_t kStatLiveProviderObjects = 19;
constexpr int32_t kStatPropertyCalls = 20;
constexpr int32_t kStatPatternCalls = 21;
constexpr int32_t kStatClosed = 22;
constexpr int32_t kStatFocusedId = 23;

constexpr int32_t kGlobalLiveHosts = 0;
constexpr int32_t kGlobalLiveWindows = 1;
constexpr int32_t kGlobalLiveProviderObjects = 2;
constexpr int32_t kGlobalLiveClientElements = 3;
constexpr int32_t kGlobalComCreates = 4;
constexpr int32_t kGlobalComDestroys = 5;
constexpr int32_t kGlobalComAddRefs = 6;
constexpr int32_t kGlobalComReleaseCalls = 7;
constexpr int32_t kGlobalWmGetObject = 8;
constexpr int32_t kGlobalActionTimeouts = 9;
constexpr int32_t kGlobalLiveClients = 10;

std::atomic<int32_t> g_live_hosts{0};
std::atomic<int32_t> g_live_windows{0};
std::atomic<int32_t> g_live_provider_objects{0};
std::atomic<int32_t> g_live_client_elements{0};
std::atomic<int32_t> g_live_clients{0};
std::atomic<int32_t> g_total_com_creates{0};
std::atomic<int32_t> g_total_com_destroys{0};
std::atomic<int32_t> g_total_com_addrefs{0};
std::atomic<int32_t> g_total_com_release_calls{0};
std::atomic<int32_t> g_total_wm_getobject{0};
std::atomic<int32_t> g_total_action_timeouts{0};
std::atomic<int32_t> g_live_root_providers{0};
std::atomic<int32_t> g_live_child_providers{0};
std::atomic<int32_t> g_live_event_providers{0};
std::atomic<int32_t> g_live_hook_providers{0};
std::atomic<uint32_t> g_next_session_id{1};
std::atomic<uint32_t> g_next_host_serial{1};

#if defined(_MSC_VER)
static __declspec(thread) int32_t g_last_stage = kStageNone;
static __declspec(thread) int32_t g_last_hresult = 0;
#else
static thread_local int32_t g_last_stage = kStageNone;
static thread_local int32_t g_last_hresult = 0;
#endif

static void set_last_error(int32_t stage, int32_t hresult) {
  g_last_stage = stage;
  g_last_hresult = hresult;
}

static std::wstring utf8_to_wide(const uint8_t *data, int32_t len) {
  if (!data || len <= 0)
    return std::wstring();
  int n = MultiByteToWideChar(CP_UTF8, 0, reinterpret_cast<const char *>(data),
                              len, nullptr, 0);
  if (n <= 0)
    return std::wstring();
  std::wstring out((size_t)n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, reinterpret_cast<const char *>(data), len,
                      &out[0], n);
  return out;
}

static std::string wide_to_utf8(const wchar_t *data, int len) {
  if (!data || len <= 0)
    return std::string();
  int n = WideCharToMultiByte(CP_UTF8, 0, data, len, nullptr, 0, nullptr,
                              nullptr);
  if (n <= 0)
    return std::string();
  std::string out((size_t)n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, data, len, &out[0], n, nullptr, nullptr);
  return out;
}

static std::string wide_to_utf8(const std::wstring &w) {
  return wide_to_utf8(w.data(), (int)w.size());
}

static moonbit_bytes_t bytes_from_utf8(const std::string &s) {
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)s.size(), 0);
  if (out && !s.empty())
    memcpy(out, s.data(), s.size());
  return out;
}

struct SnapshotNode {
  int32_t id = 0;
  int32_t role = 0;
  std::wstring name;
  std::wstring value;
  double x = 0.0;
  double y = 0.0;
  double w = 0.0;
  double h = 0.0;
  bool enabled = true;
  bool focusable = false;
  int32_t parent = 0;
  uint32_t patterns = 0;
  std::vector<int32_t> children;
};

struct Snapshot {
  uint64_t generation = 0;
  int32_t root_id = 0;
  std::map<int32_t, SnapshotNode> nodes;
  std::vector<int32_t> order;
};

struct StagingNode {
  int32_t id = 0;
  int32_t role = 0;
  std::wstring name;
  std::wstring value;
  double x = 0.0;
  double y = 0.0;
  double w = 0.0;
  double h = 0.0;
  bool enabled = true;
  bool focusable = false;
  int32_t parent = 0;
  uint32_t patterns = 0;
};

struct ActionRecord {
  int32_t kind = 0;
  int32_t node_id = 0;
  bool on_ui_thread = false;
  bool success = false;
  std::string name;
};

class CairnUiaElement;
struct CairnUiaHost;

struct CairnUiaHost {
  uint32_t magic = kHostMagic;
  std::atomic<int32_t> refs{1};
  std::atomic<bool> invalidated{false};
  std::atomic<bool> close_requested{false};
  std::atomic<uintptr_t> hwnd{0};
  std::atomic<uint32_t> ui_thread_id{0};
  std::atomic<int32_t> dpi{96};
  std::atomic<int32_t> width_px{0};
  std::atomic<int32_t> height_px{0};
  uint32_t serial = 0;
  uint32_t session_id = 0;

  std::mutex mutex;
  std::shared_ptr<const Snapshot> snapshot;
  std::vector<StagingNode> staging;
  bool staging_active = false;
  int32_t focused_id = 0;
  uint64_t snapshot_generation = 0;
  std::vector<ActionRecord> actions;
  CairnUiaElement *root_provider = nullptr;

  std::atomic<int32_t> wm_getobject_count{0};
  std::atomic<int32_t> wm_getobject_ui_thread{0};
  std::atomic<int32_t> late_calls{0};
  std::atomic<int32_t> removed_calls{0};
  std::atomic<int32_t> snapshot_publishes{0};
  std::atomic<int32_t> cross_thread_actions{0};
  std::atomic<int32_t> ui_thread_actions{0};
  std::atomic<int32_t> invoke_actions{0};
  std::atomic<int32_t> focus_actions{0};
  std::atomic<int32_t> action_timeouts{0};
  std::atomic<int32_t> action_mismatches{0};
  std::atomic<int32_t> events_attempted{0};
  std::atomic<int32_t> events_raised{0};
  std::atomic<int32_t> last_event_hresult{0};
  std::atomic<int32_t> com_creates{0};
  std::atomic<int32_t> com_destroys{0};
  std::atomic<int32_t> com_addrefs{0};
  std::atomic<int32_t> com_release_calls{0};
  std::atomic<int32_t> live_provider_objects{0};
  std::atomic<int32_t> property_calls{0};
  std::atomic<int32_t> pattern_calls{0};
  std::atomic<int32_t> action_delay_ms{0};
  std::atomic<int32_t> ui_create_stage{0};
  std::atomic<int32_t> ui_create_hresult{0};

  HANDLE ui_ready_event = nullptr;
  HANDLE ui_done_event = nullptr;
  HANDLE window_closed_event = nullptr;
  std::atomic<bool> window_closed{false};
  std::thread ui_thread;
  bool ui_thread_joined = false;

  ~CairnUiaHost();
};

struct ActionPayload {
  std::atomic<int32_t> refs{2};
  int32_t kind = 0;
  int32_t node_id = 0;
  int32_t caller_thread_id = 0;
  int32_t result = 0;
  int32_t executed_on_ui_thread = 0;
  void add_ref() { refs.fetch_add(1); }
  void release() {
    if (refs.fetch_sub(1) == 1)
      delete this;
  }
};

struct PublishPayload {
  std::atomic<int32_t> refs{2};
  std::shared_ptr<const Snapshot> snapshot;
  int32_t result = 0;
  void add_ref() { refs.fetch_add(1); }
  void release() {
    if (refs.fetch_sub(1) == 1)
      delete this;
  }
};

int32_t host_execute_action_on_ui(CairnUiaHost *host, ActionPayload *p);

class CairnUiaElement : public IRawElementProviderSimple,
                        public IRawElementProviderFragment,
                        public IRawElementProviderFragmentRoot,
                        public IInvokeProvider {
public:
  CairnUiaElement(CairnUiaHost *host, int32_t node_id, bool is_root,
                  int32_t debug_tag = 0);
  ~CairnUiaElement();

  // IUnknown
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override;
  ULONG STDMETHODCALLTYPE AddRef() override;
  ULONG STDMETHODCALLTYPE Release() override;

  // IRawElementProviderSimple
  HRESULT STDMETHODCALLTYPE get_ProviderOptions(
      ProviderOptions *pRetVal) override;
  HRESULT STDMETHODCALLTYPE GetPatternProvider(
      PATTERNID patternId, IUnknown **pRetVal) override;
  HRESULT STDMETHODCALLTYPE GetPropertyValue(PROPERTYID propertyId,
                                             VARIANT *pRetVal) override;
  HRESULT STDMETHODCALLTYPE get_HostRawElementProvider(
      IRawElementProviderSimple **pRetVal) override;

  // IRawElementProviderFragment
  HRESULT STDMETHODCALLTYPE Navigate(
      NavigateDirection direction,
      IRawElementProviderFragment **pRetVal) override;
  HRESULT STDMETHODCALLTYPE GetRuntimeId(SAFEARRAY **pRetVal) override;
  HRESULT STDMETHODCALLTYPE get_BoundingRectangle(UiaRect *pRetVal) override;
  HRESULT STDMETHODCALLTYPE GetEmbeddedFragmentRoots(
      SAFEARRAY **pRetVal) override;
  HRESULT STDMETHODCALLTYPE SetFocus() override;
  HRESULT STDMETHODCALLTYPE get_FragmentRoot(
      IRawElementProviderFragmentRoot **pRetVal) override;

  // IRawElementProviderFragmentRoot
  HRESULT STDMETHODCALLTYPE ElementProviderFromPoint(
      double x, double y, IRawElementProviderFragment **pRetVal) override;
  HRESULT STDMETHODCALLTYPE GetFocus(
      IRawElementProviderFragment **pRetVal) override;

  // IInvokeProvider
  HRESULT STDMETHODCALLTYPE Invoke() override;

  bool is_root() const { return is_root_; }
  int32_t node_id() const { return node_id_; }
  CairnUiaHost *host() const { return host_; }

private:
  bool resolve_node(std::shared_ptr<const Snapshot> &snap, int32_t &id,
                    const SnapshotNode *&node, HRESULT &hr);
  HRESULT make_child(int32_t id, IRawElementProviderFragment **out);

  std::atomic<LONG> refs_{1};
  CairnUiaHost *host_ = nullptr;
  int32_t node_id_ = 0;
  bool is_root_ = false;
  int32_t debug_tag_ = 0;
};

// Host helper functions ------------------------------------------------------

static void host_add_ref(CairnUiaHost *host) { host->refs.fetch_add(1); }

static void host_release(CairnUiaHost *host) {
  if (host->refs.fetch_sub(1) == 1)
    delete host;
}

static CairnUiaHost *host_from_handle(uint64_t handle) {
  if (!handle)
    return nullptr;
  CairnUiaHost *host = reinterpret_cast<CairnUiaHost *>((uintptr_t)handle);
  if (host->magic != kHostMagic)
    return nullptr;
  return host;
}

static bool host_get_root_provider_addref(CairnUiaHost *host,
                                          CairnUiaElement **out) {
  if (!host || !out)
    return false;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (host->invalidated.load() || !host->root_provider)
    return false;
  host->root_provider->AddRef();
  *out = host->root_provider;
  return true;
}

static void host_release_root_provider(CairnUiaHost *host) {
  if (!host)
    return;
  CairnUiaElement *root = nullptr;
  {
    std::lock_guard<std::mutex> lock(host->mutex);
    root = host->root_provider;
    host->root_provider = nullptr;
  }
  if (root)
    root->Release();
}

static double host_dpi_scale(CairnUiaHost *host) {
  int32_t dpi = host->dpi.load();
  return dpi > 0 ? (double)dpi / 96.0 : 1.0;
}

static void host_node_screen_rect(CairnUiaHost *host, const SnapshotNode &n,
                                  double &left, double &top, double &width,
                                  double &height) {
  double scale = host_dpi_scale(host);
  double ox = 0.0, oy = 0.0;
  HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
  if (hwnd) {
    POINT pt = {0, 0};
    if (ClientToScreen(hwnd, &pt)) {
      ox = (double)pt.x;
      oy = (double)pt.y;
    }
  }
  left = ox + n.x * scale;
  top = oy + n.y * scale;
  width = n.w * scale;
  height = n.h * scale;
}

static bool host_is_focused(CairnUiaHost *host, int32_t node_id) {
  std::lock_guard<std::mutex> lock(host->mutex);
  return host->focused_id != 0 && host->focused_id == node_id;
}

static void host_raise_event_id(CairnUiaHost *host, int32_t node_id,
                                EVENTID event_id) {
  if (!host || host->invalidated.load())
    return;
  host->events_attempted.fetch_add(1);
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, node_id, false, 2);
  if (!el)
    return;
  HRESULT hr = UiaRaiseAutomationEvent(
      static_cast<IRawElementProviderSimple *>(el), event_id);
  host->last_event_hresult.store((int32_t)hr);
  if (SUCCEEDED(hr))
    host->events_raised.fetch_add(1);
  el->Release();
}

static void host_raise_property_changed(CairnUiaHost *host, int32_t node_id,
                                        PROPERTYID property_id,
                                        const wchar_t *old_text,
                                        const wchar_t *new_text) {
  if (!host || host->invalidated.load())
    return;
  host->events_attempted.fetch_add(1);
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, node_id, false, 2);
  if (!el)
    return;
  VARIANT old_v;
  VARIANT new_v;
  VariantInit(&old_v);
  VariantInit(&new_v);
  old_v.vt = VT_BSTR;
  old_v.bstrVal = SysAllocString(old_text ? old_text : L"");
  new_v.vt = VT_BSTR;
  new_v.bstrVal = SysAllocString(new_text ? new_text : L"");
  HRESULT hr = UiaRaiseAutomationPropertyChangedEvent(
      static_cast<IRawElementProviderSimple *>(el), property_id, old_v, new_v);
  host->last_event_hresult.store((int32_t)hr);
  if (SUCCEEDED(hr))
    host->events_raised.fetch_add(1);
  VariantClear(&old_v);
  VariantClear(&new_v);
  el->Release();
}

static void host_raise_focus_property(CairnUiaHost *host, int32_t node_id,
                                      bool old_focus, bool new_focus) {
  if (!host || host->invalidated.load())
    return;
  host->events_attempted.fetch_add(1);
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, node_id, false, 2);
  if (!el)
    return;
  VARIANT old_v;
  VARIANT new_v;
  VariantInit(&old_v);
  VariantInit(&new_v);
  old_v.vt = VT_BOOL;
  old_v.boolVal = old_focus ? VARIANT_TRUE : VARIANT_FALSE;
  new_v.vt = VT_BOOL;
  new_v.boolVal = new_focus ? VARIANT_TRUE : VARIANT_FALSE;
  HRESULT hr = UiaRaiseAutomationPropertyChangedEvent(
      static_cast<IRawElementProviderSimple *>(el),
      UIA_HasKeyboardFocusPropertyId, old_v, new_v);
  host->last_event_hresult.store((int32_t)hr);
  if (SUCCEEDED(hr))
    host->events_raised.fetch_add(1);
  el->Release();
}

static void host_raise_structure(CairnUiaHost *host, int32_t parent_id,
                                 StructureChangeType change, int32_t child_id) {
  if (!host || host->invalidated.load())
    return;
  host->events_attempted.fetch_add(1);
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, parent_id, false, 2);
  if (!el)
    return;
  int runtime_id[3];
  runtime_id[0] = UiaAppendRuntimeId;
  runtime_id[1] = (int)host->session_id;
  runtime_id[2] = child_id;
  HRESULT hr = UiaRaiseStructureChangedEvent(
      static_cast<IRawElementProviderSimple *>(el), change, runtime_id, 3);
  host->last_event_hresult.store((int32_t)hr);
  if (SUCCEEDED(hr))
    host->events_raised.fetch_add(1);
  el->Release();
}

// Provider element implementation -------------------------------------------

CairnUiaElement::CairnUiaElement(CairnUiaHost *host, int32_t node_id,
                                 bool is_root, int32_t debug_tag)
    : host_(host), node_id_(node_id), is_root_(is_root),
      debug_tag_(debug_tag) {
  host_add_ref(host_);
  host_->com_creates.fetch_add(1);
  host_->live_provider_objects.fetch_add(1);
  g_total_com_creates.fetch_add(1);
  g_live_provider_objects.fetch_add(1);
  if (debug_tag == 1)
    g_live_child_providers.fetch_add(1);
  else if (debug_tag == 2)
    g_live_event_providers.fetch_add(1);
  else if (debug_tag == 3)
    g_live_hook_providers.fetch_add(1);
  else
    g_live_root_providers.fetch_add(1);
}

CairnUiaElement::~CairnUiaElement() = default;

HRESULT STDMETHODCALLTYPE CairnUiaElement::QueryInterface(REFIID riid,
                                                         void **ppvObject) {
  if (!ppvObject)
    return E_POINTER;
  *ppvObject = nullptr;
  if (IsEqualIID(riid, __uuidof(IUnknown)) ||
      IsEqualIID(riid, __uuidof(IRawElementProviderSimple))) {
    *ppvObject = static_cast<IRawElementProviderSimple *>(this);
  } else if (IsEqualIID(riid, __uuidof(IRawElementProviderFragment))) {
    *ppvObject = static_cast<IRawElementProviderFragment *>(this);
  } else if (IsEqualIID(riid, __uuidof(IRawElementProviderFragmentRoot))) {
    if (!is_root_)
      return E_NOINTERFACE;
    *ppvObject = static_cast<IRawElementProviderFragmentRoot *>(this);
  } else if (IsEqualIID(riid, __uuidof(IInvokeProvider))) {
    *ppvObject = static_cast<IInvokeProvider *>(this);
  } else {
    return E_NOINTERFACE;
  }
  AddRef();
  return S_OK;
}

ULONG STDMETHODCALLTYPE CairnUiaElement::AddRef() {
  host_->com_addrefs.fetch_add(1);
  g_total_com_addrefs.fetch_add(1);
  return (ULONG)refs_.fetch_add(1) + 1;
}

ULONG STDMETHODCALLTYPE CairnUiaElement::Release() {
  LONG now = refs_.fetch_sub(1) - 1;
  host_->com_release_calls.fetch_add(1);
  g_total_com_release_calls.fetch_add(1);
  if (now == 0) {
    host_->com_destroys.fetch_add(1);
    host_->live_provider_objects.fetch_sub(1);
    g_total_com_destroys.fetch_add(1);
    g_live_provider_objects.fetch_sub(1);
    if (debug_tag_ == 1)
      g_live_child_providers.fetch_sub(1);
    else if (debug_tag_ == 2)
      g_live_event_providers.fetch_sub(1);
    else if (debug_tag_ == 3)
      g_live_hook_providers.fetch_sub(1);
    else
      g_live_root_providers.fetch_sub(1);
    CairnUiaHost *host = host_;
    delete this;
    host_release(host);
    return 0;
  }
  return (ULONG)now;
}

bool CairnUiaElement::resolve_node(std::shared_ptr<const Snapshot> &snap,
                                   int32_t &id, const SnapshotNode *&node,
                                   HRESULT &hr) {
  node = nullptr;
  if (host_->invalidated.load()) {
    host_->late_calls.fetch_add(1);
    hr = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
    return false;
  }
  std::shared_ptr<const Snapshot> s;
  {
    std::lock_guard<std::mutex> lock(host_->mutex);
    s = host_->snapshot;
    id = is_root_ ? (s ? s->root_id : 0) : node_id_;
  }
  if (!s || id <= 0) {
    host_->removed_calls.fetch_add(1);
    hr = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
    return false;
  }
  auto it = s->nodes.find(id);
  if (it == s->nodes.end()) {
    host_->removed_calls.fetch_add(1);
    hr = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
    return false;
  }
  snap = s;
  node = &it->second;
  hr = S_OK;
  return true;
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::get_ProviderOptions(ProviderOptions *pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal =
      (ProviderOptions)(ProviderOptions_ServerSideProvider |
                        ProviderOptions_UseComThreading);
  return S_OK;
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::GetPatternProvider(PATTERNID patternId, IUnknown **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  host_->pattern_calls.fetch_add(1);
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;
  if (patternId == UIA_InvokePatternId && (node->patterns & kPatternInvoke)) {
    return QueryInterface(__uuidof(IInvokeProvider),
                          reinterpret_cast<void **>(pRetVal));
  }
  return S_OK;
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::GetPropertyValue(PROPERTYID propertyId, VARIANT *pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  VariantInit(pRetVal);
  host_->property_calls.fetch_add(1);
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;

  switch (propertyId) {
  case UIA_NamePropertyId:
    pRetVal->vt = VT_BSTR;
    pRetVal->bstrVal = SysAllocStringLen(node->name.data(),
                                         (UINT)node->name.size());
    return pRetVal->bstrVal ? S_OK : E_OUTOFMEMORY;
  case UIA_ControlTypePropertyId:
    pRetVal->vt = VT_I4;
    switch (node->role) {
    case 0:
      pRetVal->lVal = UIA_WindowControlTypeId;
      break;
    case 1:
      pRetVal->lVal = UIA_ButtonControlTypeId;
      break;
    case 2:
      pRetVal->lVal = UIA_TextControlTypeId;
      break;
    case 3:
      pRetVal->lVal = UIA_ListControlTypeId;
      break;
    case 4:
      pRetVal->lVal = UIA_ListItemControlTypeId;
      break;
    case 5:
      pRetVal->lVal = UIA_CheckBoxControlTypeId;
      break;
    case 6:
      pRetVal->lVal = UIA_SliderControlTypeId;
      break;
    default:
      pRetVal->lVal = UIA_GroupControlTypeId;
      break;
    }
    return S_OK;
  case UIA_IsEnabledPropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal = node->enabled ? VARIANT_TRUE : VARIANT_FALSE;
    return S_OK;
  case UIA_IsKeyboardFocusablePropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal = node->focusable ? VARIANT_TRUE : VARIANT_FALSE;
    return S_OK;
  case UIA_HasKeyboardFocusPropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal = host_is_focused(host_, id) ? VARIANT_TRUE
                                                  : VARIANT_FALSE;
    return S_OK;
  case UIA_IsInvokePatternAvailablePropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal =
        (node->patterns & kPatternInvoke) ? VARIANT_TRUE : VARIANT_FALSE;
    return S_OK;
  case UIA_IsControlElementPropertyId:
  case UIA_IsContentElementPropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal = VARIANT_TRUE;
    return S_OK;
  case UIA_IsOffscreenPropertyId:
    pRetVal->vt = VT_BOOL;
    pRetVal->boolVal = VARIANT_FALSE;
    return S_OK;
  case UIA_ProcessIdPropertyId:
    pRetVal->vt = VT_I4;
    pRetVal->lVal = (long)GetCurrentProcessId();
    return S_OK;
  case UIA_AutomationIdPropertyId: {
    std::wstring aid = L"cairn-node-" + std::to_wstring(id);
    pRetVal->vt = VT_BSTR;
    pRetVal->bstrVal = SysAllocStringLen(aid.data(), (UINT)aid.size());
    return pRetVal->bstrVal ? S_OK : E_OUTOFMEMORY;
  }
  case UIA_ClassNamePropertyId: {
    const wchar_t *cls = L"CairnUI";
    pRetVal->vt = VT_BSTR;
    pRetVal->bstrVal = SysAllocString(cls);
    return pRetVal->bstrVal ? S_OK : E_OUTOFMEMORY;
  }
  case UIA_FrameworkIdPropertyId: {
    const wchar_t *fw = L"CairnUI";
    pRetVal->vt = VT_BSTR;
    pRetVal->bstrVal = SysAllocString(fw);
    return pRetVal->bstrVal ? S_OK : E_OUTOFMEMORY;
  }
  case UIA_ProviderDescriptionPropertyId: {
    const wchar_t *desc = L"Cairn UI D03 raw provider";
    pRetVal->vt = VT_BSTR;
    pRetVal->bstrVal = SysAllocString(desc);
    return pRetVal->bstrVal ? S_OK : E_OUTOFMEMORY;
  }
  case UIA_BoundingRectanglePropertyId: {
    double left, top, width, height;
    host_node_screen_rect(host_, *node, left, top, width, height);
    SAFEARRAY *sa = SafeArrayCreateVector(VT_R8, 0, 4);
    if (!sa)
      return E_OUTOFMEMORY;
    double *data = nullptr;
    if (FAILED(SafeArrayAccessData(sa, (void **)&data))) {
      SafeArrayDestroy(sa);
      return E_OUTOFMEMORY;
    }
    data[0] = left;
    data[1] = top;
    data[2] = width;
    data[3] = height;
    SafeArrayUnaccessData(sa);
    pRetVal->vt = VT_ARRAY | VT_R8;
    pRetVal->parray = sa;
    return S_OK;
  }
  default:
    return S_OK;
  }
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::get_HostRawElementProvider(
    IRawElementProviderSimple **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  if (host_->invalidated.load()) {
    host_->late_calls.fetch_add(1);
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  }
  if (!is_root_)
    return S_OK;
  HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host_->hwnd.load());
  if (!hwnd)
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  return UiaHostProviderFromHwnd(hwnd, pRetVal);
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::Navigate(NavigateDirection direction,
                          IRawElementProviderFragment **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;

  int32_t target = 0;
  switch (direction) {
  case NavigateDirection_Parent:
    target = node->parent;
    break;
  case NavigateDirection_NextSibling:
  case NavigateDirection_PreviousSibling: {
    int32_t parent = node->parent;
    if (parent != 0) {
      auto pit = snap->nodes.find(parent);
      if (pit != snap->nodes.end()) {
        const auto &kids = pit->second.children;
        for (size_t i = 0; i < kids.size(); ++i) {
          if (kids[i] == id) {
            if (direction == NavigateDirection_NextSibling &&
                i + 1 < kids.size())
              target = kids[i + 1];
            else if (direction == NavigateDirection_PreviousSibling && i > 0)
              target = kids[i - 1];
            break;
          }
        }
      }
    }
    break;
  }
  case NavigateDirection_FirstChild:
    if (!node->children.empty())
      target = node->children.front();
    break;
  case NavigateDirection_LastChild:
    if (!node->children.empty())
      target = node->children.back();
    break;
  default:
    return E_INVALIDARG;
  }
  if (target <= 0)
    return S_OK;
  if (snap->nodes.find(target) == snap->nodes.end())
    return S_OK;
  return make_child(target, pRetVal);
}

HRESULT CairnUiaElement::make_child(int32_t id,
                                    IRawElementProviderFragment **out) {
  if (!out)
    return E_POINTER;
  *out = nullptr;
  CairnUiaElement *child = new (std::nothrow)
      CairnUiaElement(host_, id, false, 1);
  if (!child)
    return E_OUTOFMEMORY;
  *out = static_cast<IRawElementProviderFragment *>(child);
  return S_OK;
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::GetRuntimeId(SAFEARRAY **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;
  SAFEARRAY *sa = SafeArrayCreateVector(VT_I4, 0, 3);
  if (!sa)
    return E_OUTOFMEMORY;
  int *data = nullptr;
  if (FAILED(SafeArrayAccessData(sa, (void **)&data))) {
    SafeArrayDestroy(sa);
    return E_OUTOFMEMORY;
  }
  data[0] = UiaAppendRuntimeId;
  data[1] = (int)host_->session_id;
  data[2] = id;
  SafeArrayUnaccessData(sa);
  *pRetVal = sa;
  return S_OK;
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::get_BoundingRectangle(UiaRect *pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;
  double left, top, width, height;
  host_node_screen_rect(host_, *node, left, top, width, height);
  pRetVal->left = left;
  pRetVal->top = top;
  pRetVal->width = width;
  pRetVal->height = height;
  return S_OK;
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::GetEmbeddedFragmentRoots(SAFEARRAY **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  if (host_->invalidated.load()) {
    host_->late_calls.fetch_add(1);
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  }
  return S_OK;
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::SetFocus() {
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;
  if (!node->focusable)
    return (HRESULT)UIA_E_NOTSUPPORTED;
  if (!node->enabled)
    return (HRESULT)UIA_E_ELEMENTNOTENABLED;

  ActionPayload *p = new (std::nothrow) ActionPayload();
  if (!p)
    return E_OUTOFMEMORY;
  p->kind = kActionFocus;
  p->node_id = id;
  p->caller_thread_id = (int32_t)GetCurrentThreadId();

  HRESULT result = S_OK;
  if (GetCurrentThreadId() == host_->ui_thread_id.load()) {
    result = (HRESULT)host_execute_action_on_ui(host_, p);
  } else {
    HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host_->hwnd.load());
    if (!hwnd || host_->invalidated.load()) {
      host_->late_calls.fetch_add(1);
      result = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
    } else {
      DWORD_PTR out = 0;
      LRESULT lr = SendMessageTimeoutW(hwnd, kMsgAction, 0, (LPARAM)p,
                                       SMTO_NORMAL, 5000, &out);
      if (lr == 0) {
        DWORD err = GetLastError();
        if (err == ERROR_TIMEOUT) {
          host_->action_timeouts.fetch_add(1);
          g_total_action_timeouts.fetch_add(1);
          result = (HRESULT)UIA_E_TIMEOUT;
        } else {
          result = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
        }
      } else {
        result = (HRESULT)p->result;
      }
    }
  }
  p->release();
  return result;
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::get_FragmentRoot(
    IRawElementProviderFragmentRoot **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  CairnUiaElement *root = nullptr;
  if (!host_get_root_provider_addref(host_, &root)) {
    if (host_->invalidated.load())
      host_->late_calls.fetch_add(1);
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  }
  *pRetVal = static_cast<IRawElementProviderFragmentRoot *>(root);
  return S_OK;
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::ElementProviderFromPoint(
    double x, double y, IRawElementProviderFragment **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  if (host_->invalidated.load()) {
    host_->late_calls.fetch_add(1);
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  }
  std::shared_ptr<const Snapshot> snap;
  {
    std::lock_guard<std::mutex> lock(host_->mutex);
    snap = host_->snapshot;
  }
  if (!snap)
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  int32_t best = 0;
  double best_area = 0.0;
  for (int32_t nid : snap->order) {
    auto it = snap->nodes.find(nid);
    if (it == snap->nodes.end())
      continue;
    double left, top, width, height;
    host_node_screen_rect(host_, it->second, left, top, width, height);
    if (x >= left && x < left + width && y >= top && y < top + height) {
      double area = width * height;
      if (best == 0 || area <= best_area) {
        best = nid;
        best_area = area;
      }
    }
  }
  if (best == 0)
    return S_OK;
  return make_child(best, pRetVal);
}

HRESULT STDMETHODCALLTYPE
CairnUiaElement::GetFocus(IRawElementProviderFragment **pRetVal) {
  if (!pRetVal)
    return E_POINTER;
  *pRetVal = nullptr;
  if (host_->invalidated.load()) {
    host_->late_calls.fetch_add(1);
    return (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
  }
  int32_t focused = 0;
  {
    std::lock_guard<std::mutex> lock(host_->mutex);
    focused = host_->focused_id;
  }
  if (focused == 0)
    return S_OK;
  return make_child(focused, pRetVal);
}

HRESULT STDMETHODCALLTYPE CairnUiaElement::Invoke() {
  std::shared_ptr<const Snapshot> snap;
  int32_t id = 0;
  const SnapshotNode *node = nullptr;
  HRESULT hr = S_OK;
  if (!resolve_node(snap, id, node, hr))
    return hr;
  if (!node->enabled)
    return (HRESULT)UIA_E_ELEMENTNOTENABLED;
  if (!(node->patterns & kPatternInvoke))
    return (HRESULT)UIA_E_NOTSUPPORTED;

  ActionPayload *p = new (std::nothrow) ActionPayload();
  if (!p)
    return E_OUTOFMEMORY;
  p->kind = kActionInvoke;
  p->node_id = id;
  p->caller_thread_id = (int32_t)GetCurrentThreadId();

  HRESULT result = S_OK;
  if (GetCurrentThreadId() == host_->ui_thread_id.load()) {
    result = (HRESULT)host_execute_action_on_ui(host_, p);
  } else {
    HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host_->hwnd.load());
    if (!hwnd || host_->invalidated.load()) {
      host_->late_calls.fetch_add(1);
      result = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
    } else {
      DWORD_PTR out = 0;
      LRESULT lr = SendMessageTimeoutW(hwnd, kMsgAction, 0, (LPARAM)p,
                                       SMTO_NORMAL, 5000, &out);
      if (lr == 0) {
        DWORD err = GetLastError();
        if (err == ERROR_TIMEOUT) {
          host_->action_timeouts.fetch_add(1);
          g_total_action_timeouts.fetch_add(1);
          result = (HRESULT)UIA_E_TIMEOUT;
        } else {
          result = (HRESULT)UIA_E_ELEMENTNOTAVAILABLE;
        }
      } else {
        result = (HRESULT)p->result;
      }
    }
  }
  p->release();
  return result;
}

// Host message processing and lifecycle --------------------------------------

int32_t host_execute_action_on_ui(CairnUiaHost *host, ActionPayload *p) {
  if (!host || !p)
    return (int32_t)E_INVALIDARG;
  int32_t result = (int32_t)E_FAIL;
  bool ok = false;
  int32_t focused_old = 0;
  std::wstring node_name;
  bool raise_invoke = false;
  bool raise_focus = false;
  int32_t delay = host->action_delay_ms.load();
  {
    std::lock_guard<std::mutex> lock(host->mutex);
    if (delay > 0)
      Sleep((DWORD)delay);
    if (host->invalidated.load() || !host->snapshot) {
      host->late_calls.fetch_add(1);
      result = (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
    } else {
      const SnapshotNode *node = nullptr;
      auto it = host->snapshot->nodes.find(p->node_id);
      if (it == host->snapshot->nodes.end()) {
        host->removed_calls.fetch_add(1);
        result = (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
      } else {
        node = &it->second;
        if (!node->enabled) {
          result = (int32_t)UIA_E_ELEMENTNOTENABLED;
        } else if (p->kind == kActionInvoke) {
          if (!(node->patterns & kPatternInvoke)) {
            result = (int32_t)UIA_E_NOTSUPPORTED;
          } else {
            host->invoke_actions.fetch_add(1);
            node_name = node->name;
            result = (int32_t)S_OK;
            ok = true;
            raise_invoke = true;
          }
        } else if (p->kind == kActionFocus) {
          if (!node->focusable) {
            result = (int32_t)UIA_E_NOTSUPPORTED;
          } else if (!node->enabled) {
            result = (int32_t)UIA_E_ELEMENTNOTENABLED;
          } else {
            focused_old = host->focused_id;
            host->focused_id = p->node_id;
            host->focus_actions.fetch_add(1);
            node_name = node->name;
            result = (int32_t)S_OK;
            ok = true;
            raise_focus = true;
          }
        } else {
          result = (int32_t)E_INVALIDARG;
        }
      }
    }
    if (ok) {
      ActionRecord rec;
      rec.kind = p->kind;
      rec.node_id = p->node_id;
      rec.on_ui_thread =
          (GetCurrentThreadId() == host->ui_thread_id.load());
      rec.success = true;
      rec.name = wide_to_utf8(node_name);
      if (host->actions.size() < 512)
        host->actions.push_back(rec);
    }
  }

  bool on_ui = (GetCurrentThreadId() == host->ui_thread_id.load());
  if (on_ui)
    host->ui_thread_actions.fetch_add(1);
  else
    host->action_mismatches.fetch_add(1);
  if (p->caller_thread_id != (int32_t)host->ui_thread_id.load())
    host->cross_thread_actions.fetch_add(1);
  p->executed_on_ui_thread = on_ui ? 1 : 0;
  p->result = result;

  if (raise_invoke)
    host_raise_event_id(host, p->node_id, UIA_Invoke_InvokedEventId);
  if (raise_focus) {
    host_raise_event_id(host, p->node_id, UIA_AutomationFocusChangedEventId);
    host_raise_focus_property(host, p->node_id, false, true);
    if (focused_old != 0 && focused_old != p->node_id)
      host_raise_focus_property(host, focused_old, true, false);
  }
  return result;
}

int32_t host_apply_publish_on_ui(
    CairnUiaHost *host,
    const std::shared_ptr<const Snapshot> &snapshot) {
  if (!host || !snapshot)
    return (int32_t)E_INVALIDARG;
  if (host->invalidated.load())
    return (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
  std::shared_ptr<const Snapshot> old_snap;
  int32_t focused = 0;
  bool focus_cleared = false;
  {
    std::lock_guard<std::mutex> lock(host->mutex);
    old_snap = host->snapshot;
    host->snapshot = snapshot;
    host->snapshot_publishes.fetch_add(1);
    if (host->focused_id != 0 &&
        snapshot->nodes.find(host->focused_id) == snapshot->nodes.end()) {
      focused = host->focused_id;
      host->focused_id = 0;
      focus_cleared = true;
    }
  }

  int32_t root_id = snapshot->root_id;
  if (old_snap && old_snap->root_id != 0) {
    // Removed nodes -> structure change on the nearest surviving parent/root.
    for (const auto &kv : old_snap->nodes) {
      if (snapshot->nodes.find(kv.first) == snapshot->nodes.end()) {
        int32_t parent = kv.second.parent;
        if (parent == 0 || snapshot->nodes.find(parent) == snapshot->nodes.end())
          parent = root_id;
        host_raise_structure(host, parent, StructureChangeType_ChildRemoved,
                             kv.first);
      }
    }
    for (const auto &kv : snapshot->nodes) {
      if (old_snap->nodes.find(kv.first) == old_snap->nodes.end()) {
        int32_t parent = kv.second.parent;
        if (parent == 0 || snapshot->nodes.find(parent) == snapshot->nodes.end())
          parent = root_id;
        host_raise_structure(host, parent, StructureChangeType_ChildAdded,
                             kv.first);
      }
    }
    for (const auto &kv : snapshot->nodes) {
      auto oit = old_snap->nodes.find(kv.first);
      if (oit == old_snap->nodes.end())
        continue;
      if (oit->second.name != kv.second.name) {
        host_raise_property_changed(host, kv.first, UIA_NamePropertyId,
                                    oit->second.name.c_str(),
                                    kv.second.name.c_str());
      }
    }
  }
  if (focus_cleared)
    host_raise_focus_property(host, focused, true, false);
  return (int32_t)S_OK;
}

// Window proc and UI thread --------------------------------------------------

LRESULT CALLBACK cairn_uia_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_NCCREATE) {
    CREATESTRUCTW *cs = reinterpret_cast<CREATESTRUCTW *>(lp);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
  }
  CairnUiaHost *host = reinterpret_cast<CairnUiaHost *>(
      (intptr_t)GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!host)
    return DefWindowProcW(hwnd, msg, wp, lp);

  switch (msg) {
  case WM_GETOBJECT: {
    if ((LONG_PTR)lp == UiaRootObjectId) {
      host->wm_getobject_count.fetch_add(1);
      g_total_wm_getobject.fetch_add(1);
      if (GetCurrentThreadId() == host->ui_thread_id.load())
        host->wm_getobject_ui_thread.store(1);
      if (host->invalidated.load())
        return 0;
      CairnUiaElement *root = nullptr;
      if (!host_get_root_provider_addref(host, &root))
        return 0;
      LRESULT res = UiaReturnRawElementProvider(
          hwnd, wp, lp, static_cast<IRawElementProviderSimple *>(root));
      root->Release();
      return res;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
  }
  case kMsgAction: {
    ActionPayload *p = reinterpret_cast<ActionPayload *>((intptr_t)lp);
    if (!p) {
      p = reinterpret_cast<ActionPayload *>(wp);
    }
    if (!p)
      return 0;
    int32_t result = host_execute_action_on_ui(host, p);
    p->release(); // UI-thread reference
    return (LRESULT)result;
  }
  case kMsgPublish: {
    PublishPayload *p = reinterpret_cast<PublishPayload *>((intptr_t)lp);
    if (!p) {
      p = reinterpret_cast<PublishPayload *>(wp);
    }
    if (!p)
      return 0;
    int32_t result = host_apply_publish_on_ui(host, p->snapshot);
    p->result = result;
    p->release(); // UI-thread reference
    return (LRESULT)result;
  }
  case kMsgCloseWindow: {
    if (!host->window_closed.exchange(true)) {
      HWND target = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
      if (target) {
        DestroyWindow(target);
        host->hwnd.store(0);
        g_live_windows.fetch_sub(1);
      }
      if (host->window_closed_event)
        SetEvent(host->window_closed_event);
    }
    return 0;
  }
  case kMsgQuit:
    PostQuitMessage(0);
    return 0;
  default:
    return DefWindowProcW(hwnd, msg, wp, lp);
  }
}

std::once_flag g_window_class_once;
bool g_window_class_ok = false;

static void cairn_uia_register_class_once() {
  std::call_once(g_window_class_once, []() {
    WNDCLASSEXW wc;
    memset(&wc, 0, sizeof(wc));
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = cairn_uia_wndproc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.hCursor = LoadCursorW(nullptr, reinterpret_cast<LPCWSTR>(IDC_ARROW));
    wc.lpszClassName = L"CairnUiUiaHiddenWindow";
    if (RegisterClassExW(&wc))
      g_window_class_ok = true;
    else if (GetLastError() == ERROR_CLASS_ALREADY_EXISTS)
      g_window_class_ok = true;
  });
}

static int32_t cairn_uia_query_dpi(HWND hwnd) {
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32) {
    typedef UINT(WINAPI * GetDpiForWindowFn)(HWND);
    GetDpiForWindowFn fn =
        (GetDpiForWindowFn)(void *)GetProcAddress(user32, "GetDpiForWindow");
    if (fn) {
      UINT d = fn(hwnd);
      if (d >= 48 && d <= 1000)
        return (int32_t)d;
    }
  }
  HDC dc = GetDC(nullptr);
  if (dc) {
    int d = GetDeviceCaps(dc, LOGPIXELSX);
    ReleaseDC(nullptr, dc);
    if (d > 0)
      return (int32_t)d;
  }
  return 96;
}

static void cairn_uia_ui_thread_main(CairnUiaHost *host) {
  HRESULT co_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  bool co_ok = SUCCEEDED(co_hr) || co_hr == RPC_E_CHANGED_MODE;
  if (!co_ok) {
    host->ui_create_stage.store(kStageCoInit);
    host->ui_create_hresult.store((int32_t)co_hr);
    SetEvent(host->ui_ready_event);
    return;
  }
  cairn_uia_register_class_once();
  if (!g_window_class_ok) {
    host->ui_create_stage.store(kStageRegisterClass);
    host->ui_create_hresult.store((int32_t)GetLastError());
    if (SUCCEEDED(co_hr))
      CoUninitialize();
    SetEvent(host->ui_ready_event);
    return;
  }
  int w = host->width_px.load() > 0 ? host->width_px.load() : 640;
  int h = host->height_px.load() > 0 ? host->height_px.load() : 480;
  HWND hwnd = CreateWindowExW(0, L"CairnUiUiaHiddenWindow",
                              L"Cairn UI UIA Hidden Window", WS_OVERLAPPEDWINDOW,
                              0, 0, w, h, nullptr, nullptr,
                              GetModuleHandleW(nullptr), host);
  if (!hwnd) {
    host->ui_create_stage.store(kStageCreateWindow);
    host->ui_create_hresult.store((int32_t)GetLastError());
    if (SUCCEEDED(co_hr))
      CoUninitialize();
    SetEvent(host->ui_ready_event);
    return;
  }
  host->hwnd.store((uintptr_t)hwnd);
  host->ui_thread_id.store((uint32_t)GetCurrentThreadId());
  host->dpi.store(cairn_uia_query_dpi(hwnd));
  g_live_windows.fetch_add(1);

  CairnUiaElement *root = new (std::nothrow) CairnUiaElement(host, -1, true);
  if (!root) {
    host->ui_create_stage.store(kStageCreateHost);
    host->ui_create_hresult.store((int32_t)E_OUTOFMEMORY);
    DestroyWindow(hwnd);
    host->hwnd.store(0);
    g_live_windows.fetch_sub(1);
    if (SUCCEEDED(co_hr))
      CoUninitialize();
    SetEvent(host->ui_ready_event);
    return;
  }
  {
    std::lock_guard<std::mutex> lock(host->mutex);
    host->root_provider = root;
  }

  SetEvent(host->ui_ready_event);

  MSG msg;
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }

  {
    CairnUiaElement *root_to_release = nullptr;
    {
      std::lock_guard<std::mutex> lock(host->mutex);
      root_to_release = host->root_provider;
      host->root_provider = nullptr;
    }
    if (root_to_release)
      root_to_release->Release();
    UiaDisconnectAllProviders();
    // COM proxy references to provider elements may be released by UIA on
    // another thread and marshaled back through this STA message queue.
    // Pump until all provider objects are gone (bounded).
    int spins = 0;
    while (host->live_provider_objects.load() > 0 && spins < 1000) {
      MSG pending;
      while (PeekMessageW(&pending, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&pending);
        DispatchMessageW(&pending);
      }
      if (host->live_provider_objects.load() > 0) {
        Sleep(1);
        spins++;
      }
    }
  }
  HWND live_hwnd = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
  if (live_hwnd) {
    if (!host->window_closed.exchange(true))
      g_live_windows.fetch_sub(1);
    DestroyWindow(live_hwnd);
    host->hwnd.store(0);
    if (host->window_closed_event)
      SetEvent(host->window_closed_event);
  }
  if (SUCCEEDED(co_hr))
    CoUninitialize();
  if (host->ui_done_event)
    SetEvent(host->ui_done_event);
}

static void host_close_window(CairnUiaHost *host) {
  if (!host)
    return;
  bool expected = false;
  if (!host->close_requested.compare_exchange_strong(expected, true)) {
    return;
  }
  host->invalidated.store(true);
  if (GetCurrentThreadId() == host->ui_thread_id.load()) {
    HWND target = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
    if (target && !host->window_closed.exchange(true)) {
      DestroyWindow(target);
      host->hwnd.store(0);
      g_live_windows.fetch_sub(1);
      if (host->window_closed_event)
        SetEvent(host->window_closed_event);
    }
    host_release_root_provider(host);
    return;
  }
  HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
  if (hwnd)
    PostMessageW(hwnd, kMsgCloseWindow, 0, 0);
  else if (host->window_closed_event)
    SetEvent(host->window_closed_event);
  if (host->window_closed_event) {
    DWORD w = WaitForSingleObject(host->window_closed_event, 5000);
    if (w == WAIT_TIMEOUT) {
      host->action_timeouts.fetch_add(1);
      g_total_action_timeouts.fetch_add(1);
    }
  }
  host_release_root_provider(host);
}

static void host_stop_thread(CairnUiaHost *host) {
  if (!host || !host->ui_thread.joinable() || host->ui_thread_joined)
    return;
  if (GetCurrentThreadId() == host->ui_thread_id.load())
    return;
  PostThreadMessageW(host->ui_thread_id.load(), WM_QUIT, 0, 0);
  if (host->ui_done_event) {
    DWORD w = WaitForSingleObject(host->ui_done_event, 5000);
    if (w == WAIT_TIMEOUT) {
      host->action_timeouts.fetch_add(1);
      g_total_action_timeouts.fetch_add(1);
    }
  }
  host->ui_thread.join();
  host->ui_thread_joined = true;
}

CairnUiaHost::~CairnUiaHost() {
  if (ui_thread.joinable() && !ui_thread_joined)
    ui_thread.join();
  if (ui_ready_event)
    CloseHandle(ui_ready_event);
  if (ui_done_event)
    CloseHandle(ui_done_event);
  if (window_closed_event)
    CloseHandle(window_closed_event);
  g_live_hosts.fetch_sub(1);
}

// UIA result and client objects ----------------------------------------------

struct CairnUiaResult {
  uint32_t magic = kResultMagic;
  int32_t hresult = 0;
  int32_t stage = kStageNone;
  int32_t int_value = 0;
  int32_t bool_value = 0;
  double rect[4] = {0.0, 0.0, 0.0, 0.0};
  int32_t runtime_ids[8] = {0, 0, 0, 0, 0, 0, 0, 0};
  int32_t runtime_id_len = 0;
  uint64_t element = 0;
  std::string text;
};

struct CairnUiaClient {
  uint32_t magic = kClientMagic;
  IUIAutomation *uia = nullptr;
  bool com_initialized = false;
};

struct CairnUiaClientElement {
  uint32_t magic = kClientElemMagic;
  IUIAutomation *uia = nullptr; // AddRef'd owner for tree walker
  IUIAutomationElement *element = nullptr;
};

static CairnUiaResult *result_new(int32_t stage) {
  CairnUiaResult *r = new (std::nothrow) CairnUiaResult();
  if (r)
    r->stage = stage;
  return r;
}

static CairnUiaResult *result_invalid(uint64_t handle, int32_t stage) {
  CairnUiaResult *r = result_new(stage);
  if (r) {
    r->hresult = (int32_t)E_INVALIDARG;
  }
  (void)handle;
  return r;
}

static CairnUiaResult *result_from_hr(int32_t stage, HRESULT hr) {
  CairnUiaResult *r = result_new(stage);
  if (r)
    r->hresult = (int32_t)hr;
  return r;
}

static bool valid_result(uint64_t handle) {
  if (!handle)
    return false;
  CairnUiaResult *r = reinterpret_cast<CairnUiaResult *>((uintptr_t)handle);
  return r->magic == kResultMagic;
}

static CairnUiaClient *client_from_handle(uint64_t handle) {
  if (!handle)
    return nullptr;
  CairnUiaClient *c = reinterpret_cast<CairnUiaClient *>((uintptr_t)handle);
  return c->magic == kClientMagic ? c : nullptr;
}

static CairnUiaClientElement *client_element_from_handle(uint64_t handle) {
  if (!handle)
    return nullptr;
  CairnUiaClientElement *e =
      reinterpret_cast<CairnUiaClientElement *>((uintptr_t)handle);
  return e->magic == kClientElemMagic ? e : nullptr;
}

static uint64_t client_element_wrap(CairnUiaClient *client,
                                    IUIAutomationElement *element_owned) {
  if (!client || !client->uia || !element_owned) {
    if (element_owned)
      element_owned->Release();
    return 0;
  }
  CairnUiaClientElement *e = new (std::nothrow) CairnUiaClientElement();
  if (!e) {
    element_owned->Release();
    return 0;
  }
  e->uia = client->uia;
  e->uia->AddRef();
  e->element = element_owned; // takes caller's AddRef'd reference
  g_live_client_elements.fetch_add(1);
  return (uint64_t)(uintptr_t)e;
}

static void client_element_release_handle(uint64_t handle) {
  CairnUiaClientElement *e = client_element_from_handle(handle);
  if (!e)
    return;
  e->magic = 0;
  if (e->element)
    e->element->Release();
  if (e->uia)
    e->uia->Release();
  g_live_client_elements.fetch_sub(1);
  delete e;
}

static uint64_t client_element_wrap_with_uia(IUIAutomation *uia,
                                             IUIAutomationElement *element_owned) {
  if (!uia || !element_owned) {
    if (element_owned)
      element_owned->Release();
    return 0;
  }
  CairnUiaClientElement *e = new (std::nothrow) CairnUiaClientElement();
  if (!e) {
    element_owned->Release();
    return 0;
  }
  e->uia = uia;
  e->uia->AddRef();
  e->element = element_owned;
  g_live_client_elements.fetch_add(1);
  return (uint64_t)(uintptr_t)e;
}

static uint64_t host_create_impl(int32_t width_px, int32_t height_px) {
  set_last_error(kStageCreateHost, 0);
  CairnUiaHost *host = new (std::nothrow) CairnUiaHost();
  if (!host) {
    set_last_error(kStageCreateHost, (int32_t)E_OUTOFMEMORY);
    return 0;
  }
  host->width_px.store(width_px > 0 ? width_px : 640);
  host->height_px.store(height_px > 0 ? height_px : 480);
  host->serial = g_next_host_serial.fetch_add(1);
  host->session_id = g_next_session_id.fetch_add(1);
  host->ui_ready_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  host->ui_done_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  host->window_closed_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!host->ui_ready_event || !host->ui_done_event ||
      !host->window_closed_event) {
    int32_t err = (int32_t)GetLastError();
    host->magic = 0;
    host_release(host);
    set_last_error(kStageCreateHost, err);
    return 0;
  }
  g_live_hosts.fetch_add(1);
  host->ui_thread = std::thread(cairn_uia_ui_thread_main, host);
  DWORD wait = WaitForSingleObject(host->ui_ready_event, 5000);
  if (wait != WAIT_OBJECT_0 || host->ui_create_stage.load() != kStageNone ||
      host->hwnd.load() == 0) {
    int32_t stage = host->ui_create_stage.load();
    int32_t hr = host->ui_create_hresult.load();
    if (wait == WAIT_TIMEOUT) {
      stage = kStageThread;
      hr = (int32_t)UIA_E_TIMEOUT;
    }
    host->invalidated.store(true);
    HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
    if (hwnd)
      PostMessageW(hwnd, kMsgQuit, 0, 0);
    if (host->ui_thread.joinable()) {
      host->ui_thread.join();
      host->ui_thread_joined = true;
    }
    host->magic = 0;
    host_release(host);
    set_last_error(stage != kStageNone ? stage : kStageCreateHost,
                   hr != 0 ? hr : (int32_t)E_FAIL);
    return 0;
  }
  set_last_error(kStageNone, 0);
  return (uint64_t)(uintptr_t)host;
}

} // namespace

// Exported C ABI ------------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_last_stage() {
  return g_last_stage;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_last_hresult() {
  return g_last_hresult;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_host_create(int32_t width_px,
                                                              int32_t height_px) {
  return host_create_impl(width_px, height_px);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_host_destroy(uint64_t handle) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return;
  host_close_window(host);
  host_stop_thread(host);
  host->magic = 0;
  host_release(host);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_host_close(uint64_t handle) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return;
  host_close_window(host);
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_host_hwnd(uint64_t handle) {
  CairnUiaHost *host = host_from_handle(handle);
  return host ? (uint64_t)host->hwnd.load() : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_uia_host_stat(uint64_t handle, int32_t which) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  switch (which) {
  case kStatUiThreadId:
    return (int32_t)host->ui_thread_id.load();
  case kStatWmGetObjectCount:
    return host->wm_getobject_count.load();
  case kStatWmGetObjectUiThread:
    return host->wm_getobject_ui_thread.load();
  case kStatLateCalls:
    return host->late_calls.load();
  case kStatRemovedCalls:
    return host->removed_calls.load();
  case kStatSnapshotPublishes:
    return host->snapshot_publishes.load();
  case kStatCrossThreadActions:
    return host->cross_thread_actions.load();
  case kStatUiThreadActions:
    return host->ui_thread_actions.load();
  case kStatInvokeActions:
    return host->invoke_actions.load();
  case kStatFocusActions:
    return host->focus_actions.load();
  case kStatActionTimeouts:
    return host->action_timeouts.load();
  case kStatActionMismatches:
    return host->action_mismatches.load();
  case kStatEventsAttempted:
    return host->events_attempted.load();
  case kStatEventsRaised:
    return host->events_raised.load();
  case kStatLastEventHResult:
    return host->last_event_hresult.load();
  case kStatComCreates:
    return host->com_creates.load();
  case kStatComDestroys:
    return host->com_destroys.load();
  case kStatComAddRefs:
    return host->com_addrefs.load();
  case kStatComReleaseCalls:
    return host->com_release_calls.load();
  case kStatLiveProviderObjects:
    return host->live_provider_objects.load();
  case kStatPropertyCalls:
    return host->property_calls.load();
  case kStatPatternCalls:
    return host->pattern_calls.load();
  case kStatClosed:
    return host->invalidated.load() ? 1 : 0;
  case kStatFocusedId: {
    std::lock_guard<std::mutex> lock(host->mutex);
    return host->focused_id;
  }
  default:
    return 0;
  }
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_uia_global_stat(int32_t which) {
  switch (which) {
  case kGlobalLiveHosts:
    return g_live_hosts.load();
  case kGlobalLiveWindows:
    return g_live_windows.load();
  case kGlobalLiveProviderObjects:
    return g_live_provider_objects.load();
  case kGlobalLiveClientElements:
    return g_live_client_elements.load();
  case kGlobalComCreates:
    return g_total_com_creates.load();
  case kGlobalComDestroys:
    return g_total_com_destroys.load();
  case kGlobalComAddRefs:
    return g_total_com_addrefs.load();
  case kGlobalComReleaseCalls:
    return g_total_com_release_calls.load();
  case kGlobalWmGetObject:
    return g_total_wm_getobject.load();
  case kGlobalActionTimeouts:
    return g_total_action_timeouts.load();
  case kGlobalLiveClients:
    return g_live_clients.load();
  case 11:
    return g_live_root_providers.load();
  case 12:
    return g_live_child_providers.load();
  case 13:
    return g_live_event_providers.load();
  case 14:
    return g_live_hook_providers.load();
  default:
    return 0;
  }
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_begin_snapshot(
    uint64_t handle) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host) {
    set_last_error(kStageInvalidHandle, (int32_t)E_INVALIDARG);
    return 0;
  }
  if (host->invalidated.load()) {
    host->late_calls.fetch_add(1);
    set_last_error(kStagePublish, (int32_t)UIA_E_ELEMENTNOTAVAILABLE);
    return 0;
  }
  std::lock_guard<std::mutex> lock(host->mutex);
  host->staging.clear();
  host->staging_active = true;
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_add_node(
    uint64_t handle, int32_t id, int32_t role, moonbit_bytes_t name,
    int32_t name_len, moonbit_bytes_t value, int32_t value_len, double x,
    double y, double w, double h, int32_t enabled, int32_t focusable,
    int32_t parent, uint32_t patterns) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host) {
    set_last_error(kStageInvalidHandle, (int32_t)E_INVALIDARG);
    return 0;
  }
  if (host->invalidated.load()) {
    host->late_calls.fetch_add(1);
    set_last_error(kStagePublish, (int32_t)UIA_E_ELEMENTNOTAVAILABLE);
    return 0;
  }
  if (id <= 0 || w < 0.0 || h < 0.0) {
    set_last_error(kStageArgument, (int32_t)E_INVALIDARG);
    return 0;
  }
  StagingNode node;
  node.id = id;
  node.role = role;
  node.name = utf8_to_wide(reinterpret_cast<const uint8_t *>(name), name_len);
  node.value =
      utf8_to_wide(reinterpret_cast<const uint8_t *>(value), value_len);
  node.x = x;
  node.y = y;
  node.w = w;
  node.h = h;
  node.enabled = enabled != 0;
  node.focusable = focusable != 0;
  node.parent = parent;
  node.patterns = patterns;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (!host->staging_active) {
    set_last_error(kStagePublish, (int32_t)E_UNEXPECTED);
    return 0;
  }
  host->staging.push_back(node);
  return 1;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_commit_snapshot(
    uint64_t handle, int32_t focused_id) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host) {
    set_last_error(kStageInvalidHandle, (int32_t)E_INVALIDARG);
    return (int32_t)E_INVALIDARG;
  }
  if (host->invalidated.load()) {
    host->late_calls.fetch_add(1);
    set_last_error(kStagePublish, (int32_t)UIA_E_ELEMENTNOTAVAILABLE);
    return (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
  }
  std::shared_ptr<Snapshot> snap = std::make_shared<Snapshot>();
  if (!snap) {
    set_last_error(kStagePublish, (int32_t)E_OUTOFMEMORY);
    return (int32_t)E_OUTOFMEMORY;
  }
  {
    std::lock_guard<std::mutex> lock(host->mutex);
    if (!host->staging_active) {
      set_last_error(kStagePublish, (int32_t)E_UNEXPECTED);
      return (int32_t)E_UNEXPECTED;
    }
    snap->generation = ++host->snapshot_generation;
    for (const auto &s : host->staging) {
      SnapshotNode n;
      n.id = s.id;
      n.role = s.role;
      n.name = s.name;
      n.value = s.value;
      n.x = s.x;
      n.y = s.y;
      n.w = s.w;
      n.h = s.h;
      n.enabled = s.enabled;
      n.focusable = s.focusable;
      n.parent = s.parent;
      n.patterns = s.patterns;
      snap->nodes[n.id] = n;
      snap->order.push_back(n.id);
    }
    int32_t first_parent_zero = 0;
    int32_t first_window = 0;
    for (int32_t nid : snap->order) {
      auto &n = snap->nodes[nid];
      if (n.parent == 0) {
        if (first_parent_zero == 0)
          first_parent_zero = nid;
        if (n.role == 0 && first_window == 0)
          first_window = nid;
      }
      if (n.parent != 0 && snap->nodes.find(n.parent) != snap->nodes.end()) {
        snap->nodes[n.parent].children.push_back(nid);
      }
    }
    snap->root_id = first_window != 0
                        ? first_window
                        : (first_parent_zero != 0
                               ? first_parent_zero
                               : (snap->order.empty() ? 0 : snap->order[0]));
    if (focused_id != 0 && snap->nodes.find(focused_id) == snap->nodes.end())
      focused_id = 0;
    host->focused_id = focused_id;
    host->staging.clear();
    host->staging_active = false;
  }

  if (GetCurrentThreadId() == host->ui_thread_id.load()) {
    int32_t res = host_apply_publish_on_ui(host, snap);
    set_last_error(kStageNone, res);
    return res;
  }
  HWND hwnd = reinterpret_cast<HWND>((uintptr_t)host->hwnd.load());
  if (!hwnd || host->invalidated.load()) {
    host->late_calls.fetch_add(1);
    set_last_error(kStagePublish, (int32_t)UIA_E_ELEMENTNOTAVAILABLE);
    return (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
  }
  PublishPayload *p = new (std::nothrow) PublishPayload();
  if (!p) {
    set_last_error(kStagePublish, (int32_t)E_OUTOFMEMORY);
    return (int32_t)E_OUTOFMEMORY;
  }
  p->snapshot = snap;
  DWORD_PTR out = 0;
  LRESULT lr =
      SendMessageTimeoutW(hwnd, kMsgPublish, 0, (LPARAM)p, SMTO_NORMAL, 5000,
                          &out);
  int32_t result = (int32_t)UIA_E_ELEMENTNOTAVAILABLE;
  if (lr == 0) {
    DWORD err = GetLastError();
    if (err == ERROR_TIMEOUT) {
      host->action_timeouts.fetch_add(1);
      g_total_action_timeouts.fetch_add(1);
      result = (int32_t)UIA_E_TIMEOUT;
    }
  } else {
    result = p->result;
  }
  p->release();
  set_last_error(result == 0 ? kStageNone : kStagePublish, result);
  return result;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_action_count(
    uint64_t handle) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  std::lock_guard<std::mutex> lock(host->mutex);
  return (int32_t)host->actions.size();
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_action_kind(
    uint64_t handle, int32_t index) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (index < 0 || index >= (int32_t)host->actions.size())
    return 0;
  return host->actions[(size_t)index].kind;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_action_node_id(
    uint64_t handle, int32_t index) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (index < 0 || index >= (int32_t)host->actions.size())
    return 0;
  return host->actions[(size_t)index].node_id;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_action_on_ui_thread(
    uint64_t handle, int32_t index) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (index < 0 || index >= (int32_t)host->actions.size())
    return 0;
  return host->actions[(size_t)index].on_ui_thread ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_host_action_success(
    uint64_t handle, int32_t index) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return 0;
  std::lock_guard<std::mutex> lock(host->mutex);
  if (index < 0 || index >= (int32_t)host->actions.size())
    return 0;
  return host->actions[(size_t)index].success ? 1 : 0;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_uia_host_action_name(
    uint64_t handle, int32_t index) {
  CairnUiaHost *host = host_from_handle(handle);
  if (!host)
    return bytes_from_utf8(std::string());
  std::lock_guard<std::mutex> lock(host->mutex);
  if (index < 0 || index >= (int32_t)host->actions.size())
    return bytes_from_utf8(std::string());
  return bytes_from_utf8(host->actions[(size_t)index].name);
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_test_set_action_delay(
    uint64_t handle, int32_t milliseconds) {
  CairnUiaHost *host = host_from_handle(handle);
  if (host)
    host->action_delay_ms.store(milliseconds > 0 ? milliseconds : 0);
}

extern "C" MOONBIT_FFI_EXPORT int32_t
cairn_uia_test_wait_live_zero(int32_t timeout_ms) {
  if (timeout_ms <= 0)
    timeout_ms = 2000;
  int32_t elapsed = 0;
  for (;;) {
    if (g_live_hosts.load() == 0 && g_live_windows.load() == 0 &&
        g_live_provider_objects.load() == 0 &&
        g_live_client_elements.load() == 0 && g_live_clients.load() == 0)
      return elapsed;
    if (elapsed >= timeout_ms)
      return -1;
    Sleep(1);
    elapsed += 1;
  }
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_test_provider_invoke(
    uint64_t handle, int32_t node_id) {
  CairnUiaResult *r = result_new(kStageProvider);
  if (!r)
    return 0;
  CairnUiaHost *host = host_from_handle(handle);
  if (!host) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, node_id, false, 3);
  if (!el) {
    r->hresult = (int32_t)E_OUTOFMEMORY;
    return (uint64_t)(uintptr_t)r;
  }
  HRESULT hr = el->Invoke();
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr))
    r->stage = kStageNone;
  el->Release();
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_test_provider_get_name(
    uint64_t handle, int32_t node_id) {
  CairnUiaResult *r = result_new(kStageProvider);
  if (!r)
    return 0;
  CairnUiaHost *host = host_from_handle(handle);
  if (!host) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  CairnUiaElement *el =
      new (std::nothrow) CairnUiaElement(host, node_id, false, 3);
  if (!el) {
    r->hresult = (int32_t)E_OUTOFMEMORY;
    return (uint64_t)(uintptr_t)r;
  }
  VARIANT v;
  VariantInit(&v);
  HRESULT hr = el->GetPropertyValue(UIA_NamePropertyId, &v);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr) && v.vt == VT_BSTR && v.bstrVal) {
    r->text = wide_to_utf8(v.bstrVal, (int)SysStringLen(v.bstrVal));
  }
  VariantClear(&v);
  el->Release();
  return (uint64_t)(uintptr_t)r;
}

// Result accessors -----------------------------------------------------------

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_hresult(uint64_t handle) {
  if (!valid_result(handle))
    return (int32_t)E_INVALIDARG;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->hresult;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_stage(uint64_t handle) {
  if (!valid_result(handle))
    return kStageInvalidHandle;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->stage;
}

extern "C" MOONBIT_FFI_EXPORT moonbit_bytes_t cairn_uia_result_text(
    uint64_t handle) {
  if (!valid_result(handle))
    return bytes_from_utf8(std::string());
  return bytes_from_utf8(
      reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->text);
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_int(uint64_t handle) {
  if (!valid_result(handle))
    return 0;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->int_value;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_bool(uint64_t handle) {
  if (!valid_result(handle))
    return 0;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->bool_value;
}

extern "C" MOONBIT_FFI_EXPORT double cairn_uia_result_rect(uint64_t handle,
                                                           int32_t index) {
  if (!valid_result(handle) || index < 0 || index >= 4)
    return 0.0;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->rect[index];
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_runtime_id_len(
    uint64_t handle) {
  if (!valid_result(handle))
    return 0;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)->runtime_id_len;
}

extern "C" MOONBIT_FFI_EXPORT int32_t cairn_uia_result_runtime_id_at(
    uint64_t handle, int32_t index) {
  if (!valid_result(handle) || index < 0 || index >= 8)
    return 0;
  return reinterpret_cast<CairnUiaResult *>((uintptr_t)handle)
      ->runtime_ids[index];
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_result_take_element(
    uint64_t handle) {
  if (!valid_result(handle))
    return 0;
  CairnUiaResult *r = reinterpret_cast<CairnUiaResult *>((uintptr_t)handle);
  uint64_t e = r->element;
  r->element = 0;
  return e;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_result_release(uint64_t handle) {
  if (!valid_result(handle))
    return;
  CairnUiaResult *r = reinterpret_cast<CairnUiaResult *>((uintptr_t)handle);
  r->magic = 0;
  if (r->element)
    client_element_release_handle(r->element);
  delete r;
}

// Independent IUIAutomation client -------------------------------------------

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_client_create() {
  set_last_error(kStageCreateClient, 0);
  CairnUiaClient *client = new (std::nothrow) CairnUiaClient();
  if (!client) {
    set_last_error(kStageCreateClient, (int32_t)E_OUTOFMEMORY);
    return 0;
  }
  HRESULT co_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (SUCCEEDED(co_hr)) {
    client->com_initialized = true;
  } else if (co_hr != RPC_E_CHANGED_MODE) {
    client->magic = 0;
    delete client;
    set_last_error(kStageCoInit, (int32_t)co_hr);
    return 0;
  }
  IUIAutomation *uia = nullptr;
  HRESULT hr = CoCreateInstance(__uuidof(CUIAutomation), nullptr,
                                CLSCTX_INPROC_SERVER, __uuidof(IUIAutomation),
                                reinterpret_cast<void **>(&uia));
  if (FAILED(hr) || !uia) {
    if (client->com_initialized)
      CoUninitialize();
    client->magic = 0;
    delete client;
    set_last_error(kStageCreateClient, (int32_t)hr);
    return 0;
  }
  client->uia = uia;
  g_live_clients.fetch_add(1);
  set_last_error(kStageNone, 0);
  return (uint64_t)(uintptr_t)client;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_client_release(uint64_t handle) {
  CairnUiaClient *client = client_from_handle(handle);
  if (!client)
    return;
  client->magic = 0;
  if (client->uia) {
    client->uia->Release();
    client->uia = nullptr;
  }
  if (client->com_initialized) {
    CoUninitialize();
    client->com_initialized = false;
  }
  g_live_clients.fetch_sub(1);
  delete client;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_client_element_from_handle(
    uint64_t client_handle, uint64_t hwnd) {
  CairnUiaResult *r = result_new(kStageElementFromHandle);
  if (!r)
    return 0;
  CairnUiaClient *client = client_from_handle(client_handle);
  if (!client || !client->uia || !hwnd) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  IUIAutomationElement *element = nullptr;
  HRESULT hr = client->uia->ElementFromHandle(
      reinterpret_cast<UIA_HWND>((uintptr_t)hwnd), &element);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr) && element) {
    r->stage = kStageNone;
    r->element = client_element_wrap(client, element);
    if (!r->element) {
      r->hresult = (int32_t)E_OUTOFMEMORY;
      r->stage = kStageElementFromHandle;
    }
  }
  return (uint64_t)(uintptr_t)r;
}

static bool search_element_by_name(CairnUiaClientElement *root,
                                   const std::wstring &target,
                                   IUIAutomationTreeWalker *walker, int depth,
                                   int &visited, HRESULT &out_hr,
                                   IUIAutomationElement **found) {
  *found = nullptr;
  if (!root || !root->element || !walker || depth > 8 ||
      visited > 256)
    return false;
  IUIAutomationElement *child = nullptr;
  HRESULT hr = walker->GetFirstChildElement(root->element, &child);
  if (FAILED(hr)) {
    out_hr = hr;
    return true;
  }
  while (child) {
    visited++;
    if (visited > 256) {
      child->Release();
      return false;
    }
    BSTR name = nullptr;
    HRESULT name_hr = child->get_CurrentName(&name);
    if (SUCCEEDED(name_hr) && name) {
      bool match = target == std::wstring(name, SysStringLen(name));
      SysFreeString(name);
      if (match) {
        *found = child;
        return true;
      }
    } else if (name) {
      SysFreeString(name);
    }
    CairnUiaClientElement temp;
    temp.uia = root->uia;
    temp.element = child;
    IUIAutomationElement *nested = nullptr;
    bool stop = search_element_by_name(&temp, target, walker, depth + 1,
                                       visited, out_hr, &nested);
    if (nested) {
      child->Release();
      *found = nested;
      return true;
    }
    if (stop) {
      child->Release();
      return true;
    }
    IUIAutomationElement *next = nullptr;
    hr = walker->GetNextSiblingElement(child, &next);
    child->Release();
    if (FAILED(hr)) {
      out_hr = hr;
      return true;
    }
    child = next;
  }
  return false;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_find_by_name(
    uint64_t element_handle, moonbit_bytes_t name, int32_t name_len) {
  CairnUiaResult *r = result_new(kStageFindByName);
  if (!r)
    return 0;
  CairnUiaClientElement *root = client_element_from_handle(element_handle);
  if (!root || !root->uia || !root->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  std::wstring target =
      utf8_to_wide(reinterpret_cast<const uint8_t *>(name), name_len);
  IUIAutomationTreeWalker *walker = nullptr;
  HRESULT hr = root->uia->get_RawViewWalker(&walker);
  if (FAILED(hr) || !walker) {
    r->hresult = (int32_t)(FAILED(hr) ? hr : E_FAIL);
    return (uint64_t)(uintptr_t)r;
  }
  int visited = 0;
  HRESULT search_hr = S_OK;
  IUIAutomationElement *found = nullptr;
  bool stopped =
      search_element_by_name(root, target, walker, 0, visited, search_hr,
                             &found);
  walker->Release();
  if (found) {
    r->hresult = (int32_t)S_OK;
    r->stage = kStageNone;
    r->element =
        client_element_wrap_with_uia(root->uia, found); // takes ownership
    if (!r->element)
      r->hresult = (int32_t)E_OUTOFMEMORY;
    return (uint64_t)(uintptr_t)r;
  }
  if (stopped && search_hr != S_OK) {
    r->hresult = (int32_t)search_hr;
  } else {
    r->hresult = (int32_t)S_OK;
    r->stage = kStageNone;
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_get_name(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageGetName);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  BSTR name = nullptr;
  HRESULT hr = e->element->get_CurrentName(&name);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr)) {
    r->stage = kStageNone;
    if (name)
      r->text = wide_to_utf8(name, (int)SysStringLen(name));
    if (name)
      SysFreeString(name);
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_get_control_type(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageGetControlType);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  CONTROLTYPEID ct = 0;
  HRESULT hr = e->element->get_CurrentControlType(&ct);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr)) {
    r->stage = kStageNone;
    r->int_value = (int32_t)ct;
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_get_bool(
    uint64_t element_handle, int32_t which) {
  CairnUiaResult *r = result_new(kStageGetBool);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  BOOL value = FALSE;
  HRESULT hr = E_INVALIDARG;
  if (which == 0)
    hr = e->element->get_CurrentHasKeyboardFocus(&value);
  else if (which == 1)
    hr = e->element->get_CurrentIsKeyboardFocusable(&value);
  else if (which == 2)
    hr = e->element->get_CurrentIsEnabled(&value);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr)) {
    r->stage = kStageNone;
    r->bool_value = value ? 1 : 0;
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_get_rect(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageGetRect);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  RECT rc;
  memset(&rc, 0, sizeof(rc));
  HRESULT hr = e->element->get_CurrentBoundingRectangle(&rc);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr)) {
    r->stage = kStageNone;
    r->rect[0] = (double)rc.left;
    r->rect[1] = (double)rc.top;
    r->rect[2] = (double)(rc.right - rc.left);
    r->rect[3] = (double)(rc.bottom - rc.top);
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_get_runtime_id(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageGetRuntimeId);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  SAFEARRAY *sa = nullptr;
  HRESULT hr = e->element->GetRuntimeId(&sa);
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr) && sa) {
    r->stage = kStageNone;
    LONG lb = 0, ub = -1;
    if (SUCCEEDED(SafeArrayGetLBound(sa, 1, &lb)) &&
        SUCCEEDED(SafeArrayGetUBound(sa, 1, &ub))) {
      int *data = nullptr;
      if (SUCCEEDED(SafeArrayAccessData(sa, (void **)&data))) {
        LONG count = ub - lb + 1;
        if (count > 8)
          count = 8;
        for (LONG i = 0; i < count; ++i)
          r->runtime_ids[i] = data[i];
        r->runtime_id_len = (int32_t)count;
        SafeArrayUnaccessData(sa);
      }
    }
    SafeArrayDestroy(sa);
  } else if (sa) {
    SafeArrayDestroy(sa);
  }
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_set_focus(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageSetFocus);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  HRESULT hr = e->element->SetFocus();
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr))
    r->stage = kStageNone;
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT uint64_t cairn_uia_element_invoke(
    uint64_t element_handle) {
  CairnUiaResult *r = result_new(kStageInvoke);
  if (!r)
    return 0;
  CairnUiaClientElement *e = client_element_from_handle(element_handle);
  if (!e || !e->element) {
    r->hresult = (int32_t)E_INVALIDARG;
    return (uint64_t)(uintptr_t)r;
  }
  IUnknown *pattern = nullptr;
  HRESULT hr = e->element->GetCurrentPattern(UIA_InvokePatternId, &pattern);
  if (FAILED(hr) || !pattern) {
    r->hresult = (int32_t)(FAILED(hr) ? hr : (HRESULT)UIA_E_NOTSUPPORTED);
    return (uint64_t)(uintptr_t)r;
  }
  IUIAutomationInvokePattern *invoke = nullptr;
  hr = pattern->QueryInterface(__uuidof(IUIAutomationInvokePattern),
                               reinterpret_cast<void **>(&invoke));
  pattern->Release();
  if (FAILED(hr) || !invoke) {
    r->hresult = (int32_t)(FAILED(hr) ? hr : E_NOINTERFACE);
    return (uint64_t)(uintptr_t)r;
  }
  hr = invoke->Invoke();
  invoke->Release();
  r->hresult = (int32_t)hr;
  if (SUCCEEDED(hr))
    r->stage = kStageNone;
  return (uint64_t)(uintptr_t)r;
}

extern "C" MOONBIT_FFI_EXPORT void cairn_uia_element_release(
    uint64_t element_handle) {
  client_element_release_handle(element_handle);
}
