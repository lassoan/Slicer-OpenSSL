#
# Repackage the OpenSSL build that CPython uses on Windows (x64 or arm64) for Slicer.
#
# CPython's Windows builds of OpenSSL are published in the python/cpython-bin-deps
# repository, with one tag per OpenSSL version (for example "openssl-bin-3.5.10"). This
# script gets the files of one architecture at a pinned commit, checks them, and creates
# OpenSSL_<version>-win-<arch>.tar.gz with this layout:
#
#   OpenSSL_<version>-win-<arch>/
#     bin/      libcrypto and libssl DLLs and their .pdb files
#     lib/      libcrypto.lib, libssl.lib (import libraries)
#     include/  headers (include/openssl/*.h), and applink.c in include/ and include/openssl/
#     LICENSE.txt
#     SOURCE.txt  where the files come from
#
# The DLL names are kept as CPython builds them (the import libraries refer to them):
# libcrypto-3.dll and libssl-3.dll for x64, libcrypto-3-arm64.dll and libssl-3-arm64.dll
# for arm64. Only Release builds are available; OpenSSL has a C interface, so they can be
# used in all build configurations.
#
#   cmake -DARCH=arm64 -DWORK_DIR=C:/t/ossl -DOUT_DIR=C:/t/ossl/dist [options] -P scripts/repackage-cpython.cmake
#
# Options:
#   TAG, COMMIT          tag of python/cpython-bin-deps, and the commit it must point to
#   TEST                 test the archive with scripts/test-openssl.cmake (needs a compiler
#                        for the architecture and a computer that can run its programs)
#   REQUIRE_SIGNATURE    fail if the DLLs do not have a valid Authenticode signature
#                        (checked on Windows only, with PowerShell)
#
# Needs git. The files in the archive get the time of the commit, so for the same input
# files the archived tar file is identical (only the gzip header, which records when it
# was compressed, differs).
#
cmake_minimum_required(VERSION 3.20)

if(NOT TAG)
  set(TAG "openssl-bin-3.5.10")
endif()
if(NOT COMMIT)
  set(COMMIT "ef8a8d56d8eb5285bef39a1c6c9887f48b9b9d58")
endif()

foreach(var IN ITEMS ARCH WORK_DIR OUT_DIR)
  if(NOT ${var})
    message(FATAL_ERROR "${var} is not set")
  endif()
endforeach()
if(ARCH STREQUAL "x64")
  set(source_arch "amd64")
  set(dll_suffix "-3")
elseif(ARCH STREQUAL "arm64")
  set(source_arch "arm64")
  set(dll_suffix "-3-arm64")
else()
  message(FATAL_ERROR "ARCH must be x64 or arm64")
endif()
if(NOT TAG MATCHES "^openssl-bin-([0-9]+\\.[0-9]+\\.[0-9]+[a-z]?)$")
  message(FATAL_ERROR "Unexpected tag name: ${TAG}")
endif()
set(version "${CMAKE_MATCH_1}")
string(REPLACE "." "_" version_underscore "${version}")
set(name "OpenSSL_${version_underscore}-win-${ARCH}")

file(MAKE_DIRECTORY "${WORK_DIR}" "${OUT_DIR}")
file(REAL_PATH "${WORK_DIR}" WORK_DIR)
file(REAL_PATH "${OUT_DIR}" OUT_DIR)

find_package(Git REQUIRED)

function(run)
  execute_process(COMMAND ${ARGN} RESULT_VARIABLE result COMMAND_ECHO STDOUT)
  if(NOT result EQUAL 0)
    message(FATAL_ERROR "Failed (${result})")
  endif()
endfunction()

#-----------------------------------------------------------------------------
message(STATUS "=== Get ${TAG} (${source_arch}) from python/cpython-bin-deps")

