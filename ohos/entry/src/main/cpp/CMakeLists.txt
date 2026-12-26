cmake_minimum_required(VERSION 3.4.1)
project(rhine_node)

add_library(rhine_node SHARED node_host.cpp)
target_link_libraries(rhine_node PUBLIC ace_napi.z hilog_ndk.z)
