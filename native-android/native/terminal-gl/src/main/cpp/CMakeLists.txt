cmake_minimum_required(VERSION 3.22.1)
project(shin_terminal_gl CXX)

set(GHOSTTY_ANDROID_DIR "${SHINPHONY_REPO_ROOT}/native/ghostty_vt/android")
set(GHOSTTY_JNI_INC_DIR "${SHINPHONY_REPO_ROOT}/native-android/native/ghostty-vt/src/main/cpp")

add_library(ghostty_vt SHARED IMPORTED)
set_target_properties(ghostty_vt PROPERTIES
    IMPORTED_LOCATION "${GHOSTTY_ANDROID_DIR}/${ANDROID_ABI}/libghostty-vt.so"
)

add_library(shin_terminal_gl SHARED
    gl_renderer.cpp
    render_thread.cpp
    terminal_gl_jni.cpp
)

target_include_directories(shin_terminal_gl PRIVATE
    "${GHOSTTY_ANDROID_DIR}/include"
    "${GHOSTTY_JNI_INC_DIR}"
    "${CMAKE_CURRENT_SOURCE_DIR}"
)

target_compile_options(shin_terminal_gl PRIVATE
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

target_link_libraries(shin_terminal_gl PRIVATE
    ghostty_vt
    GLESv3
    EGL
    android
    jnigraphics
    log
    m
)

target_link_options(shin_terminal_gl PRIVATE
    -Wl,-soname,libshin_terminal_gl.so
    -Wl,-z,max-page-size=16384
    -Wl,--exclude-libs,ALL
    -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_terminal_gl.map
)
