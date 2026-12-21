cmake_minimum_required(VERSION 3.22.1)
project(vyse_native)

option(DOVI_ENABLE_LIBDOVI "Link real libdovi" ON)
set(DOVI_LIBDOVI_PREBUILT_ROOT "" CACHE PATH "Path to prebuilt libdovi")
set(MPV_FFMPEG_ROOT "" CACHE PATH "Path to libmpv's FFmpeg headers and shared libraries")
set(LLAMA_CPP_ROOT "" CACHE PATH "Path to vendored llama.cpp source tree")

add_library(dovi_bridge SHARED dovi_bridge.cpp)

if(DOVI_ENABLE_LIBDOVI)
    add_library(dovi_static STATIC IMPORTED)
    set_target_properties(dovi_static PROPERTIES
        IMPORTED_LOCATION "${DOVI_LIBDOVI_PREBUILT_ROOT}/${ANDROID_ABI}/lib/libdovi.a")
    target_compile_definitions(dovi_bridge PRIVATE DOVI_REAL_LINKED=1)
    target_include_directories(dovi_bridge PRIVATE ${CMAKE_SOURCE_DIR}/include)
    target_link_libraries(dovi_bridge dovi_static log)
else()
    target_compile_definitions(dovi_bridge PRIVATE DOVI_REAL_LINKED=0)
    target_link_libraries(dovi_bridge log)
endif()

foreach(ffmpeg_library avcodec avutil swresample swscale)
    add_library(${ffmpeg_library} SHARED IMPORTED)
    set_target_properties(${ffmpeg_library} PROPERTIES
        IMPORTED_LOCATION "${MPV_FFMPEG_ROOT}/native/${ANDROID_ABI}/lib${ffmpeg_library}.so")
endforeach()

add_library(ffmpegJNI SHARED
    media3_ffmpeg_decoder/ffmpeg_jni.cc)
target_compile_features(ffmpegJNI PRIVATE cxx_std_17)
target_include_directories(ffmpegJNI PRIVATE
    "${MPV_FFMPEG_ROOT}/include"
    "${CMAKE_CURRENT_SOURCE_DIR}/media3_ffmpeg_decoder")
target_link_libraries(ffmpegJNI
    avcodec
    avutil
    swresample
    android
    log)

add_library(media3ext SHARED
    nextlib_ffvideo/ffmain.cpp
    nextlib_ffvideo/ffcommon.cpp
    nextlib_ffvideo/ffvideo.cpp)
target_compile_features(media3ext PRIVATE cxx_std_17)
target_include_directories(media3ext PRIVATE
    "${MPV_FFMPEG_ROOT}/include"
    "${CMAKE_CURRENT_SOURCE_DIR}/nextlib_ffvideo")
target_link_options(media3ext PRIVATE "-Wl,-z,max-page-size=16384")
target_link_libraries(media3ext
    avcodec
    avutil
    swresample
    swscale
    android
    log)

foreach(root LLAMA_CPP_ROOT WHISPER_CPP_ROOT)
    if(${root})
        file(TO_CMAKE_PATH "${${root}}" ${root})
    endif()
endforeach()

if(LLAMA_CPP_ROOT AND EXISTS "${LLAMA_CPP_ROOT}/CMakeLists.txt" AND CMAKE_SIZEOF_VOID_P EQUAL 8)
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
    add_subdirectory("${LLAMA_CPP_ROOT}" llama_cpp_build EXCLUDE_FROM_ALL)

    add_library(vysetv_llama SHARED vysetv_llama.cpp)
    target_compile_features(vysetv_llama PRIVATE cxx_std_17)
    target_include_directories(vysetv_llama PRIVATE
        "${LLAMA_CPP_ROOT}/include"
        "${LLAMA_CPP_ROOT}/ggml/include")
    target_link_options(vysetv_llama PRIVATE "-Wl,-z,max-page-size=16384")
    target_link_libraries(vysetv_llama
        llama
        android
        log)

    if(WHISPER_CPP_ROOT AND EXISTS "${WHISPER_CPP_ROOT}/src/whisper.cpp")
        target_sources(vysetv_llama PRIVATE
            vysetv_whisper.cpp
            "${WHISPER_CPP_ROOT}/src/whisper.cpp"
            "${WHISPER_CPP_ROOT}/src/aneforge/whisper-aneforge.cpp")
        target_include_directories(vysetv_llama PRIVATE "${WHISPER_CPP_ROOT}/include" "${WHISPER_CPP_ROOT}/src")
        target_compile_definitions(vysetv_llama PRIVATE WHISPER_VERSION="1.9.6")
        target_link_libraries(vysetv_llama ggml)
    endif()
elseif(WHISPER_CPP_ROOT AND EXISTS "${WHISPER_CPP_ROOT}/src/whisper.cpp" AND LLAMA_CPP_ROOT AND EXISTS "${LLAMA_CPP_ROOT}/ggml/CMakeLists.txt")
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
    add_subdirectory("${LLAMA_CPP_ROOT}/ggml" ggml_build EXCLUDE_FROM_ALL)

    add_library(vysetv_llama SHARED
        vysetv_whisper.cpp
        "${WHISPER_CPP_ROOT}/src/whisper.cpp"
        "${WHISPER_CPP_ROOT}/src/aneforge/whisper-aneforge.cpp")
    target_compile_features(vysetv_llama PRIVATE cxx_std_17)
    target_include_directories(vysetv_llama PRIVATE
        "${WHISPER_CPP_ROOT}/include"
        "${WHISPER_CPP_ROOT}/src"
        "${LLAMA_CPP_ROOT}/ggml/include")
    target_compile_definitions(vysetv_llama PRIVATE WHISPER_VERSION="1.9.6")
    target_link_options(vysetv_llama PRIVATE "-Wl,-z,max-page-size=16384")
    target_link_libraries(vysetv_llama
        ggml
        android
        log)
endif()
