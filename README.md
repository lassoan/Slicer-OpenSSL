
# OpenSSL 3 for Windows (x64 and arm64)

OpenSSL is built from source with [CMakeLists.txt](CMakeLists.txt), as for the earlier releases (OpenSSL 1.x) and as
Slicer does on Linux and macOS. The [Build OpenSSL for Windows](.github/workflows/build-windows.yml) workflow does all
the steps described in the rest of this document for x64 and arm64:

* builds Release and Debug install trees (OpenSSL's `build_sw`/`install_sw` targets: libraries, programs and headers,
  without the HTML documentation) with Strawberry Perl, which it downloads if the runner has none
* tests both install trees with [scripts/test-openssl.cmake](scripts/test-openssl.cmake) (see below)
* when started manually with "publish" checked, uploads the three archives per architecture to the release named after
  the OpenSSL version, lists all archives of the release with their SHA256 and MD5 in the release description, and
  uploads the source archive to the [sources release](https://github.com/Slicer/Slicer-OpenSSL/releases/tag/sources)
  if it is not there yet

A build takes about 25 minutes for x64 and 35 minutes for arm64 on GitHub's runners.

## publish a new version

1. Add the source archive URL and SHA256 of the new version to [CMakeLists.txt](CMakeLists.txt)
   (`source_archive_<version>_url` and `source_archive_<version>_hash`; OpenSSL 3 source archives and their SHA256
   are published in the [OpenSSL releases](https://github.com/openssl/openssl/releases)), update the default version
   in [the workflow](.github/workflows/build-windows.yml), and check that the workflow succeeds in a pull request.
2. After merging, run the workflow manually (Actions tab, "Build OpenSSL for Windows", "Run workflow") with "publish" checked.

Differences from the archives of the earlier releases:

* the architecture in the archive names is `x64`, `arm64` or `x86` (instead of `64` or `32`), for example `...-msvc<MSVC_VERSION>-x64.tar.gz`
* `<MSVC_VERSION>` is the version of the Visual Studio on the runner (for example 1944 for x64 on `windows-2022`)
* DLLs have OpenSSL's standard names: `libcrypto-3-x64.dll` and `libssl-3-x64.dll` for x64,
  `libcrypto-3-arm64.dll` and `libssl-3-arm64.dll` for arm64
* like the earlier releases, assembly code is disabled (`OPENSSL_NO_ASM` option, default `ON`)
* `include/openssl/applink.c` is included for all architectures
* with a Visual Studio generator, no Visual Studio command prompt is needed: while configuring, CMake gets the environment
  (`PATH`, `INCLUDE`, `LIB`, `LIBPATH`) from `vcvarsall.bat` of the Visual Studio instance and architecture it selected, and
  runs Perl and `nmake` with it (CMake 3.25 or later is required)

## test an OpenSSL install tree

[scripts/test-openssl.cmake](scripts/test-openssl.cmake) tests an install tree or an archive containing one: it checks the
architecture of the DLLs (on Windows), then builds the [test project](test/CMakeLists.txt) against it in the Release
and Debug configurations and runs it. The test project finds OpenSSL with `find_package(OpenSSL)`, as Slicer does, and
checks the version, a SHA-256 digest and the creation of a TLS context. It works on all platforms.

```
cmake -DOPENSSL_ROOT_DIR=C:/path/OpenSSL_3_5_10-install-msvc1944-x64/Release -DARCH=x64 -DVERSION=3.5.10 -DWORK_DIR=C:/t/test -P scripts/test-openssl.cmake
cmake -DARCHIVE=C:/path/OpenSSL_3_5_10-install-msvc1944-x64-Release.tar.gz -DARCH=x64 -DWORK_DIR=C:/t/test -P scripts/test-openssl.cmake
cmake -DOPENSSL_ROOT_DIR=/usr/local/openssl -DWORK_DIR=/tmp/test -P scripts/test-openssl.cmake
```

## alternative considered: CPython's OpenSSL builds

Instead of building OpenSSL, the Windows packages could also be made from the OpenSSL builds that CPython uses on
Windows, published by the CPython project in [python/cpython-bin-deps](https://github.com/python/cpython-bin-deps)
(one `openssl-bin-<version>` tag per OpenSSL version, with `amd64` and `arm64` folders). This was tried and works:
repackaging takes less than a minute, the DLLs are signed by the Python Software Foundation, and they passed the test
above for x64 and arm64. Differences: only Release builds are available (they work in Debug builds too, since OpenSSL
has a C interface), and the x64 DLLs are named `libcrypto-3.dll` and `libssl-3.dll` (without `-x64`).

It was not used, for consistency with the other platforms, where Slicer builds OpenSSL from source: the same OpenSSL
version, build options and process are used everywhere, and Slicer does not depend on another project's release
schedule.

# overview

This project has two roles:
* configure, build, archive and automatically upload Release and Debug OpenSSL install trees as [release assets](https://github.com/Slicer/Slicer-OpenSSL/releases)
* organize OpenSSL source archives in a [dedicated release](https://github.com/Slicer/Slicer-OpenSSL/releases/tag/sources)

For any given Visual Studio generator, three archives are generated and uploaded to the corresponding [GitHub release](https://github.com/Slicer/Slicer-OpenSSL/releases):

* `OpenSSL_<OPENSSL_VERSION>-install-msvc<MSVC_VERSION>-<bitness>-Debug.tar.gz`
* `OpenSSL_<OPENSSL_VERSION>-install-msvc<MSVC_VERSION>-<bitness>-Release.tar.gz`
* `OpenSSL_<OPENSSL_VERSION>-install-msvc<MSVC_VERSION>-<bitness>.tar.gz`

where

* `<OPENSSL_VERSION>` is of the form `<major>_<minor>_<patch><letter>`
* `<MSVC_VERSION>` is a [four digit number](https://cmake.org/cmake/help/latest/variable/MSVC_VERSION.html) identifying visual studio
* `<bitness>` is either `32` or `64`

For example:

* `OpenSSL_1_0_2n-install-msvc1900-64-Debug.tar.gz`
* `OpenSSL_1_0_2n-install-msvc1900-64-Release.tar.gz`
* `OpenSSL_1_0_2n-install-msvc1900-64.tar.gz`


# prerequisites

* install [Visual Studio](https://www.visualstudio.com/), [CMake](https://cmake.org/), [StawberryPerl](http://strawberryperl.com/) and [github-release](https://github.com/j0057/github-release#readme).

# guides

## upload a new source archives

1. Download official OpenSSL archive from https://www.openssl.org/source/
2. Upload archive in the [source release](https://github.com/Slicer/Slicer-OpenSSL/releases/tag/sources)
3. Update release description

## add support for building a new version of OpenSSL

1. Attempt to configure and build OpenSSL disabling upload (see instructions below)
2. Two possible scenarios:
  - If it succeeds, publish a new tag associated with the current master branch
  - If it fails, update the [CMakeLists.txt](CMakeLists.txt) and try again

## build and upload install tree archives for a specific Visual Studio version

Archives for OpenSSL version associated with the CMake variable `OPENSSL_VERSION` are built. Inspect the
[CMakeLists.txt](CMakeLists.txt) to find out which version is built by default.

1. Git clone this repository (or download `CMakeLists.txt`) into a folder such as `C:\path\Slicer-OpenSSL`
2. Create a build folder such as `C:\path\Slicer-OpenSSL-build`
3. Open Visual Studio terminal for the desired version and architecture (not needed with a Visual Studio generator)
4. Configure specifying matching Visual Studio generator and architecture as well as `PERL_COMMAND`, `GITHUB_RELEASE_EXECUTABLE` and `GITHUB_TOKEN` options:
    ```
    set PERL_COMMAND=C:\StrawberryPerl-x64\perl\bin\perl.exe
    set GITHUB_RELEASE_EXECUTABLE=D:\Support\github-release-venv\Scripts\githubrelease.exe
    set GITHUB_TOKEN=xyz

    cd C:\path\Slicer-OpenSSL-build
    cmake.exe ^
      -DPERL_COMMAND=%PERL_COMMAND% ^
      -DGITHUB_RELEASE_EXECUTABLE=%GITHUB_RELEASE_EXECUTABLE% ^
      -DGITHUB_TOKEN=%GITHUB_TOKEN% ^
      -G "Visual Studio 16 2019" ^
      -A x64 ^
      -DUPLOAD_PACKAGES=ON ^
    ../Slicer-OpenSSL
    ```
5. Build
    Since `UPLOAD_PACKAGES` is `ON`, install tree archives are automatically uploaded as
    assets associated with the release named after the selected `OPENSSL_VERSION`.
    ```
    cmake.exe --build .
    ```
6. Once archives are uploaded, update the release description (see below)

## update release description

The following snippet was designed for updating the description of releases organizing
install tree archives and it should be executed in bash.

It also expects `githubrelease` command line tool to be in the `PATH`.


```bash
version=1.1.1g

cd /tmp

#
# download assets
#
githubrelease asset Slicer/Slicer-OpenSSL download ${version}

#
# compute SHA256 and generate release description
#
description_file=/tmp/Slicer-OpenSSL-${version}-release-description.txt
download_url_base=https://github.com/Slicer/Slicer-OpenSSL/releases/download/${version}
IFS=$'\n'
for line in $(sha256sum OpenSSL_${version//./_}*); do
  sha256=$(echo ${line} | cut -f1 -d" ");
  file=$(echo ${line} | cut -f3 -d" ");
  md5sum=$(md5sum ${file} | cut -f1 -d" ")
  file=${file##*/}
  echo -e "* [${file}]($download_url_base/${file})\n  * SHA256: \`${sha256}\`\n  * MD5: \`${md5sum}\`";
done > ${description_file}

cat ${description_file}

#
# Update release description
#
githubrelease release Slicer/Slicer-OpenSSL edit ${version} --body "$(cat ${description_file})"
```

# license

This project is covered by the OSI-approved BSD 3-clause License.

OpenSSL is distributed under the [OpenSSL License][openssl-license]. For more information about OpenSSL, visit https://www.openssl.org/

[openssl-license]: https://www.openssl.org/source/license.html
