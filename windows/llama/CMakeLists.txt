cmake_minimum_required(VERSION 3.19)

set(LLAMA_CPP_ROOT "${CMAKE_SOURCE_DIR}/../third_party/llama.cpp")
if(EXISTS "${LLAMA_CPP_ROOT}/CMakeLists.txt")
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

  add_library(vysetv_llama SHARED "${CMAKE_SOURCE_DIR}/../android/app/src/main/cpp/vysetv_llama.cpp")
  target_compile_features(vysetv_llama PRIVATE cxx_std_17)
  target_compile_options(vysetv_llama PRIVATE /EHsc /wd4100 /wd4244 /wd4267)
  target_compile_definitions(vysetv_llama PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX)
  target_include_directories(vysetv_llama PRIVATE
    "${LLAMA_CPP_ROOT}/include"
    "${LLAMA_CPP_ROOT}/ggml/include")
  target_link_libraries(vysetv_llama PRIVATE llama)

  set(WHISPER_CPP_ROOT "${CMAKE_SOURCE_DIR}/../third_party/whisper.cpp")
  if(EXISTS "${WHISPER_CPP_ROOT}/src/whisper.cpp")
    target_sources(vysetv_llama PRIVATE
      "${CMAKE_SOURCE_DIR}/../android/app/src/main/cpp/vysetv_whisper.cpp"
      "${WHISPER_CPP_ROOT}/src/whisper.cpp"
      "${WHISPER_CPP_ROOT}/src/aneforge/whisper-aneforge.cpp")
    target_include_directories(vysetv_llama PRIVATE "${WHISPER_CPP_ROOT}/include" "${WHISPER_CPP_ROOT}/src")
    target_compile_definitions(vysetv_llama PRIVATE WHISPER_VERSION="1.9.6")
    target_link_libraries(vysetv_llama PRIVATE ggml)
    target_compile_options(vysetv_llama PRIVATE /utf-8 /wd4305)
  endif()
endif()
