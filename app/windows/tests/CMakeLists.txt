cmake_minimum_required(VERSION 3.14)
project(keelune_windows_tests LANGUAGES CXX)

enable_testing()
add_definitions(-DUNICODE -D_UNICODE)

add_executable(keelune_windows_tests
  "../runner/utils.cpp"
  "../runner/file_store.cpp"
  "../runner/clipboard_store.cpp"
  "../runner/held_windows.cpp"
  "../runner/local_ipc.cpp"
  "../runner/local_ipc_transport.cpp"
  "../runner/screen_capture.cpp"
  "../runner/secure_store.cpp"
  "../runner/single_instance.cpp"
  "../runner/tray_icon.cpp"
  "../runner/web_auth.cpp"
  "windows_host_test.cpp"
)

target_compile_features(keelune_windows_tests PUBLIC cxx_std_17)
target_compile_options(keelune_windows_tests PRIVATE /W4 /WX /wd4100 /EHsc /utf-8)
target_compile_definitions(keelune_windows_tests PRIVATE
  "_HAS_EXCEPTIONS=0"
  "NOMINMAX"
  "KEELUNE_WINDOWS_APP_ICON_PATH=\"${CMAKE_CURRENT_SOURCE_DIR}/../runner/resources/app_icon.ico\""
)
target_include_directories(keelune_windows_tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../runner")
target_link_libraries(keelune_windows_tests PRIVATE
  "advapi32.lib"
  "bcrypt.lib"
  "crypt32.lib"
  "ncrypt.lib"
  "ole32.lib"
  "runtimeobject.lib"
  "shell32.lib"
  "shlwapi.lib"
  "uuid.lib"
  "windowscodecs.lib"
  "wintrust.lib"
)

add_test(NAME keelune_windows_tests COMMAND keelune_windows_tests)
