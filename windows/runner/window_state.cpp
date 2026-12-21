#include "window_state.h"

#include <windows.h>
#include <shlobj.h>

#include <filesystem>
#include <fstream>
#include <string>
#include <system_error>

namespace {

std::filesystem::path ConfigDirectory() {
  PWSTR app_data = nullptr;
  std::filesystem::path directory;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_RoamingAppData, 0, nullptr,
                                       &app_data))) {
    directory = std::filesystem::path(app_data) / L"bonitochat";
  }
  ::CoTaskMemFree(app_data);
  return directory;
}

// Exists while the window is maximized.
std::filesystem::path MaximizedMarker() {
  std::filesystem::path directory = ConfigDirectory();
  return directory.empty() ? directory : directory / L"window-maximized";
}

}  // namespace

bool ShouldStartMaximized() {
  std::filesystem::path directory = ConfigDirectory();
  if (directory.empty()) {
    return false;
  }

  // "maximized" or "windowed"; missing to restore the last state.
  std::ifstream mode_file(directory / L"window-start-mode");
  std::string mode;
  if (mode_file >> mode) {
    if (mode == "maximized") {
      return true;
    }
    if (mode == "windowed") {
      return false;
    }
  }

  std::error_code error;
  return std::filesystem::exists(MaximizedMarker(), error);
}

void SaveMaximized(bool maximized) {
  std::filesystem::path marker = MaximizedMarker();
  if (marker.empty()) {
    return;
  }

  std::error_code error;
  if (!maximized) {
    std::filesystem::remove(marker, error);
    return;
  }

  std::filesystem::create_directories(marker.parent_path(), error);
  std::ofstream(marker) << "1";
}
