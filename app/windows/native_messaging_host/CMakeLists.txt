cmake_minimum_required(VERSION 3.14)
project(native_messaging_host LANGUAGES CXX RC)

add_executable(KeevaNativeMessagingHost
  "main.cpp"
  "../runner/local_ipc_transport.cpp"
  "../runner/utils.cpp"
  "helper.rc"
  "helper.exe.manifest"
)

apply_standard_settings(KeevaNativeMessagingHost)

if(DEFINED FLUTTER_VERSION)
  target_compile_definitions(KeevaNativeMessagingHost PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
endif()
if(DEFINED FLUTTER_VERSION_MAJOR)
  target_compile_definitions(KeevaNativeMessagingHost PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
endif()
if(DEFINED FLUTTER_VERSION_MINOR)
  target_compile_definitions(KeevaNativeMessagingHost PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
endif()
if(DEFINED FLUTTER_VERSION_PATCH)
  target_compile_definitions(KeevaNativeMessagingHost PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
endif()
if(DEFINED FLUTTER_VERSION_BUILD)
  target_compile_definitions(KeevaNativeMessagingHost PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
endif()

target_compile_definitions(KeevaNativeMessagingHost PRIVATE "NOMINMAX")
target_include_directories(KeevaNativeMessagingHost PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/../runner"
)
target_link_libraries(KeevaNativeMessagingHost PRIVATE
  "advapi32.lib"
  "bcrypt.lib"
  "crypt32.lib"
  "shell32.lib"
  "wintrust.lib"
  "user32.lib"
)

set_target_properties(KeevaNativeMessagingHost PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY_DEBUG "${CMAKE_BINARY_DIR}/runner/Debug"
  RUNTIME_OUTPUT_DIRECTORY_PROFILE "${CMAKE_BINARY_DIR}/runner/Profile"
  RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_BINARY_DIR}/runner/Release"
)
