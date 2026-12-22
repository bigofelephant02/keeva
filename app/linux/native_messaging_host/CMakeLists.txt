cmake_minimum_required(VERSION 3.14)
project(KeevaNativeMessagingHost LANGUAGES CXX)

add_executable(KeevaNativeMessagingHost
  "main.cc"
  "../runner/local_ipc_transport.cc"
  "../runner/utils.cc"
)

if(COMMAND apply_standard_settings)
  apply_standard_settings(KeevaNativeMessagingHost)
else()
  target_compile_features(KeevaNativeMessagingHost PUBLIC cxx_std_17)
  target_compile_options(KeevaNativeMessagingHost PRIVATE -Wall -Wextra -Werror -Wno-unused-parameter)
endif()

target_include_directories(KeevaNativeMessagingHost PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../runner")
target_link_libraries(KeevaNativeMessagingHost PRIVATE pthread)
