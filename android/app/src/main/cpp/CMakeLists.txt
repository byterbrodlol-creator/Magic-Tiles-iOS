cmake_minimum_required(VERSION 3.22.1)
project(MagicTilesAndroid LANGUAGES CXX)
# Compile the same four C++ translation units used by the iOS C ABI.
set(CORE ${CMAKE_CURRENT_LIST_DIR}/../../../../../PhononCore)
add_library(magic_phonon SHARED phonon_jni.cpp
    ${CORE}/src/spectrum.cpp ${CORE}/src/fusion.cpp ${CORE}/src/patterns.cpp ${CORE}/src/bridge.cpp)
target_include_directories(magic_phonon PRIVATE ${CORE}/include)
target_compile_features(magic_phonon PRIVATE cxx_std_17)
target_compile_options(magic_phonon PRIVATE -O2 -Wall -Wextra -fvisibility=hidden)
target_link_options(magic_phonon PRIVATE "-Wl,-z,max-page-size=16384")
