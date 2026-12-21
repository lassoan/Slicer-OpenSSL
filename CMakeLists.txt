cmake_minimum_required(VERSION 3.25)

#
# This project allows to configure, build, archive and upload an OpenSSL install tree.
#

if(DEFINED UPLOAD_PACKAGE_SCRIPT)
  message("----------------------")
  message("${PACKAGE_NAME}")
  message("  os: ${PACKAGE_OS}")
  message("  arch: ${PACKAGE_ARCH}")
  message("  version: ${PACKAGE_VERSION}")

  set(gh_project "Slicer/Slicer-OpenSSL")
  set(ENV{GITHUB_TOKEN} ${GITHUB_TOKEN})

  execute_process(
    COMMAND ${GITHUB_RELEASE_EXECUTABLE} release ${gh_project} create ${PACKAGE_VERSION} --publish
    )

  execute_process(
    COMMAND ${GITHUB_RELEASE_EXECUTABLE} asset ${gh_project} upload ${PACKAGE_VERSION} ${PACKAGE_NAME}
    WORKING_DIRECTORY ${ARCHIVE_DIR}
    )
  return()
endif()

project(OpenSSL)
include(ExternalProject)

set(OPENSSL_VERSION "3.5.10" CACHE STRING "Version of OpenSSL to build")

# Use github archive instead of the one hosted on openssl.org because of CMake bug #13251
set(source_archive_1.1.1g_url "https://github.com/openssl/openssl/archive/OpenSSL_1_1_1g.tar.gz")
set(source_archive_1.1.1g_hash "SHA256=281e4f13142b53657bd154481e18195b2d477572fdffa8ed1065f73ef5a19777")

# Starting with OpenSSL 3, source archives are published as GitHub release assets.
set(source_archive_3.5.10_url "https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz")
set(source_archive_3.5.10_hash "SHA256=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03")

set(version ${OPENSSL_VERSION})
if(NOT DEFINED source_archive_${version}_hash)
  message(FATAL_ERROR "OpenSSL version ${version} is not recognized by ${PROJECT_NAME} build system: "
                      "Variable 'source_archive_${version}_hash' is not defined !")
endif()
string(REPLACE "." "_" version_underscore ${version})
set(source_archive_name "OpenSSL_${version_underscore}")
math(EXPR bitness "${CMAKE_SIZEOF_VOID_P} * 8")

# Architecture, from the platform of the Visual Studio generator (-A option).
# The archive names keep the bitness (32 or 64) used by earlier releases for x86 and x64.
set(platform "${CMAKE_VS_PLATFORM_NAME}")
if(NOT platform)
  set(platform "${CMAKE_GENERATOR_PLATFORM}")
endif()
string(TOUPPER "${platform}" platform)
if(platform STREQUAL "ARM64")
  set(openssl_target "VC-WIN64-ARM")
  set(arch_name "arm64")
elseif(bitness EQUAL 64)
  set(openssl_target "VC-WIN64A")
  set(arch_name "x64")
else()
  set(openssl_target "VC-WIN32")
  set(arch_name "x86")
endif()

set(binary_archive_name "${source_archive_name}-install-msvc${MSVC_VERSION}-${arch_name}")
set(binary_archive_name_with_config "${binary_archive_name}-${CMAKE_BUILD_TYPE}")

find_program(PERL_COMMAND "Path to perl executable")
if(NOT PERL_COMMAND)
  message(FATAL_ERROR "PERL_COMMAND is not set !")
endif()

option(UPLOAD_PACKAGES "Upload package(s)" ON)
if(UPLOAD_PACKAGES)
  find_program(GITHUB_RELEASE_EXECUTABLE "Path to GitHub release executable")
  if(NOT GITHUB_RELEASE_EXECUTABLE)
    message(FATAL_ERROR "GITHUB_RELEASE_EXECUTABLE is not set !")
  endif()
  set(GITHUB_TOKEN "" CACHE STRING "GitHub token")
  if("x${GITHUB_TOKEN}" STREQUAL "x")
    message(FATAL_ERROR "GITHUB_TOKEN is not set !")
  endif()
  set(package_upload_options
    -DGITHUB_RELEASE_EXECUTABLE:STRING=${GITHUB_RELEASE_EXECUTABLE}
    -DGITHUB_TOKEN:STRING=${GITHUB_TOKEN}
    )
