#include "tray_menu.h"

#include <flutter/standard_method_codec.h>
#include <oleacc.h>

#include <algorithm>
#include <array>
#include <string>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;

constexpr UINT kShowWindow = 1;
constexpr UINT kExit = 2;

template <typename T>
const T* Read(const EncodableMap& arguments, const char* name) {
  const auto entry = arguments.find(EncodableValue(name));
  return entry == arguments.end() ? nullptr : std::get_if<T>(&entry->second);
}

std::wstring DecodeLabel(const EncodableMap& arguments, const char* name) {
  const auto* label = Read<std::string>(arguments, name);
  if (!label || label->empty()) return {};
  const auto length = static_cast<int>(label->size());
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       label->data(), length, nullptr, 0);
  std::wstring decoded(size, L'\0');
  if (size > 0) {
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, label->data(), length,
                        decoded.data(), size);
  }
  return decoded;
}

bool UseSystemMenu() {
  HIGHCONTRASTW contrast{};
  contrast.cbSize = sizeof(contrast);
  BOOL screen_reader = FALSE;
  return (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast),
                                &contrast, 0) &&
          (contrast.dwFlags & HCF_HIGHCONTRASTON)) ||
         (SystemParametersInfoW(SPI_GETSCREENREADER, 0, &screen_reader, 0) &&
          screen_reader);
}
}  // namespace

struct TrayMenu::Popup {
  struct Item {
    UINT id;
    std::wstring label;
    MSAAMENUINFO accessibility{};

    bool IsSeparator() const { return id == 0; }
    ULONG_PTR Data() const {
      return reinterpret_cast<ULONG_PTR>(&accessibility);
    }
  };

  std::array<Item, 3> items;
  std::array<COLORREF, 5> colors{};
  UINT dpi = USER_DEFAULT_SCREEN_DPI;
  HMENU menu = nullptr;
  HBRUSH background = nullptr;
  HFONT font = nullptr;

  enum Color { kSurface, kText, kHighlight, kHighlightText, kSeparator };

  ~Popup() {
    if (menu) DestroyMenu(menu);
    if (background) DeleteObject(background);
    if (font) DeleteObject(font);
  }

  bool Initialize() {
    NONCLIENTMETRICSW metrics{};
    metrics.cbSize = sizeof(metrics);
    if (!SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(metrics),
                                    &metrics, 0, dpi)) {
      return false;
    }
    font = CreateFontIndirectW(&metrics.lfMenuFont);
    menu = CreatePopupMenu();
    background = CreateSolidBrush(colors[kSurface]);
    if (!font || !menu || !background) return false;

    MENUINFO style{};
    style.cbSize = sizeof(style);
    style.fMask = MIM_BACKGROUND;
    style.hbrBack = background;
    if (!SetMenuInfo(menu, &style)) return false;

    for (auto& item : items) {
      item.accessibility.dwMSAASignature = MSAA_MENU_SIG;
      item.accessibility.cchWText = static_cast<DWORD>(item.label.size());
      item.accessibility.pszWText = item.label.data();
      MENUITEMINFOW info{};
      info.cbSize = sizeof(info);
      info.fMask = MIIM_FTYPE | MIIM_ID | MIIM_DATA;
      info.fType = MFT_OWNERDRAW;
      if (item.IsSeparator()) info.fType |= MFT_SEPARATOR;
      info.wID = item.id;
      info.dwItemData = item.Data();
      if (!InsertMenuItemW(menu, GetMenuItemCount(menu), TRUE, &info)) {
        return false;
      }
    }
    return true;
  }

  const Item* FindItem(ULONG_PTR data) const {
    for (const auto& item : items) {
      if (item.Data() == data) return &item;
    }
    return nullptr;
  }

  int Scale(int pixels) const {
    return MulDiv(pixels, dpi, USER_DEFAULT_SCREEN_DPI);
  }

  void Measure(HWND owner, const Item& item, MEASUREITEMSTRUCT& measure) const {
    if (item.IsSeparator()) {
      measure.itemWidth = 0;
      measure.itemHeight = Scale(7);
      return;
    }
    SIZE size{};
    if (HDC dc = GetDC(owner)) {
      const auto old_font = SelectObject(dc, font);
      GetTextExtentPoint32W(dc, item.label.data(),
                           static_cast<int>(item.label.size()), &size);
      SelectObject(dc, old_font);
      ReleaseDC(owner, dc);
    }
    measure.itemWidth = std::max(Scale(112), static_cast<int>(size.cx) + Scale(24));
    measure.itemHeight = std::max(Scale(28), static_cast<int>(size.cy) + Scale(10));
  }

  void Draw(const Item& item, const DRAWITEMSTRUCT& draw) const {
    const auto dc = draw.hDC;
    const int saved = SaveDC(dc);
    const bool selected = (draw.itemState & ODS_SELECTED) != 0;
    const auto brush = static_cast<HBRUSH>(GetStockObject(DC_BRUSH));
    RECT area = draw.rcItem;
    SetDCBrushColor(dc, colors[selected ? kHighlight : kSurface]);
    FillRect(dc, &area, brush);

    if (item.IsSeparator()) {
      area.left += Scale(10);
      area.right -= Scale(10);
      area.top = (area.top + area.bottom) / 2;
      area.bottom = area.top + Scale(1);
      SetDCBrushColor(dc, colors[kSeparator]);
      FillRect(dc, &area, brush);
    } else {
      area.left += Scale(12);
      area.right -= Scale(12);
      SelectObject(dc, font);
      SetBkMode(dc, TRANSPARENT);
      SetTextColor(dc, colors[selected ? kHighlightText : kText]);
      DrawTextW(dc, item.label.c_str(), static_cast<int>(item.label.size()),
                &area, DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
    }
    RestoreDC(dc, saved);
  }
};

