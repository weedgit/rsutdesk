#include "rustdesk_taskbar.h"

#include "screen_capture_exclude.h"

#include <dwmapi.h>
#include <propsys.h>
#include <propkey.h>
#include <shobjidl.h>

#pragma comment(lib, "dwmapi.lib")
#pragma comment(lib, "propsys.lib")

namespace {

#ifndef DWMFLIP3D_EXCLUDEBELOW
#define DWMFLIP3D_EXCLUDEBELOW 1
#endif

// Not declared in all Windows SDK propkey.h versions used by Flutter/VS toolchains.
constexpr PROPERTYKEY kPkeyAppUserModelIsSystemComponent{
    {0x9f4c2855, 0x9f79, 0x4b39, {0xa8, 0xd0, 0xe1, 0x42, 0xd2, 0xb3, 0x43, 0xb5}},
    5,
};

void ApplyDwmSwitchExclusions(HWND root) {
  BOOL on = TRUE;
  ::DwmSetWindowAttribute(root, DWMWA_DISALLOW_PEEK, &on, sizeof(on));
  ::DwmSetWindowAttribute(root, DWMWA_EXCLUDED_FROM_PEEK, &on, sizeof(on));
  DWORD flip = DWMFLIP3D_EXCLUDEBELOW;
  ::DwmSetWindowAttribute(root, DWMWA_FLIP3D_POLICY, &flip, sizeof(flip));
}

void ApplyShellSystemComponent(HWND root) {
  IPropertyStore* store = nullptr;
  if (FAILED(::SHGetPropertyStoreForWindow(root, IID_PPV_ARGS(&store))) ||
      store == nullptr) {
    return;
  }
  PROPVARIANT pv = {};
  ::PropVariantInit(&pv);
  pv.vt = VT_BOOL;
  pv.boolVal = VARIANT_TRUE;
  if (SUCCEEDED(store->SetValue(kPkeyAppUserModelIsSystemComponent, pv))) {
    store->Commit();
  }
  ::PropVariantClear(&pv);
  store->Release();
}

void UnregisterFromTaskbar(HWND root) {
  ITaskbarList3* taskbar_list = nullptr;
  if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                   CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar_list))) &&
      taskbar_list != nullptr && SUCCEEDED(taskbar_list->HrInit())) {
    taskbar_list->UnregisterTab(root);
    taskbar_list->DeleteTab(root);
    taskbar_list->Release();
    return;
  }
  ITaskbarList* taskbar_list1 = nullptr;
  if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                   CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar_list1))) &&
      taskbar_list1 != nullptr && SUCCEEDED(taskbar_list1->HrInit())) {
    taskbar_list1->DeleteTab(root);
    taskbar_list1->Release();
  }
}

// A hidden ordinary owner keeps the anchor out of taskbar/Alt+Tab. Unlike a
// message-only owner, it does not make the visible anchor desktop-independent.
HWND DesktopAnchorOwner() {
  static HWND owner = nullptr;
  if (!owner || !::IsWindow(owner)) {
    owner = ::CreateWindowExW(0, L"STATIC", L"", WS_POPUP, -32000, -32000,
                              1, 1, nullptr, nullptr,
                              ::GetModuleHandleW(nullptr), nullptr);
  }
  return owner;
}

