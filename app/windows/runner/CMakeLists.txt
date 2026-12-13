cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

add_executable(${BINARY_NAME} WIN32
  "clipboard_store.cpp"
  "file_store.cpp"
  "flutter_window.cpp"
  "held_windows.cpp"
  "local_ipc.cpp"
  "local_ipc_transport.cpp"
  "main.cpp"
  "platform_channel.cpp"
  "platform_channel_handlers.cpp"
  "screen_capture.cpp"
  "secondary_window.cpp"
  "secure_store.cpp"
  "single_instance.cpp"
  "tray_icon.cpp"
  "utils.cpp"
  "web_auth.cpp"
  "win32_window.cpp"
  "window_manager.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})

target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_plugin)
target_link_libraries(${BINARY_NAME} PRIVATE
  "advapi32.lib"
  "bcrypt.lib"
  "comctl32.lib"
  "crypt32.lib"
  "dwmapi.lib"
  "ncrypt.lib"
  "ole32.lib"
  "runtimeobject.lib"
  "shell32.lib"
  "shlwapi.lib"
  "uuid.lib"
  "windowscodecs.lib"
  "wintrust.lib"
  "wtsapi32.lib"
)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

add_dependencies(${BINARY_NAME} flutter_assemble)
