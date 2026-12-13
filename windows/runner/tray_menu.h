#ifndef RUNNER_TRAY_MENU_H_
#define RUNNER_TRAY_MENU_H_

#include <windows.h>

#include <flutter/method_channel.h>

#include <memory>
#include <optional>

class TrayMenu {
 public:
  void Connect(HWND owner, flutter::BinaryMessenger* messenger);
  void Disconnect();
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam) const;

 private:
  struct Popup;
  void Show(const flutter::EncodableValue* arguments,
            flutter::MethodResult<flutter::EncodableValue>& result);

  HWND owner_ = nullptr;
  Popup* popup_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_TRAY_MENU_H_
