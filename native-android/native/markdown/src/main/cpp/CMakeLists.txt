cmake_minimum_required(VERSION 3.22.1)
project(shin_markdown_jni LANGUAGES C)

set(CMAKE_C_STANDARD 99)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)
add_library(shin_markdown_jni SHARED
    markdown_jni.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMarkdown/md4c.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMarkdown/entity.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMermaid/mermaid_api.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMermaid/mermaid_parser.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMermaid/mermaid_layout.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMermaid/mermaid_emit.c
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinHcFormat/Sources/CHcMessage/chc_message.c
)
target_include_directories(shin_markdown_jni PRIVATE
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMarkdown/include
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinMarkdown/Sources/CMermaid/include
    ${SHINPHONY_REPO_ROOT}/native-ios/Packages/ShinHcFormat/Sources/CHcMessage/include
)
target_compile_options(shin_markdown_jni PRIVATE
    -O2 -flto -fvisibility=hidden -ffunction-sections -fdata-sections
    -ffile-prefix-map=${SHINPHONY_REPO_ROOT}=.
)
set_source_files_properties(markdown_jni.c PROPERTIES
    COMPILE_OPTIONS "-Wall;-Wextra;-Wpedantic;-Werror"
)
target_link_options(shin_markdown_jni PRIVATE -flto)
if(NOT WIN32)
    target_link_libraries(shin_markdown_jni PRIVATE m)
endif()
if(ANDROID)
    target_link_options(shin_markdown_jni PRIVATE
        -Wl,-z,max-page-size=16384
        -Wl,--gc-sections
        -Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/libshin_markdown_jni.map
    )
else()
    if(APPLE)
        set(JNI_PLATFORM darwin)
    else()
        set(JNI_PLATFORM linux)
    endif()
    target_include_directories(shin_markdown_jni PRIVATE "$ENV{JAVA_HOME}/include" "$ENV{JAVA_HOME}/include/${JNI_PLATFORM}")
endif()
