cmake_minimum_required(VERSION 3.14)
project(keeva_windows_tests LANGUAGES CXX RC)

enable_testing()
add_definitions(-DUNICODE -D_UNICODE)

add_executable(keeva_windows_tests
  "../runner/utils.cpp"
  "../runner/file_store.cpp"
  "../runner/clipboard_store.cpp"
  "../runner/held_windows.cpp"
  "../native_messaging_host/local_ipc_transport.cpp"
  "../runner/screen_capture.cpp"
  "../runner/secure_store.cpp"
  "../runner/single_instance.cpp"
  "../runner/tray_icon.cpp"
  "../runner/web_auth.cpp"
  "../runner/win32_window.cpp"
  "../runner/Runner.rc"
  "windows_host_test.cpp"
)

target_compile_features(keeva_windows_tests PUBLIC cxx_std_17)
target_compile_options(keeva_windows_tests PRIVATE /W4 /WX /wd4100 /EHsc /utf-8)
target_compile_definitions(keeva_windows_tests PRIVATE
  "_HAS_EXCEPTIONS=0"
  "NOMINMAX"
  "KEEVA_WINDOWS_APP_ICON_PATH=\"${CMAKE_CURRENT_SOURCE_DIR}/../runner/resources/app_icon.ico\""
  "KEEVA_WINDOWS_TRAY_ICON_PATH=\"${CMAKE_CURRENT_SOURCE_DIR}/../runner/resources/tray_icon.ico\""
)
set(KEEVA_FLUTTER_EPHEMERAL_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../flutter/ephemeral"
  CACHE PATH "Flutter Windows engine headers and import library")
target_include_directories(keeva_windows_tests PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/../runner"
  "${CMAKE_CURRENT_SOURCE_DIR}/../native_messaging_host"
  "${KEEVA_FLUTTER_EPHEMERAL_DIR}"
  "${KEEVA_FLUTTER_EPHEMERAL_DIR}/cpp_client_wrapper/include")
target_link_libraries(keeva_windows_tests PRIVATE
  "${KEEVA_FLUTTER_EPHEMERAL_DIR}/flutter_windows.dll.lib" "comctl32.lib" "dwmapi.lib")
add_custom_command(TARGET keeva_windows_tests POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${KEEVA_FLUTTER_EPHEMERAL_DIR}/flutter_windows.dll"
    "$<TARGET_FILE_DIR:keeva_windows_tests>/flutter_windows.dll")
target_link_libraries(keeva_windows_tests PRIVATE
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

add_test(NAME keeva_windows_tests COMMAND keeva_windows_tests)
