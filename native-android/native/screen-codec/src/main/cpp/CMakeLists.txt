cmake_minimum_required(VERSION 3.22.1)
project(shin_screen_codec CXX)

add_library(shin_screen_codec SHARED
    screen_gl_renderer.cpp
    screen_udp_socket.cpp
    screen_codec_jni.cpp
)

target_include_directories(shin_screen_codec PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}"
)

target_compile_options(shin_screen_codec PRIVATE
    -std=c++20
    -Wall
    -Wextra
    -Werror
    -fno-exceptions
    -fno-rtti
    -fvisibility=hidden
    -fvisibility-inlines-hidden
    -ffile-prefix-map=${SHINPHONY_REPO_ROOT}=.
    -ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=.
)
if(DEFINED ANDROID_NDK)
    target_compile_options(shin_screen_codec PRIVATE
        -ffile-prefix-map=${ANDROID_NDK}=.
    )
endif()

target_link_libraries(shin_screen_codec PRIVATE
    GLESv3
    EGL
    android
    log
    m
)

target_link_options(shin_screen_codec PRIVATE
    -Wl,-soname,libshin_screen_codec.so
    -Wl,-z,max-page-size=16384
    -Wl,--exclude-libs,ALL
    -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_screen_codec.map
)
