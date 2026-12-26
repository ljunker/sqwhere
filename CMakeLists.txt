cmake_minimum_required(VERSION 3.16)
project(sqwhere LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Threads REQUIRED)

# ---- Sd, unmodified ----

set(SD ${CMAKE_CURRENT_SOURCE_DIR}/third_party/sd)

add_library(sd STATIC
  ${SD}/common.cpp ${SD}/mapcachefile.cpp ${SD}/sdbasic.cpp ${SD}/sdconc.cpp
  ${SD}/sdconcpt.cpp ${SD}/sdctable.cpp ${SD}/sdgetout.cpp ${SD}/sdinit.cpp
  ${SD}/sdistort.cpp ${SD}/sdmain.cpp ${SD}/sdmatch.cpp ${SD}/sdmoves.cpp
  ${SD}/sdpick.cpp ${SD}/sdpreds.cpp ${SD}/sdsi.cpp ${SD}/sdtables.cpp
  ${SD}/sdtand.cpp ${SD}/sdtop.cpp ${SD}/sdutil.cpp)
target_include_directories(sd SYSTEM PUBLIC ${SD})
target_compile_options(sd PRIVATE -w)

add_executable(mkcalls ${SD}/mkcalls.cpp ${SD}/common.cpp)
target_compile_options(mkcalls PRIVATE -w)

set(SD_CALLS ${CMAKE_CURRENT_BINARY_DIR}/sd_calls.dat)
add_custom_command(
  OUTPUT ${SD_CALLS}
  COMMAND mkcalls ${SD}/sd_calls.txt   # Writes sd_calls.dat to the working directory.
  WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
  DEPENDS mkcalls ${SD}/sd_calls.txt
  COMMENT "Compiling the call database")
add_custom_target(sd_calls ALL DEPENDS ${SD_CALLS})

# ---- Engine ----

add_library(sqwhere_engine STATIC engine/src/engine.cpp engine/src/wording.cpp)
target_include_directories(sqwhere_engine PUBLIC engine/include)
target_link_libraries(sqwhere_engine PRIVATE sd Threads::Threads)
target_compile_options(sqwhere_engine PRIVATE -Wall -Wextra)

add_executable(sqwhere-cli engine/tools/sqwhere_cli.cpp engine/tools/drawing.cpp)
target_link_libraries(sqwhere-cli PRIVATE sqwhere_engine)
target_compile_options(sqwhere-cli PRIVATE -Wall -Wextra)

# ---- Tests ----

include(CTest)
if(BUILD_TESTING)
  add_executable(engine_test engine/tests/engine_test.cpp engine/tools/drawing.cpp)
  target_include_directories(engine_test PRIVATE engine/tools)
  target_link_libraries(engine_test PRIVATE sqwhere_engine)
  add_test(NAME engine_plus COMMAND engine_test ${SD_CALLS} plus)
  add_test(NAME engine_mainstream COMMAND engine_test ${SD_CALLS} mainstream)

  # The original program serves as the reference.
  add_executable(sdtty ${SD}/sdui-tty.cpp ${SD}/sdui-ttu.cpp)
  target_compile_options(sdtty PRIVATE -w)
  target_link_libraries(sdtty PRIVATE sd)

  find_package(Python3 COMPONENTS Interpreter)
  if(Python3_FOUND)
    set(COMPARE ${Python3_EXECUTABLE} ${CMAKE_CURRENT_SOURCE_DIR}/engine/tests/compare_with_sdtty.py
        $<TARGET_FILE:sqwhere-cli> $<TARGET_FILE:sdtty> ${SD_CALLS})
    add_test(NAME sdtty_known_sequences
      COMMAND ${COMPARE} --sequences ${CMAKE_CURRENT_SOURCE_DIR}/engine/tests/sequences.txt)
    add_test(NAME sdtty_random_sequences COMMAND ${COMPARE} --random 150)
  endif()
endif()
