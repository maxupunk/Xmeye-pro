#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

/// Registry key for saving window placement across app restarts.
constexpr const wchar_t kWindowPlacementRegKey[] = L"Software\\XmeyeLocalPro\\Window";

/// Minimum recommended window dimensions for CCTV and controls.
constexpr int kMinWindowWidth = 640;
constexpr int kMinWindowHeight = 520;

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

// static
void Win32Window::GetOptimalBounds(Point& origin, Size& size, bool& is_maximized) {
  HKEY key = nullptr;
  bool loaded = false;
  int saved_x = 0;
  int saved_y = 0;
  int saved_w = 0;
  int saved_h = 0;
  bool saved_max = false;

  if (RegOpenKeyExW(HKEY_CURRENT_USER, kWindowPlacementRegKey, 0, KEY_READ, &key) == ERROR_SUCCESS) {
    DWORD left = 0, top = 0, width = 0, height = 0, maximized = 0;
    DWORD dword_size = sizeof(DWORD);
    if (RegGetValueW(key, nullptr, L"Left", RRF_RT_REG_DWORD, nullptr, &left, &dword_size) == ERROR_SUCCESS &&
        RegGetValueW(key, nullptr, L"Top", RRF_RT_REG_DWORD, nullptr, &top, &dword_size) == ERROR_SUCCESS &&
        RegGetValueW(key, nullptr, L"Width", RRF_RT_REG_DWORD, nullptr, &width, &dword_size) == ERROR_SUCCESS &&
        RegGetValueW(key, nullptr, L"Height", RRF_RT_REG_DWORD, nullptr, &height, &dword_size) == ERROR_SUCCESS) {
      saved_x = static_cast<int>(left);
      saved_y = static_cast<int>(top);
      saved_w = static_cast<int>(width);
      saved_h = static_cast<int>(height);
      dword_size = sizeof(DWORD);
      if (RegGetValueW(key, nullptr, L"IsMaximized", RRF_RT_REG_DWORD, nullptr, &maximized, &dword_size) == ERROR_SUCCESS) {
        saved_max = (maximized == 1);
      }
      if (saved_w >= kMinWindowWidth && saved_h >= kMinWindowHeight) {
        loaded = true;
      }
    }
    RegCloseKey(key);
  }

  if (loaded) {
    RECT rect = {saved_x, saved_y, saved_x + saved_w, saved_y + saved_h};
    HMONITOR monitor = MonitorFromRect(&rect, MONITOR_DEFAULTTONULL);
    if (monitor == nullptr) {
      POINT pt = {saved_x, saved_y};
      monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
    }

    MONITORINFO mi{};
    mi.cbSize = sizeof(MONITORINFO);
    GetMonitorInfo(monitor, &mi);
    RECT const& work = mi.rcWork;
    int work_w = work.right - work.left;
    int work_h = work.bottom - work.top;

    // Guard against window being larger than screen work area
    if (saved_w > work_w) {
      saved_w = work_w - 20;
    }
    if (saved_h > work_h) {
      saved_h = work_h - 20;
    }
    if (saved_w < kMinWindowWidth) saved_w = (work_w >= kMinWindowWidth ? kMinWindowWidth : work_w);
    if (saved_h < kMinWindowHeight) saved_h = (work_h >= kMinWindowHeight ? kMinWindowHeight : work_h);

    // Guard against window being outside monitor bounds (e.g. title bar inaccessible)
    if (saved_x < work.left) {
      saved_x = work.left;
    }
    if (saved_y < work.top) {
      saved_y = work.top;
    }
    if (saved_x + saved_w > work.right) {
      saved_x = work.right - saved_w;
      if (saved_x < work.left) saved_x = work.left;
    }
    if (saved_y + saved_h > work.bottom) {
      saved_y = work.bottom - saved_h;
      if (saved_y < work.top) saved_y = work.top;
    }

    origin.x = saved_x;
    origin.y = saved_y;
    size.width = saved_w;
    size.height = saved_h;
    is_maximized = saved_max;
    return;
  }

  // First launch default:
  // Query primary monitor's work area
  HMONITOR primary_mon = MonitorFromWindow(nullptr, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  GetMonitorInfo(primary_mon, &mi);
  RECT const& work = mi.rcWork;
  int work_w = work.right - work.left;
  int work_h = work.bottom - work.top;

  // Proportion ~0.85 (Image 3: 785 x 930 = 0.844)
  // Target height: 90% of screen work area, capped at 950px
  int target_h = static_cast<int>(work_h * 0.90);
  if (target_h > 950) {
    target_h = 950;
  }
  if (target_h > work_h - 20) {
    target_h = work_h - 20;
  }

  int target_w = static_cast<int>(target_h * 0.85);
  if (target_w > work_w - 40) {
    target_w = work_w - 40;
  }
  if (target_w < kMinWindowWidth) {
    target_w = (work_w >= kMinWindowWidth) ? kMinWindowWidth : (work_w - 20);
  }
  if (target_h < kMinWindowHeight) {
    target_h = (work_h >= kMinWindowHeight) ? kMinWindowHeight : (work_h - 20);
  }

  // Center window in work area
  int target_x = work.left + (work_w - target_w) / 2;
  int target_y = work.top + (work_h - target_h) / 2;

  origin.x = target_x;
  origin.y = target_y;
  size.width = target_w;
  size.height = target_h;
  is_maximized = false;
}

void Win32Window::SaveWindowPlacement() {
  if (!window_handle_ || !IsWindow(window_handle_)) {
    return;
  }

  WINDOWPLACEMENT wp{};
  wp.length = sizeof(WINDOWPLACEMENT);
  if (!GetWindowPlacement(window_handle_, &wp)) {
    return;
  }

  // If minimized, do not overwrite normal placement
  if (wp.showCmd == SW_SHOWMINIMIZED) {
    return;
  }

  int left = static_cast<int>(wp.rcNormalPosition.left);
  int top = static_cast<int>(wp.rcNormalPosition.top);
  int width = static_cast<int>(wp.rcNormalPosition.right - wp.rcNormalPosition.left);
  int height = static_cast<int>(wp.rcNormalPosition.bottom - wp.rcNormalPosition.top);

  if (width < kMinWindowWidth || height < kMinWindowHeight) {
    RECT rect{};
    if (GetWindowRect(window_handle_, &rect)) {
      left = static_cast<int>(rect.left);
      top = static_cast<int>(rect.top);
      width = static_cast<int>(rect.right - rect.left);
      height = static_cast<int>(rect.bottom - rect.top);
    }
  }

  if (width < kMinWindowWidth || height < kMinWindowHeight) {
    return;
  }

  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kWindowPlacementRegKey, 0,
                      nullptr, REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr,
                      &key, nullptr) == ERROR_SUCCESS) {
    DWORD dw_left = static_cast<DWORD>(left);
    DWORD dw_top = static_cast<DWORD>(top);
    DWORD dw_width = static_cast<DWORD>(width);
    DWORD dw_height = static_cast<DWORD>(height);
    DWORD is_maximized = (wp.showCmd == SW_SHOWMAXIMIZED) ? 1 : 0;

    RegSetValueExW(key, L"Left", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dw_left), sizeof(dw_left));
    RegSetValueExW(key, L"Top", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dw_top), sizeof(dw_top));
    RegSetValueExW(key, L"Width", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dw_width), sizeof(dw_width));
    RegSetValueExW(key, L"Height", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&dw_height), sizeof(dw_height));
    RegSetValueExW(key, L"IsMaximized", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&is_maximized), sizeof(is_maximized));

    RegCloseKey(key);
  }
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size,
                         bool is_maximized) {
  Destroy();

  is_maximized_ = is_maximized;

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  HWND window = CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      origin.x, origin.y, size.width, size.height,
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, is_maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_GETMINMAXINFO: {
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = kMinWindowWidth;
      info->ptMinTrackSize.y = kMinWindowHeight;
      return 0;
    }

    case WM_EXITSIZEMOVE:
      SaveWindowPlacement();
      return 0;

    case WM_CLOSE:
      SaveWindowPlacement();
      break;

    case WM_DESTROY:
      SaveWindowPlacement();
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  SaveWindowPlacement();
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