set(checkout "${WORK_DIR}/cpython-bin-deps-${ARCH}")
file(REMOVE_RECURSE "${checkout}")
run("${GIT_EXECUTABLE}" clone --quiet --depth 1 --branch "${TAG}" --filter=blob:none --no-checkout
  https://github.com/python/cpython-bin-deps.git "${checkout}")
run("${GIT_EXECUTABLE}" -C "${checkout}" sparse-checkout set --no-cone "/${source_arch}/")
run("${GIT_EXECUTABLE}" -C "${checkout}" checkout --quiet)
execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${checkout}" rev-parse HEAD
  OUTPUT_VARIABLE head_commit OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
if(NOT head_commit STREQUAL COMMIT)
  message(FATAL_ERROR "Tag ${TAG} points to commit ${head_commit}, not the expected ${COMMIT}. "
    "Check the tag before updating the pinned commit.")
endif()
message(STATUS "Commit OK: ${head_commit}")
# Commit time in UTC, for the file times in the archive.
set(ENV{TZ} "UTC")
execute_process(COMMAND "${GIT_EXECUTABLE}" -C "${checkout}" log -1 --format=%cd --date=format-local:%Y-%m-%d\ %H:%M:%S
  OUTPUT_VARIABLE commit_time OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY
  )
set(source "${checkout}/${source_arch}")

#-----------------------------------------------------------------------------
message(STATUS "=== Check files")

set(dlls "libcrypto${dll_suffix}.dll" "libssl${dll_suffix}.dll")
foreach(file IN ITEMS ${dlls} libcrypto.lib libssl.lib LICENSE.txt include/applink.c include/openssl/ssl.h include/openssl/opensslv.h)
  if(NOT EXISTS "${source}/${file}")
    message(FATAL_ERROR "Missing from ${TAG}/${source_arch}: ${file}")
  endif()
endforeach()

file(STRINGS "${source}/include/openssl/opensslv.h" version_line REGEX "#[ \t]*define[ \t]+OPENSSL_VERSION_STR[ \t]")
if(NOT version_line MATCHES "\"([^\"]+)\"")
  message(FATAL_ERROR "OPENSSL_VERSION_STR not found in opensslv.h")
endif()
if(NOT CMAKE_MATCH_1 STREQUAL version)
  message(FATAL_ERROR "Headers are for OpenSSL ${CMAKE_MATCH_1}, not ${version}")
endif()
message(STATUS "Headers: OpenSSL ${version}")

# The architecture of the DLLs is checked by scripts/test-openssl.cmake (TEST option).
if(CMAKE_HOST_WIN32)
  foreach(dll IN LISTS dlls)
    file(TO_NATIVE_PATH "${source}/${dll}" dll_path)
    execute_process(
      # PSModulePath is cleared: when started from PowerShell 7 (as in GitHub Actions), it lists
      # PowerShell 7 modules, and Windows PowerShell then cannot load Get-AuthenticodeSignature.
      COMMAND "${CMAKE_COMMAND}" -E env --unset=PSModulePath powershell -NoProfile -NonInteractive -Command
        "$s = Get-AuthenticodeSignature -LiteralPath '${dll_path}'; $n = if ($s.SignerCertificate) { $s.SignerCertificate.Subject } else { 'none' }; Write-Output \"$($s.Status), signer: $n\""
      OUTPUT_VARIABLE signature OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY
      )
    message(STATUS "${dll}: signature ${signature}")
    if(REQUIRE_SIGNATURE AND NOT signature MATCHES "^Valid,")
      message(FATAL_ERROR "${dll} does not have a valid signature")
    endif()
  endforeach()
elseif(REQUIRE_SIGNATURE)
  message(FATAL_ERROR "Signatures can only be checked on Windows")
endif()

#-----------------------------------------------------------------------------
message(STATUS "=== Create ${name}")

set(staging "${WORK_DIR}/staging-${ARCH}")
file(REMOVE_RECURSE "${staging}")
set(root "${staging}/${name}")
file(GLOB binaries "${source}/*.dll" "${source}/*.pdb")
file(GLOB libraries "${source}/*.lib")
file(COPY ${binaries} DESTINATION "${root}/bin")
file(COPY ${libraries} DESTINATION "${root}/lib")
# CPython's include folder also contains the templates the headers are generated from.
file(COPY "${source}/include" DESTINATION "${root}" PATTERN "*.h.in" EXCLUDE)
# Python's "_ssl" extension (python-cmake-buildsystem) expects applink.c in include/openssl.
file(COPY "${source}/include/applink.c" DESTINATION "${root}/include/openssl")
file(COPY "${source}/LICENSE.txt" DESTINATION "${root}")
file(WRITE "${root}/SOURCE.txt" "OpenSSL ${version} for Windows ${ARCH}, built by the CPython project.

Files of the \"${source_arch}\" folder of https://github.com/python/cpython-bin-deps
tag ${TAG}, commit ${COMMIT}
https://github.com/python/cpython-bin-deps/tree/${COMMIT}/${source_arch}

Repackaged by https://github.com/Slicer/Slicer-OpenSSL (scripts/repackage-cpython.cmake).
")

set(archive "${OUT_DIR}/${name}.tar.gz")
file(REMOVE "${archive}")
run("${CMAKE_COMMAND}" -E tar czf "${archive}" --format=gnutar "--mtime=${commit_time} UTC" "${name}"
  WORKING_DIRECTORY "${staging}")
file(SHA256 "${archive}" hash)
file(SIZE "${archive}" size)
math(EXPR size_mb "(${size} + 524288) / 1048576")
message(STATUS "${archive}")
message(STATUS "  size: ${size_mb} MB")
message(STATUS "  SHA256: ${hash}")

#-----------------------------------------------------------------------------
if(TEST)
  message(STATUS "=== Test")
  run("${CMAKE_COMMAND}" "-DARCHIVE=${archive}" "-DARCH=${ARCH}" "-DVERSION=${version}"
    "-DWORK_DIR=${WORK_DIR}" -P "${CMAKE_CURRENT_LIST_DIR}/test-openssl.cmake")
endif()

message(STATUS "=== Done: ${archive}")
