cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

add_executable(${BINARY_NAME}
  "clipboard_store.cc"
  "file_store.cc"
  "held_windows.cc"
  "local_ipc.cc"
  "local_ipc_transport.cc"
  "main.cc"
  "my_application.cc"
  "platform_channel.cc"
  "screen_capture.cc"
  "secondary_window.cc"
  "secure_store.cc"
  "system_events.cc"
  "theme_policy.cc"
  "theme_sync.cc"
  "tray_icon.cc"
  "utils.cc"
  "web_auth.cc"
  "window_chrome.cc"
  "window_chrome_geometry.cc"
  "window_manager.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

apply_standard_settings(${BINARY_NAME})

target_compile_definitions(${BINARY_NAME} PRIVATE "APPLICATION_ID=\"${APPLICATION_ID}\"")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

target_link_libraries(${BINARY_NAME} PRIVATE
  flutter
  PkgConfig::GTK
  PkgConfig::GIO
  PkgConfig::GIO_UNIX
  PkgConfig::LIBSECRET
  PkgConfig::GDK_PIXBUF
  PkgConfig::LIBPNG
  dl
  pthread
)

add_dependencies(${BINARY_NAME} flutter_assemble)