endif()

option(SUPERBUILD "Build ${proj} Debug and Release tree" ON)

# Earlier releases were built without assembly code, which does not need NASM
# (for x86 and x64), but makes cryptographic operations slower.
option(OPENSSL_NO_ASM "Build OpenSSL without assembly code" ON)

set(proj ${PROJECT_NAME})

if(NOT SUPERBUILD)

  set(config_options
    no-tests
    --prefix=${CMAKE_BINARY_DIR}/${binary_archive_name_with_config}
    --openssldir=${CMAKE_BINARY_DIR}/${binary_archive_name_with_config}
    )
  if(OPENSSL_NO_ASM)
    list(APPEND config_options no-asm)
  endif()

  set(config "${openssl_target}")

  if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    list(APPEND config_options "--debug")
  else()
    list(APPEND config_options "--release")
  endif()

  # Environment for building OpenSSL with nmake. With a Visual Studio generator, it is
  # the environment of the Visual Studio instance and architecture selected by CMake
  # (captured from vcvarsall.bat), so that no Visual Studio command prompt is needed.
  # With other generators (for example "NMake Makefiles"), the environment CMake was
  # started from is used.
  #
  # Path lists are passed with "|" instead of ";" (see LIST_SEPARATOR below), and only
  # the directories added by vcvarsall.bat are prepended to PATH, to keep the commands
  # short.
  set(build_env "")
  set(nmake_hints "")
  if(CMAKE_GENERATOR MATCHES "^Visual Studio" AND CMAKE_GENERATOR_INSTANCE)
    string(TOUPPER "${CMAKE_HOST_SYSTEM_PROCESSOR}" host_processor)
    if(host_processor STREQUAL "ARM64")
      set(vcvars_host "arm64")
    else()
      set(vcvars_host "amd64")
    endif()
    if(platform STREQUAL "ARM64")
      set(vcvars_target "arm64")
    elseif(bitness EQUAL 64)
      set(vcvars_target "amd64")
    else()
      set(vcvars_target "x86")
    endif()
    if(vcvars_host STREQUAL vcvars_target)
      set(vcvars_arch "${vcvars_host}")
    else()
      set(vcvars_arch "${vcvars_host}_${vcvars_target}")
    endif()
    file(TO_NATIVE_PATH "${CMAKE_GENERATOR_INSTANCE}/VC/Auxiliary/Build/vcvarsall.bat" vcvarsall)
    if(NOT EXISTS "${vcvarsall}")
      message(FATAL_ERROR "vcvarsall.bat not found: ${vcvarsall}")
    endif()
    execute_process(
      COMMAND cmd /c call ${vcvarsall} ${vcvars_arch} >nul 2>nul && set
      OUTPUT_VARIABLE vcvars_output
      RESULT_VARIABLE vcvars_result
      )
    if(NOT vcvars_result EQUAL 0)
      message(FATAL_ERROR "vcvarsall.bat ${vcvars_arch} failed (${vcvars_result})")
    endif()
    # One element per line ("|" stands for ";" inside the values).
    string(REPLACE ";" "|" vcvars_output "${vcvars_output}")
    string(REPLACE "\n" ";" vcvars_lines "${vcvars_output}")
    foreach(line IN LISTS vcvars_lines)
      string(STRIP "${line}" line)
      string(TOUPPER "${line}" line_upper)
      if(line_upper MATCHES "^PATH=")
        string(SUBSTRING "${line}" 5 -1 vcvars_path)
        # Directories added by vcvarsall.bat.
        set(current_path "$ENV{PATH}")
        string(REPLACE ";" "|" current_path "${current_path}")
        string(REPLACE "|" ";" vcvars_path_list "${vcvars_path}")
        string(REPLACE "|" ";" current_path_list "${current_path}")
        set(added_path "")
        foreach(dir IN LISTS vcvars_path_list)
          if(dir AND NOT dir IN_LIST current_path_list)
            list(APPEND added_path "${dir}")
            list(APPEND nmake_hints "${dir}")
          endif()
        endforeach()
        list(JOIN added_path "|" added_path)
        list(APPEND build_env --modify "PATH=path_list_prepend:${added_path}")
      elseif(line_upper MATCHES "^(INCLUDE|LIB|LIBPATH)=")
        list(APPEND build_env "${line}")
      endif()
    endforeach()
    if(NOT build_env MATCHES "INCLUDE=" OR NOT nmake_hints)
      message(FATAL_ERROR "The environment set by vcvarsall.bat ${vcvars_arch} was not found")
    endif()
  endif()
  find_program(NMAKE_COMMAND nmake HINTS ${nmake_hints} NO_CACHE)
  if(NOT NMAKE_COMMAND)
    message(FATAL_ERROR "nmake not found. Use a Visual Studio generator, or start CMake from a Visual Studio command prompt.")
  endif()
  set(env_command ${CMAKE_COMMAND} -E env ${build_env} --)

  # Build and install libraries, programs and headers, without documentation (the
  # "install" target also generates and installs HTML documentation). The makefile
  # uses the Perl that ran Configure.
  #
  # Python's "_ssl" extension expects "applink.c" in include/openssl, which OpenSSL
  # only installs for targets using OPENSSL_USE_APPLINK (not the case for VC-WIN64-ARM).
  set(install_dir "${CMAKE_BINARY_DIR}/${binary_archive_name_with_config}")
  ExternalProject_Add(${proj}
    URL "${source_archive_${version}_url}"
    URL_HASH "${source_archive_${version}_hash}"
    DOWNLOAD_DIR ${CMAKE_CURRENT_BINARY_DIR}
    SOURCE_DIR ${CMAKE_BINARY_DIR}/${proj}
    BUILD_IN_SOURCE 1
    LIST_SEPARATOR "|"
    CONFIGURE_COMMAND ${env_command} "${PERL_COMMAND}" Configure ${config} ${config_options}
    BUILD_COMMAND ${env_command} "${NMAKE_COMMAND}" build_sw
    INSTALL_COMMAND ${env_command} "${NMAKE_COMMAND}" install_sw install_ssldirs
      COMMAND ${CMAKE_COMMAND} -E copy_if_different <SOURCE_DIR>/ms/applink.c ${install_dir}/include/openssl/applink.c
    )

  ExternalProject_Add_Step(${proj} create-archive
    COMMAND ${CMAKE_COMMAND} -E
      tar czvf ${binary_archive_name_with_config}.tar.gz ${binary_archive_name_with_config}
    DEPENDEES install
    )
  ExternalProject_Add_StepTargets(${proj} create-archive)

  if(UPLOAD_PACKAGES)
    ExternalProject_Add_Step(${proj} upload-archive
      COMMAND ${CMAKE_COMMAND}
        ${package_upload_options}
        -DARCHIVE_DIR:PATH=${CMAKE_BINARY_DIR}
        -DPACKAGE_ARCH:STRING=MSVC${MSVC_VERSION}_${arch_name}
        -DPACKAGE_NAME:STRING=${binary_archive_name_with_config}.tar.gz
        -DPACKAGE_OS:STRING=Windows-${CMAKE_BUILD_TYPE}
        -DPACKAGE_VERSION:STRING=${version}
        -DUPLOAD_PACKAGE_SCRIPT:BOOL=ON -P ${CMAKE_CURRENT_LIST_FILE}
      DEPENDEES create-archive
      EXCLUDE_FROM_MAIN 1
      )
    ExternalProject_Add_StepTargets(${proj} upload-archive)
  endif()

  if(DEFINED MULTICONFIG_DIR)
    ExternalProject_Add_Step(${proj} copy-into-multiconfig-dir
      COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_BINARY_DIR}/${binary_archive_name_with_config}
        ${MULTICONFIG_DIR}/${CMAKE_BUILD_TYPE}
      DEPENDEES install
      )
    ExternalProject_Add_StepTargets(${proj} copy-into-multiconfig-dir)
  endif()

