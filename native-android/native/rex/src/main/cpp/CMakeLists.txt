cmake_minimum_required(VERSION 3.22.1)
project(shin_rex_jni C)

set(REX_ROOT "${SHINPHONY_REPO_ROOT}/native/rex_snapshot")
set(GHOSTTY_ANDROID_DIR "${SHINPHONY_REPO_ROOT}/native/ghostty_vt/android")

add_library(ghostty_vt SHARED IMPORTED)
set_target_properties(ghostty_vt PROPERTIES
    IMPORTED_LOCATION "${GHOSTTY_ANDROID_DIR}/${ANDROID_ABI}/libghostty-vt.so"
)

add_library(rex_snapshot SHARED IMPORTED)
set_target_properties(rex_snapshot PROPERTIES
    IMPORTED_LOCATION "${REX_ROOT}/android/${ANDROID_ABI}/librex_snapshot.so"
)

add_library(shin_rex_jni SHARED rex_jni.c)
target_include_directories(shin_rex_jni PRIVATE "${REX_ROOT}")
target_compile_options(shin_rex_jni PRIVATE
    -std=c11
    -Wall
    -Wextra
    -Werror
    -fvisibility=hidden
)
target_link_libraries(shin_rex_jni PRIVATE rex_snapshot ghostty_vt)
target_link_options(shin_rex_jni PRIVATE
    -Wl,-soname,libshin_rex_jni.so
    -Wl,-z,max-page-size=16384
    -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_rex_jni.map
)
