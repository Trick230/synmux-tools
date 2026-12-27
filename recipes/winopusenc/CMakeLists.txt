# opusenc and libopusenc, which have no CMake files of their own. PARTS holds their sources.
cmake_minimum_required(VERSION 3.20)
project(winopusenc C)
find_package(Threads REQUIRED)
find_package(Opus CONFIG REQUIRED)
find_package(Ogg CONFIG REQUIRED)
find_package(FLAC CONFIG REQUIRED)
set(enc ${PARTS}/libopusenc)
set(tools ${PARTS}/opus-tools)

file(GLOB sources ${enc}/src/*.c)
add_library(ope STATIC ${sources})
target_include_directories(ope PUBLIC ${enc}/include PRIVATE ${CMAKE_PREFIX_PATH}/include/opus)
target_compile_definitions(ope PRIVATE OPE_BUILD RANDOM_PREFIX=libopusenc OUTSIDE_SPEEX RESAMPLE_FULL_SINC_TABLE
    PACKAGE_NAME="libopusenc" PACKAGE_VERSION="0.3")

foreach(name opus_header opusenc tagcompare audio-in diag_range flac)
    list(APPEND program ${tools}/src/${name}.c)
endforeach()
list(APPEND program ${tools}/win32/unicode_support.c ${CMAKE_CURRENT_SOURCE_DIR}/getopt.c ${tools}/share/getopt1.c)
add_executable(opusenc ${program})
target_include_directories(opusenc PRIVATE ${tools} ${tools}/include ${tools}/src ${tools}/win32 ${CMAKE_PREFIX_PATH}/include ${CMAKE_PREFIX_PATH}/include/opus)
target_compile_definitions(opusenc PRIVATE HAVE_LIBFLAC FLAC__NO_DLL PACKAGE_NAME="opus-tools" PACKAGE_VERSION="0.2"
    fopen_utf8=tools_fopen_utf8 unlink_utf8=tools_unlink_utf8) # FLAC has its own of these names
target_link_libraries(opusenc PRIVATE ope FLAC::FLAC Ogg::ogg Opus::opus)
target_compile_definitions(ope PRIVATE $<$<C_COMPILER_ID:GNU>:VAR_ARRAYS>)
install(TARGETS opusenc)
