cmake_minimum_required(VERSION 3.22.1)
project(shin_ssh_jni C)

set(SSH_ANDROID_DIR "${SHINPHONY_REPO_ROOT}/native/ssh_android")

add_library(ssh2_static STATIC IMPORTED)
set_target_properties(ssh2_static PROPERTIES
    IMPORTED_LOCATION "${SSH_ANDROID_DIR}/${ANDROID_ABI}/libssh2.a"
)

add_library(crypto_static STATIC IMPORTED)
set_target_properties(crypto_static PROPERTIES
    IMPORTED_LOCATION "${SSH_ANDROID_DIR}/${ANDROID_ABI}/libcrypto.a"
)

add_library(shin_ssh_jni SHARED
    ssh_session.c
    ssh_jni.c
)
target_include_directories(shin_ssh_jni PRIVATE "${SSH_ANDROID_DIR}/include")
target_compile_options(shin_ssh_jni PRIVATE
    -std=c11
    -Wall
    -Wextra
    -Werror
    -fvisibility=hidden
)
target_link_libraries(shin_ssh_jni PRIVATE ssh2_static crypto_static)
target_link_options(shin_ssh_jni PRIVATE
    -Wl,--exclude-libs,ALL
    -Wl,-soname,libshin_ssh_jni.so
    -Wl,-z,max-page-size=16384
    -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_ssh_jni.map
)