// 1x1 transparent window that the virtual desktop system tracks.
// RustDesk windows are owned by this anchor to keep them out of Alt+Tab.
// Windows may also associate owned windows with the anchor's virtual desktop,
// but that behavior depends on the shell and must not be assumed.
// An anchor owned by HWND_MESSAGE was reported as desktop-independent.
HWND DesktopAnchorWindow() {
  static HWND anchor = nullptr;
  if (anchor != nullptr && ::IsWindow(anchor)) {
    return anchor;
  }
  anchor = ::CreateWindowExW(
      0,
      L"STATIC", L"",
      WS_POPUP,
      -32000, -32000, 1, 1,
      DesktopAnchorOwner(), nullptr, ::GetModuleHandleW(nullptr), nullptr);
  if (anchor) {
    // The shell must first see a normal top-level window to assign a virtual
    // desktop. WS_EX_NOACTIVATE makes it untracked on Windows 11.
    // It is 1x1 and off-screen during this transition.
    ::ShowWindow(anchor, SW_SHOWNOACTIVATE);
    ::SetWindowLongPtr(anchor, GWL_EXSTYLE,
                       WS_EX_TRANSPARENT | WS_EX_LAYERED);
    ::SetLayeredWindowAttributes(anchor, 0, 0, LWA_ALPHA);
    ApplyDwmSwitchExclusions(anchor);
    // Hide the anchor from the shell without ITaskbarList::DeleteTab, which
    // caused Windows to treat the window as present on every virtual desktop.
    ApplyShellSystemComponent(anchor);
  }
  return anchor;
}

}  // namespace

namespace {

HWND RootWindow(HWND hwnd) {
  if (!hwnd) {
    return nullptr;
  }
  HWND root = ::GetAncestor(hwnd, GA_ROOT);
  return root ? root : hwnd;
}

void ApplyShellStealthToRoot(HWND root) {
  if (!root) {
    return;
  }
  // Preserve the owner-based Alt+Tab/taskbar stealth.
  HWND anchor = DesktopAnchorWindow();
  if (anchor) {
    constexpr wchar_t kDesktopAssigned[] = L"RustDesk.Team.DesktopAssigned";
    if (::GetWindow(root, GW_OWNER) != anchor) {
      ::SetWindowLongPtr(root, GWLP_HWNDPARENT,
                         reinterpret_cast<LONG_PTR>(anchor));
    }
    // The shell can take time to assign the new anchor to a desktop. Retry
    // until assignment succeeds, but never undo later user-initiated moves.
    if (!::GetPropW(root, kDesktopAssigned)) {
      IVirtualDesktopManager* desktops = nullptr;
      HRESULT hr = ::CoCreateInstance(CLSID_VirtualDesktopManager, nullptr,
                                      CLSCTX_INPROC_SERVER,
                                      IID_PPV_ARGS(&desktops));
      if (SUCCEEDED(hr) && desktops != nullptr) {
        GUID desktop_id = {};
        hr = desktops->GetWindowDesktopId(anchor, &desktop_id);
        if (SUCCEEDED(hr) && !::IsEqualGUID(desktop_id, GUID_NULL)) {
          hr = desktops->MoveWindowToDesktop(root, desktop_id);
          if (SUCCEEDED(hr)) {
            ::SetPropW(root, kDesktopAssigned, reinterpret_cast<HANDLE>(1));
          }
        }
        if (FAILED(hr) || ::IsEqualGUID(desktop_id, GUID_NULL)) {
          ::OutputDebugStringW(
              L"RustDesk: unable to assign window to anchor virtual desktop\n");
        }
        desktops->Release();
      } else {
        ::OutputDebugStringW(L"RustDesk: virtual desktop manager unavailable\n");
      }
    }
  }

  LONG_PTR style = ::GetWindowLongPtr(root, GWL_EXSTYLE);
  // Keep the existing owner-based shell hiding rather than WS_EX_TOOLWINDOW.
  style &= ~(WS_EX_APPWINDOW | WS_EX_TOOLWINDOW);
  ::SetWindowLongPtr(root, GWL_EXSTYLE, style);

  ::SetWindowPos(root, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                 SWP_FRAMECHANGED);

  ApplyDwmSwitchExclusions(root);
  ApplyShellSystemComponent(root);
}

}  // namespace

void RustDeskHideWindowFromTaskbar(HWND hwnd) {
  ApplyShellStealthToRoot(RootWindow(hwnd));
}

void RustDeskApplyShellStealth(HWND hwnd) {
  HWND root = RootWindow(hwnd);
  ApplyShellStealthToRoot(root);
  // After the first frame (see desktop_multi_window callback); at HWND creation
  // this breaks Flutter GPU surfaces (black client area).
  RustDeskExcludeWindowFromScreenCapture(root);
}