void TrayMenu::Connect(HWND owner, flutter::BinaryMessenger* messenger) {
  owner_ = owner;
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "thmr/windows_tray_menu",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "show") {
          Show(call.arguments(), *result);
        } else {
          result->NotImplemented();
        }
      });
}

void TrayMenu::Disconnect() {
  if (popup_) EndMenu();
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  channel_.reset();
  owner_ = nullptr;
}

std::optional<LRESULT> TrayMenu::HandleMessage(UINT message, WPARAM wparam,
                                              LPARAM lparam) const {
  if (!popup_ || wparam != 0) return std::nullopt;
  if (message == WM_MEASUREITEM) {
    auto& measure = *reinterpret_cast<MEASUREITEMSTRUCT*>(lparam);
    const auto* item = popup_->FindItem(measure.itemData);
    if (measure.CtlType == ODT_MENU && item) {
      popup_->Measure(owner_, *item, measure);
      return TRUE;
    }
  } else if (message == WM_DRAWITEM) {
    const auto& draw = *reinterpret_cast<DRAWITEMSTRUCT*>(lparam);
    const auto* item = popup_->FindItem(draw.itemData);
    if (draw.CtlType == ODT_MENU && item) {
      popup_->Draw(*item, draw);
      return TRUE;
    }
  }
  return std::nullopt;
}

void TrayMenu::Show(const EncodableValue* arguments,
                   flutter::MethodResult<EncodableValue>& result) {
  if (UseSystemMenu()) {
    result.NotImplemented();
    return;
  }
  if (popup_) {
    result.Success();
    return;
  }
  const auto* values = arguments ? std::get_if<EncodableMap>(arguments) : nullptr;
  if (!values) {
    result.Error("invalid_argument", "Expected a tray menu palette");
    return;
  }

  Popup popup{{{
      {kShowWindow, DecodeLabel(*values, "showLabel")},
      {0, {}},
      {kExit, DecodeLabel(*values, "exitLabel")},
  }}};
  const std::array names{"surface", "text", "highlight", "highlightText", "separator"};
  for (size_t index = 0; index < names.size(); ++index) {
    const auto* color = Read<int32_t>(*values, names[index]);
    if (!color || *color < 0 || *color > 0xFFFFFF) {
      result.Error("invalid_argument", "Expected RGB palette colors");
      return;
    }
    popup.colors[index] = RGB(*color >> 16, *color >> 8, *color);
  }

  POINT cursor{};
  if (!GetCursorPos(&cursor)) {
    result.Error("tray_menu_failed", "Cannot read cursor position");
    return;
  }
  const HWND anchor = WindowFromPoint(cursor);
  const UINT dpi = GetDpiForWindow(anchor ? anchor : owner_);
  if (dpi) popup.dpi = dpi;
  if (popup.items.front().label.empty() || popup.items.back().label.empty() ||
      !popup.Initialize()) {
    result.Error("tray_menu_failed", "Cannot create tray menu");
    return;
  }

  popup_ = &popup;
  SetForegroundWindow(owner_);
  const UINT horizontal_alignment = GetSystemMetrics(SM_MENUDROPALIGNMENT)
                                        ? TPM_RIGHTALIGN : TPM_LEFTALIGN;
  const auto action = static_cast<UINT>(TrackPopupMenuEx(
      popup.menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN |
                      horizontal_alignment,
      cursor.x, cursor.y, owner_, nullptr));
  popup_ = nullptr;
  if (!owner_) return;
  // 托盘菜单关闭后唤醒带有旧前台窗口状态的消息队列。
  PostMessageW(owner_, WM_NULL, 0, 0);

  if (action == kShowWindow) {
    result.Success(EncodableValue("show-window"));
  } else if (action == kExit) {
    result.Success(EncodableValue("exit"));
  } else {
    result.Success();
  }
}
