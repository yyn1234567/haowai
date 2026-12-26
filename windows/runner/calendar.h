#pragma once
#include <string>

bool CalendarPermission();
int SyncCalendar(const std::string& json);
void Notify(const std::string& title, const std::string& text);
void InitNotifications();
