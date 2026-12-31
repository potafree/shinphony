cmake_minimum_required(VERSION 3.22.1)
project(shin_ghostty_jni C)

set(GHOSTTY_ANDROID_DIR "${SHINPHONY_REPO_ROOT}/native/ghostty_vt/android")

add_library(ghostty_vt SHARED IMPORTED)
set_target_properties(ghostty_vt PROPERTIES
    IMPORTED_LOCATION "${GHOSTTY_ANDROID_DIR}/${ANDROID_ABI}/libghostty-vt.so"
)

add_library(shin_ghostty_jni SHARED ghostty_jni.c)
target_include_directories(shin_ghostty_jni PRIVATE "${GHOSTTY_ANDROID_DIR}/include")
target_compile_options(shin_ghostty_jni PRIVATE
    -std=c11
    -Wall
    -Wextra
    -Werror
    -fvisibility=hidden
    -ffile-prefix-map=${SHINPHONY_REPO_ROOT}=.
    -ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=.
)
target_link_libraries(shin_ghostty_jni PRIVATE ghostty_vt)
target_link_options(shin_ghostty_jni PRIVATE
    -Wl,-soname,libshin_ghostty_jni.so
    -Wl,-z,max-page-size=16384
    -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_ghostty_jni.map
)
