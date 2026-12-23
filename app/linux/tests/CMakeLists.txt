cmake_minimum_required(VERSION 3.14)
project(keeva_linux_tests LANGUAGES CXX)

enable_testing()

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(GIO REQUIRED IMPORTED_TARGET gio-2.0)
pkg_check_modules(GIO_UNIX REQUIRED IMPORTED_TARGET gio-unix-2.0)
pkg_check_modules(LIBSECRET REQUIRED IMPORTED_TARGET libsecret-1)
pkg_check_modules(GDK_PIXBUF REQUIRED IMPORTED_TARGET gdk-pixbuf-2.0)
pkg_check_modules(LIBPNG REQUIRED IMPORTED_TARGET libpng)

add_executable(keeva_linux_tests
  "../native_messaging_host/local_ipc_transport.cc"
  "../runner/clipboard_store.cc"
  "../runner/file_store.cc"
  "../runner/held_windows.cc"
  "../runner/screen_capture.cc"
  "../runner/secure_store.cc"
  "../runner/theme_policy.cc"
  "../runner/tray_icon.cc"
  "../runner/utils.cc"
  "../runner/web_auth.cc"
  "../runner/window_chrome_geometry.cc"
  "linux_host_test.cc"
)

target_compile_features(keeva_linux_tests PUBLIC cxx_std_17)
target_compile_options(keeva_linux_tests PRIVATE -Wall -Wextra -Werror -Wno-unused-parameter)
target_include_directories(keeva_linux_tests PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/../runner"
  "${CMAKE_CURRENT_SOURCE_DIR}/../native_messaging_host"
)
target_link_libraries(keeva_linux_tests PRIVATE
  PkgConfig::GTK
  PkgConfig::GIO
  PkgConfig::GIO_UNIX
  PkgConfig::LIBSECRET
  PkgConfig::GDK_PIXBUF
  PkgConfig::LIBPNG
  dl
  pthread
)

add_test(NAME keeva_linux_tests COMMAND keeva_linux_tests)
