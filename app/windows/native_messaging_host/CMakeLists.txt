cmake_minimum_required(VERSION 3.14)
project(native_messaging_host LANGUAGES CXX)

add_executable(KeeluneNativeMessagingHost
  "main.cpp"
  "../runner/local_ipc_transport.cpp"
  "../runner/utils.cpp"
)

apply_standard_settings(KeeluneNativeMessagingHost)

target_compile_definitions(KeeluneNativeMessagingHost PRIVATE "NOMINMAX")
target_include_directories(KeeluneNativeMessagingHost PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/../runner"
)
target_link_libraries(KeeluneNativeMessagingHost PRIVATE
  "advapi32.lib"
  "bcrypt.lib"
  "crypt32.lib"
  "shell32.lib"
  "wintrust.lib"
)

set_target_properties(KeeluneNativeMessagingHost PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_BINARY_DIR}/runner/Debug"
  RUNTIME_OUTPUT_DIRECTORY_PROFILE "${CMAKE_BINARY_DIR}/runner/Profile"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/runner/Release"
)
