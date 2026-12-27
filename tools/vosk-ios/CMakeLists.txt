# Copyright (C) 2026 Lars Junker
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds Vosk with the parts of Kaldi and OpenFst that it needs as one library for
# the iPad. Called by tools/build_vosk_ios.sh, which also gets the sources.
cmake_minimum_required(VERSION 3.20)
project(vosk_ios LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(SOURCES "" CACHE PATH "Folder with kaldi, openfst and vosk-api")

set(files)
foreach(part base matrix util feat tree gmm transform fstext hmm lm decoder lat cudamatrix nnet3 rnnlm chain ivector online2)
  file(GLOB found ${SOURCES}/kaldi/src/${part}/*.cc)
  list(FILTER found EXCLUDE REGEX "-test\\.cc$")
  list(APPEND files ${found})
endforeach()
file(GLOB openfst ${SOURCES}/openfst/src/lib/*.cc ${SOURCES}/openfst/src/extensions/ngram/*.cc)
foreach(file recognizer language_model model spk_model vosk_api postprocessor)
  list(APPEND files ${SOURCES}/vosk-api/src/${file}.cc)
endforeach()

# Both are made by configure scripts otherwise.
file(WRITE ${CMAKE_BINARY_DIR}/generated/base/version.h "#define KALDI_VERSION \"5.5\"\n#define KALDI_GIT_HEAD \"\"\n")
file(WRITE ${CMAKE_BINARY_DIR}/generated/config.h "")

add_library(vosk SHARED ${files} ${openfst})
target_include_directories(vosk PRIVATE ${CMAKE_BINARY_DIR}/generated ${SOURCES}/openfst/src/include
  ${SOURCES}/kaldi/src ${SOURCES}/vosk-api/src)
target_compile_definitions(vosk PRIVATE HAVE_CLAPACK KALDI_DOUBLEPRECISION=0 HAVE_EXECINFO_H=1 HAVE_CXXABI_H
  FST_NO_DYNAMIC_LINKING)
target_compile_options(vosk PRIVATE -O3 -w)
target_link_options(vosk PRIVATE -Wl,-dead_strip "-Wl,-exported_symbol,_vosk_*")
target_link_libraries(vosk PRIVATE "-framework Accelerate")
set_target_properties(vosk PROPERTIES INSTALL_NAME_DIR "@rpath/Vosk.framework" BUILD_WITH_INSTALL_NAME_DIR ON
  OUTPUT_NAME Vosk PREFIX "" SUFFIX "")
