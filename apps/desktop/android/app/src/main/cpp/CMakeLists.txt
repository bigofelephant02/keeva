cmake_minimum_required(VERSION 3.22.1)
project(keeplune_android_bridge LANGUAGES CXX)
set(POSIX_DIRECTORY_ADAPTER ../../../../../linux/runner)
add_library(keeplune_android_bridge SHARED content_bridge.cpp
    ${POSIX_DIRECTORY_ADAPTER}/directory_grant.cc)
target_include_directories(keeplune_android_bridge PRIVATE ${POSIX_DIRECTORY_ADAPTER})
target_compile_features(keeplune_android_bridge PRIVATE cxx_std_17)
target_include_directories(keeplune_android_bridge PRIVATE ../../../../../../../crates/vault_native/include)
target_link_libraries(keeplune_android_bridge PRIVATE dl)
