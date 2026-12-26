#pragma once
#include <flutter/binary_messenger.h>
#include <windows.h>

#include <optional>

void RegisterDesktop(HWND hwnd, flutter::BinaryMessenger* messenger);
void RestoreDesktop(HWND hwnd);
std::optional<LRESULT> DesktopMessage(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam);