else()

  set(multiconfig_dir ${CMAKE_BINARY_DIR}/${binary_archive_name})
  file(MAKE_DIRECTORY ${multiconfig_dir})

  set(ep_cmake_cache_args
    -DPERL_COMMAND:FILEPATH=${PERL_COMMAND}
    -DSUPERBUILD:BOOL=OFF
    -DUPLOAD_PACKAGES:BOOL=${UPLOAD_PACKAGES}
    ${package_upload_options}
    -DMULTICONFIG_DIR:PATH=${multiconfig_dir}
    )

  ExternalProject_Add(${proj}-Release
    DOWNLOAD_COMMAND ""
    SOURCE_DIR "${CMAKE_SOURCE_DIR}"
    BINARY_DIR "${CMAKE_BINARY_DIR}/${proj}-Release"
    CMAKE_CACHE_ARGS ${ep_cmake_cache_args} -DCMAKE_BUILD_TYPE:STRING=Release
    INSTALL_COMMAND ""
    )

  if(UPLOAD_PACKAGES)
    ExternalProject_Add_Step(${proj}-Release upload-archive
      COMMAND ${CMAKE_COMMAND}
        --build "${CMAKE_BINARY_DIR}/${proj}-Release"
        --config Release
        --target OpenSSL-upload-archive
      DEPENDEES build
      )
    ExternalProject_Add_StepTargets(${proj}-Release upload-archive)
  endif()

  ExternalProject_Add(${proj}-Debug
    DOWNLOAD_COMMAND ""
    SOURCE_DIR "${CMAKE_SOURCE_DIR}"
    BINARY_DIR "${CMAKE_BINARY_DIR}/${proj}-Debug"
    CMAKE_CACHE_ARGS ${ep_cmake_cache_args} -DCMAKE_BUILD_TYPE:STRING=Debug
    INSTALL_COMMAND ""
    )

  if(UPLOAD_PACKAGES)
    ExternalProject_Add_Step(${proj}-Debug upload-archive
      COMMAND ${CMAKE_COMMAND}
        --build "${CMAKE_BINARY_DIR}/${proj}-Debug"
        --config Debug
        --target OpenSSL-upload-archive
      DEPENDEES build
      )
    ExternalProject_Add_StepTargets(${proj}-Debug upload-archive)
  endif()

  ExternalProject_Add(${proj}-MultiConfig
    DOWNLOAD_COMMAND ""
    CONFIGURE_COMMAND ""
    BUILD_COMMAND
      ${CMAKE_COMMAND} -E chdir ${CMAKE_BINARY_DIR}
      ${CMAKE_COMMAND} -E tar czvf ${binary_archive_name}.tar.gz ${binary_archive_name}
    INSTALL_COMMAND ""
    DEPENDS
      ${proj}-Debug
      ${proj}-Release
    STEP_TARGETS build
    )

  if(UPLOAD_PACKAGES)
    ExternalProject_Add_Step(${proj}-MultiConfig upload-archive
      COMMAND ${CMAKE_COMMAND}
        ${package_upload_options}
        -DARCHIVE_DIR:PATH=${CMAKE_BINARY_DIR}
        -DPACKAGE_ARCH:STRING=MSVC${MSVC_VERSION}_${arch_name}
        -DPACKAGE_NAME:STRING=${binary_archive_name}.tar.gz
        -DPACKAGE_OS:STRING=Windows
        -DPACKAGE_VERSION:STRING=${version}
        -DUPLOAD_PACKAGE_SCRIPT:BOOL=ON -P ${CMAKE_CURRENT_LIST_FILE}
      DEPENDEES build
      )
    ExternalProject_Add_StepTargets(${proj}-MultiConfig upload-archive)
  endif()

endif()
