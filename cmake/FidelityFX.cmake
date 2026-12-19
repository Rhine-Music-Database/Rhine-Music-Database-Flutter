# AMD FidelityFX integration (build system only).
#
# The vendored FidelityFX SDK 1.1.4 ships a Windows/MSVC-only CMake build (sdk/CMakeLists.txt requires
# CMAKE_GENERATOR_PLATFORM=x64 and a shader compiler to pre-compile shaders), so it cannot be added as-is on
# Linux. This module wires the parts we need into the Rhine build:
#
# * FSR3 host components: ffx_fsr3upscaler, ffx_frameinterpolation, ffx_opticalflow plus the shared host
#   sources they depend on.
# * Vulkan backend (sdk/src/backends/vk) with its FSR3/FI/OF shader permutations. The shaders are compiled
#   from the SDK's GLSL sources at build time: FfxShaderCompiler.cmake builds ffx_shader_compiler from source,
#   and Glslang.cmake builds the glslangValidator it drives. No prebuilt binary from
#   FidelityFX-SDK/sdk/tools/**/libs/ is used on any platform.
#
# Nothing under FidelityFX-SDK/ or FidelityFX-FSR/ is modified. GCC/Clang need a few compatibility shims that
# are supplied from the build tree instead: * FFX_GCC removes __declspec(dllexport) from FFX_API
# (ffx_types.h). * cmake/ffx_linux_compat.h is force-included and provides _countof, wcscpy_s,
# <cstddef>/<cwchar>/<cmath> and a wstring_convert replacement. * two SDK sources use the MSVC-only `L#token`
# wide-string trick; a copy with `L"" #token` is generated under the build tree and compiled instead.
#
# Targets exposed for the eventual FSR3 runtime wiring: FidelityFX::SDK               aggregate (components +
# available backends) FidelityFX::fsr3upscaler      FSR3 upscaler host API FidelityFX::frameinterpolation
# frame interpolation host API FidelityFX::opticalflow       optical flow host API FidelityFX::backend_vk
# Vulkan backend (when Vulkan is available) FidelityFX::fsr1_reference    FSR1 EASU/RCAS shader sources
# (reference only)

include_guard(GLOBAL)

# Shader permutations are produced at build time by these two helpers: Glslang.cmake          builds
# glslangValidator from third_party/glslang FfxShaderCompiler.cmake builds ffx_shader_compiler from the SDK
# sources and drives it
include("${CMAKE_CURRENT_LIST_DIR}/Glslang.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/FfxShaderCompiler.cmake")

set(RHINE_FFX_SDK_DIR "${CMAKE_CURRENT_SOURCE_DIR}/FidelityFX-SDK")
set(RHINE_FFX_FSR_DIR "${CMAKE_CURRENT_SOURCE_DIR}/FidelityFX-FSR")
set(RHINE_FFX_COMPAT_HEADER "${CMAKE_CURRENT_LIST_DIR}/ffx_linux_compat.h")

# Pinned submodule revisions, mirrored in .gitmodules.
set(RHINE_FFX_SDK_PIN "c6efa6bf7f2027b3ec94f28578bb5965eabb9e55")
set(RHINE_FFX_FSR_PIN "a21ffb8f6c13233ba336352bdff293894c706575")


if(NOT RHINE_ENABLE_FIDELITYFX)
    message(STATUS "FidelityFX: disabled by RHINE_ENABLE_FIDELITYFX=OFF")
    return()
endif()

if(NOT EXISTS "${RHINE_FFX_SDK_DIR}/sdk/include/FidelityFX/host/ffx_interface.h")
    message(STATUS "FidelityFX: FidelityFX-SDK/ is not checked out; skipping SDK targets")
    return()
endif()

find_package(Git QUIET)

# Report the checked-out revision and warn when it drifts from the pin recorded in .gitmodules (the gitlink
# itself cannot be staged from the build system).
function(_rhine_ffx_check_pin repository label expected)
    if(NOT GIT_FOUND OR NOT EXISTS "${repository}/.git")
        return()
    endif()
    execute_process(
        COMMAND "${GIT_EXECUTABLE}" -C "${repository}" rev-parse HEAD
        OUTPUT_VARIABLE actual
        OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET
        RESULT_VARIABLE result)
    if(NOT result EQUAL 0)
        return()
    endif()
    if(NOT actual STREQUAL expected)
        message(
            WARNING
                "FidelityFX: ${label} is checked out at ${actual}, expected pin ${expected} (see .gitmodules)"
        )
    else()
        message(STATUS "FidelityFX: ${label} @ ${actual}")
    endif()
endfunction()

_rhine_ffx_check_pin("${RHINE_FFX_SDK_DIR}" "FidelityFX-SDK" "${RHINE_FFX_SDK_PIN}")
if(EXISTS "${RHINE_FFX_FSR_DIR}/license.txt")
    _rhine_ffx_check_pin("${RHINE_FFX_FSR_DIR}" "FidelityFX-FSR" "${RHINE_FFX_FSR_PIN}")
endif()

# ---------------------------------------------------------------------------
# 入库置换头清单校验。
#
# generated/ffx_shaders/vk 里的 364 个头文件只有对应某个 SDK 提交才有意义，
# 仓库里随源码保存（见 _rhine_ffx_generate_vk_shaders 的说明）。这里按
# SHA256SUMS 逐项核对，避免 SDK pin 变了却静默沿用旧副本。
#
# 三种情况：
#   * 清单缺失：没跑过生成器，跳过。
#   * pin 与清单一致、文件也一致：静默通过。
#   * pin 或内容不一致：给出 WARNING（不 FATAL，方便临时实验），并提示刷新命令。
# ---------------------------------------------------------------------------
function(_rhine_ffx_check_shader_manifest shader_dir expected_pin)
    set(manifest "${shader_dir}/SHA256SUMS")
    if(NOT EXISTS "${manifest}")
        message(STATUS "FidelityFX: shader manifest missing at ${manifest}; skipping verification")
        return()
    endif()

    file(STRINGS "${manifest}" _lines)
    set(_manifest_pin "")
    set(_entries 0)
    set(_mismatched "")
    set(_missing "")
    foreach(_line IN LISTS _lines)
        if(_line MATCHES "^# FidelityFX-SDK pin ([0-9a-f]+)$")
            set(_manifest_pin "${CMAKE_MATCH_1}")
        elseif(_line MATCHES "^([0-9a-f]+)  (generated/ffx_shaders/vk/.+)$")
            set(_expected_hash "${CMAKE_MATCH_1}")
            set(_relpath "${CMAKE_MATCH_2}")
            math(EXPR _entries "${_entries} + 1")
            get_filename_component(_name "${_relpath}" NAME)
            set(_file "${shader_dir}/${_name}")
            if(NOT EXISTS "${_file}")
                list(APPEND _missing "${_name}")
                continue()
            endif()
            file(SHA256 "${_file}" _actual_hash)
            if(NOT _actual_hash STREQUAL _expected_hash)
                list(APPEND _mismatched "${_name}")
            endif()
        endif()
    endforeach()

    if(NOT _manifest_pin STREQUAL expected_pin)
        message(
            WARNING
                "FidelityFX: shader manifest was generated for SDK pin ${_manifest_pin}, "
                "but this build expects ${expected_pin}. Rebuild the shaders and refresh "
                "the manifest with node scripts/update-ffx-shader-manifest.cjs")
    endif()
    if(_missing)
        list(LENGTH _missing _missing_count)
        message(
            WARNING
                "FidelityFX: ${_missing_count} generated shader header(s) listed in SHA256SUMS "
                "are missing; rebuild ffx_backend_vk and refresh the manifest")
    endif()
    if(_mismatched)
        list(LENGTH _mismatched _mismatched_count)
        message(
            WARNING
                "FidelityFX: ${_mismatched_count} generated shader header(s) differ from SHA256SUMS "
                "(expected after a shader edit or a different compiler); refresh with "
                "node scripts/update-ffx-shader-manifest.cjs")
    endif()
    if(NOT _missing AND NOT _mismatched AND _manifest_pin STREQUAL expected_pin)
        message(STATUS "FidelityFX: shader manifest verified (${_entries} headers)")
    endif()
endfunction()

_rhine_ffx_check_shader_manifest(
    "${CMAKE_SOURCE_DIR}/generated/ffx_shaders/vk"
    "${RHINE_FFX_SDK_PIN}")

# ---------------------------------------------------------------------------
# Build-tree compatibility copies for MSVC-only source constructs.
# ---------------------------------------------------------------------------

set(RHINE_FFX_COMPAT_DIR "${CMAKE_CURRENT_BINARY_DIR}/fidelityfx-compat")

function(_rhine_ffx_compat_copy source_rel output_path)
    set(source "${RHINE_FFX_SDK_DIR}/${source_rel}")
    file(READ "${source}" contents)
    # MSVC accepts `L#token` (wide literal from stringification); GCC/Clang do not, but `L"" #token` is
    # portable and produces the same wide literal.
    string(REGEX REPLACE "L#([A-Za-z_][A-Za-z0-9_]*)" "L\"\" #\\1" contents "${contents}")
    if(contents MATCHES "L#[A-Za-z_]")
        message(FATAL_ERROR "FidelityFX: could not rewrite MSVC-only L#token in ${source}")
    endif()
    # libstdc++ 16 removed std::wstring_convert; the shim provides an equivalent UTF-8 <-> wchar_t converter
    # with the same call syntax. The SDK spells the template two ways, so both are rewritten.
    string(REPLACE "std::wstring_convert<std::codecvt_utf8_utf16<wchar_t>> converter;"
                   "RhineFfxWideConverter converter;" contents "${contents}")
    string(REPLACE "std::wstring_convert<std::codecvt_utf8<wchar_t>, wchar_t> converter;"
                   "RhineFfxWideConverter converter;" contents "${contents}")
    if(contents MATCHES "std::wstring_convert")
        message(FATAL_ERROR "FidelityFX: unhandled std::wstring_convert spelling in ${source}")
    endif()
    # ffx_vk.cpp：BackendContext_VK::EffectContext 带 alignas(32)，但 scratch 里排在它 前面的几个数组只按 4 字节对齐，GCC/Clang
    # 会为它的赋值生成 movaps 对齐写，一旦落在 非 16 字节边界就直接 SIGSEGV（MSVC 生成非对齐写，所以上游没暴露这个问题）。 这里在映射 context 数组之前补一次 32
    # 字节对齐，并在尺寸函数里留出同样的余量。
    if(source_rel MATCHES "backends/vk/ffx_vk\\.cpp")
        string(REPLACE "pipelineArraySize + resourceArraySize + contextArraySize,"
                       "pipelineArraySize + resourceArraySize + contextArraySize + 32," contents
                       "${contents}")
        string(
            REPLACE
                "        // Map context array\n        backendContext->pEffectContexts = (BackendContext_VK::EffectContext*)pMem;"
                "        // Map context array: EffectContext is alignas(32), so align before mapping.\n        pMem = (uint8_t*)FFX_ALIGN_UP((uintptr_t)pMem, 32);\n        backendContext->pEffectContexts = (BackendContext_VK::EffectContext*)pMem;"
                contents
                "${contents}")
        if(NOT contents MATCHES "FFX_ALIGN_UP\\(\\(uintptr_t\\)pMem, 32\\)")
            message(FATAL_ERROR "FidelityFX: ffx_vk.cpp EffectContext alignment patch did not apply")
        endif()
        # RHINE：给 FFX 的计算管线挂进程级 VkPipelineCache。上游 SDK 全程没有管线缓存， 而 FSR3 上下文在 resize 时会被整体重建、每个 pass
        # 重新编译；核显上这批编译正好 落在用户拖窗口的那一刻。代码块放在 cmake/ffx_vk_pipeline_cache.inc，这里注入到 CreatePipelineVK 的入口处，并把建管线时的
        # pipelineCache 参数从 nullptr 换过去。
        file(READ "${CMAKE_CURRENT_LIST_DIR}/ffx_vk_pipeline_cache.inc" rhine_pipeline_cache_block)
        string(FIND "${contents}" "    // start by fetching the shader blob" rhine_cache_anchor)
        if(rhine_cache_anchor EQUAL -1)
            message(FATAL_ERROR "FidelityFX: ffx_vk.cpp pipeline-cache anchor not found")
        endif()
        string(REPLACE "    // start by fetching the shader blob"
                       "${rhine_pipeline_cache_block}    // start by fetching the shader blob" contents
                       "${contents}")
        file(READ "${CMAKE_CURRENT_LIST_DIR}/ffx_vk_pipeline_cache_create.inc" rhine_pipeline_create_block)
        string(
            REPLACE
                "    if (backendContext->vkFunctionTable.vkCreateComputePipelines(backendContext->device, nullptr, 1, &pipelineCreateInfo, nullptr, &computePipeline) != VK_SUCCESS) {"
                "${rhine_pipeline_create_block}"
                contents
                "${contents}")
        string(REPLACE "#include <vulkan/vulkan.h>"
                       "#include <vulkan/vulkan.h>\n#include <cstdio>\n#include <cstdlib>\n#include <ctime>"
                       contents "${contents}")
        if(NOT contents MATCHES "rhinePipelineResult != VK_SUCCESS")
            message(FATAL_ERROR "FidelityFX: ffx_vk.cpp pipeline-cache patch did not apply")
        endif()
    endif()
    if(EXISTS "${output_path}")
        file(READ "${output_path}" previous)
        if(previous STREQUAL contents)
            return()
        endif()
    endif()
    file(WRITE "${output_path}" "${contents}")
endfunction()

# ---------------------------------------------------------------------------
# Context size override for 4-byte wchar_t platforms.
#
# The opaque effect contexts are fixed-size arrays sized by FFX_SDK_DEFAULT_CONTEXT_SIZE (512 KiB as 131072
# uint32). That number is calibrated for Windows, where wchar_t is two bytes. On Linux wchar_t is four bytes,
# and FfxResourceBinding embeds a wchar_t[FFX_RESOURCE_NAME_SIZE] name, so it grows from 140 to 268 bytes.
# With twelve FfxPipelineState members the FSR3 upscaler's private context reaches 837848 bytes and the SDK's
# own static_assert in ffx_fsr3upscaler.cpp fails.
#
# Measured requirements on Linux x86-64 (uint32 slots): FSR3 upscaler 209462, frame interpolation 192018,
# optical flow 122210. 262144 slots (1 MiB) leaves headroom.
#
# The constant is a plain #define in a public header, so it cannot be overridden from the command line.
# Instead a build-tree copy of ffx_types.h with the one literal changed is placed ahead of sdk/include. The
# copy is generated from the vendored header, so it cannot drift when the SDK revision changes.
# ---------------------------------------------------------------------------

set(RHINE_FFX_OVERRIDE_INCLUDE "${RHINE_FFX_COMPAT_DIR}/include")

function(_rhine_ffx_override_context_size)
    if(MSVC)
        # 2-byte wchar_t: the SDK's own default is correct, nothing to override.
        return()
    endif()

    set(source "${RHINE_FFX_SDK_DIR}/sdk/include/FidelityFX/host/ffx_types.h")
    set(destination "${RHINE_FFX_OVERRIDE_INCLUDE}/FidelityFX/host/ffx_types.h")
    set(original "#define FFX_SDK_DEFAULT_CONTEXT_SIZE (1024 * 128)")
    set(replacement "#define FFX_SDK_DEFAULT_CONTEXT_SIZE (1024 * 256)")

    file(READ "${source}" contents)
    string(FIND "${contents}" "${original}" position)
    if(position EQUAL -1)
        message(
            FATAL_ERROR
                "FidelityFX: '${original}' is gone from ${source}; re-check the 4-byte wchar_t context size override"
        )
    endif()
    string(REPLACE "${original}" "${replacement}" contents "${contents}")

    if(EXISTS "${destination}")
        file(READ "${destination}" previous)
        if(previous STREQUAL contents)
            return()
        endif()
    endif()
    file(WRITE "${destination}" "${contents}")
endfunction()

_rhine_ffx_override_context_size()

# The frame-interpolation swapchain includes <Windows.h> unconditionally. Install the POSIX shim as Windows.h
# in the same override directory so those sources compile without touching the vendored tree.
if(NOT MSVC)
    configure_file("${CMAKE_CURRENT_LIST_DIR}/ffx_windows_shim.h" "${RHINE_FFX_OVERRIDE_INCLUDE}/Windows.h"
                   COPYONLY)
    configure_file("${CMAKE_CURRENT_LIST_DIR}/ffx_synchapi_shim.h" "${RHINE_FFX_OVERRIDE_INCLUDE}/synchapi.h"
                   COPYONLY)
endif()

# ---------------------------------------------------------------------------
# Common target configuration for SDK translation units.
# ---------------------------------------------------------------------------

function(_rhine_ffx_configure_target target)
    set_target_properties(
        ${target}
        PROPERTIES CXX_STANDARD 20
                   CXX_STANDARD_REQUIRED ON
                   CXX_EXTENSIONS OFF
                   AUTOMOC OFF
                   AUTOUIC OFF
                   AUTORCC OFF)
    # The override copy has to come first so every translation unit, ours included, sees the same context
    # layout.
    target_include_directories(${target} BEFORE PUBLIC "${RHINE_FFX_OVERRIDE_INCLUDE}")
    target_include_directories(${target} PUBLIC "${RHINE_FFX_SDK_DIR}/sdk/include")
    if(MSVC)
        target_compile_options(${target} PRIVATE /W3)
        target_compile_definitions(${target} PUBLIC UNICODE _UNICODE NOMINMAX)
    else()
        # FFX_API is __declspec(dllexport) unless FFX_GCC is defined.
        target_compile_definitions(${target} PUBLIC FFX_GCC)
        target_compile_options(${target} PRIVATE -include "${RHINE_FFX_COMPAT_HEADER}"
                                                 -Wno-deprecated-declarations)
        if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
            target_compile_options(${target} PRIVATE -Wno-write-strings)
        elseif(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
            target_compile_options(${target} PRIVATE -Wno-writable-strings)
        endif()
    endif()
endfunction()

# ---------------------------------------------------------------------------
# Shared host sources and FSR3 components.
# ---------------------------------------------------------------------------

add_library(
    ffx_shared STATIC
    "${RHINE_FFX_SDK_DIR}/sdk/src/shared/ffx_assert.cpp"
    "${RHINE_FFX_SDK_DIR}/sdk/src/shared/ffx_breadcrumbs_list.cpp"
    "${RHINE_FFX_SDK_DIR}/sdk/src/shared/ffx_message.cpp"
    "${RHINE_FFX_SDK_DIR}/sdk/src/shared/ffx_object_management.cpp")
_rhine_ffx_configure_target(ffx_shared)
target_include_directories(ffx_shared PRIVATE "${RHINE_FFX_SDK_DIR}/sdk/src/shared")
add_library(FidelityFX::shared ALIAS ffx_shared)

set(_rhine_ffx_component_includes "${RHINE_FFX_SDK_DIR}/sdk/src/shared"
                                  "${RHINE_FFX_SDK_DIR}/sdk/src/components")

add_library(
    ffx_fsr3upscaler STATIC "${RHINE_FFX_SDK_DIR}/sdk/src/components/fsr3upscaler/ffx_fsr3upscaler.cpp"
                            "${RHINE_FFX_SDK_DIR}/sdk/src/components/fsr3upscaler/ffx_fsr3upscaler_private.h")
_rhine_ffx_configure_target(ffx_fsr3upscaler)
target_include_directories(ffx_fsr3upscaler PRIVATE ${_rhine_ffx_component_includes})
target_link_libraries(ffx_fsr3upscaler PUBLIC ffx_shared)
add_library(FidelityFX::fsr3upscaler ALIAS ffx_fsr3upscaler)

add_library(
    ffx_frameinterpolation STATIC
    "${RHINE_FFX_SDK_DIR}/sdk/src/components/frameinterpolation/ffx_frameinterpolation.cpp"
    "${RHINE_FFX_SDK_DIR}/sdk/src/components/frameinterpolation/ffx_frameinterpolation_private.h")
_rhine_ffx_configure_target(ffx_frameinterpolation)
target_include_directories(ffx_frameinterpolation PRIVATE ${_rhine_ffx_component_includes})
target_link_libraries(ffx_frameinterpolation PUBLIC ffx_shared)
add_library(FidelityFX::frameinterpolation ALIAS ffx_frameinterpolation)

if(MSVC)
    set(_rhine_ffx_opticalflow_source
        "${RHINE_FFX_SDK_DIR}/sdk/src/components/opticalflow/ffx_opticalflow.cpp")
else()
    file(MAKE_DIRECTORY "${RHINE_FFX_COMPAT_DIR}")
    _rhine_ffx_compat_copy("sdk/src/components/opticalflow/ffx_opticalflow.cpp"
                           "${RHINE_FFX_COMPAT_DIR}/ffx_opticalflow.cpp")
    set(_rhine_ffx_opticalflow_source "${RHINE_FFX_COMPAT_DIR}/ffx_opticalflow.cpp")
endif()

add_library(
    ffx_opticalflow STATIC "${_rhine_ffx_opticalflow_source}"
                           "${RHINE_FFX_SDK_DIR}/sdk/src/components/opticalflow/ffx_opticalflow_private.h")
_rhine_ffx_configure_target(ffx_opticalflow)
target_include_directories(ffx_opticalflow PRIVATE ${_rhine_ffx_component_includes}
                                                   "${RHINE_FFX_SDK_DIR}/sdk/src/components/opticalflow")
target_link_libraries(ffx_opticalflow PUBLIC ffx_shared)
add_library(FidelityFX::opticalflow ALIAS ffx_opticalflow)

# ---------------------------------------------------------------------------
# Vulkan shader permutations.
#
# Mirrors the SDK's own sdk/src/backends/vk/CMakeShaders*.txt scripts: same compiler arguments, same
# permutation matrices, same output layout. The generated headers are flat in one directory because the SDK's
# blob accessors include them by bare name
# (`#include <ffx_fsr3upscaler_rcas_pass_permutations.h>`).
# ---------------------------------------------------------------------------

function(_rhine_ffx_generate_vk_shaders target sdk_dir sc_executable glslang_executable)
    set(gpu "${sdk_dir}/sdk/include/FidelityFX/gpu")
    set(shader_root "${sdk_dir}/sdk/src/backends/vk/shaders")
    # 置换头有 364 个文件、约 25MB，而重新生成要跑上千次 glslang（首次全量约 40 分钟）。 因此默认落在源码树里未被 .gitignore 排除的 generated/ 下，而不是
    # output/ 里—— 后者整目录被忽略，产物既无法复用也无法跨机拷贝。需要时可用 -DRHINE_FFX_SHADER_OUTPUT_DIR=<dir> 覆盖。
    # 入库副本由 SHA256SUMS 记录并在配置期核对（见 _rhine_ffx_check_shader_manifest）；
    # 写入顺序由 FfxShaderNormalize.cmake 规范化为按 hashDigest 排序，避免构建抖动。
    set(RHINE_FFX_SHADER_OUTPUT_DIR
        "${CMAKE_SOURCE_DIR}/generated/ffx_shaders/vk"
        CACHE PATH "FidelityFX Vulkan 置换头的输出目录（默认在源码树内，便于复用）")
    set(output "${RHINE_FFX_SHADER_OUTPUT_DIR}")
    file(MAKE_DIRECTORY "${output}")

    # Tool selection plus a modest per-invocation thread count: CMake already runs several shaders
    # concurrently, and each invocation internally compiles 2^N permutations through glslangValidator.
    set(tool_args "-glslangexe=${glslang_executable}" -num-threads=4)

    # Vulkan flavour of the compiler arguments, identical across the three effects.
    set(api_base_args
        -compiler=glslang
        -e
        CS
        --target-env
        vulkan1.2
        -S
        comp
        -Os
        -DFFX_GLSL=1)

    # Shared "half precision sampler" choices; only reprojection runs at half precision.
    set(sampler_args
        -DFFX_FSR3UPSCALER_OPTION_UPSAMPLE_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FSR3UPSCALER_OPTION_ACCUMULATE_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FSR3UPSCALER_OPTION_REPROJECT_SAMPLERS_USE_DATA_HALF=1
        -DFFX_FSR3UPSCALER_OPTION_POSTPROCESSLOCKSTATUS_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FSR3UPSCALER_OPTION_UPSAMPLE_USE_LANCZOS_TYPE=2)
    set(fi_sampler_args
        -DFFX_FRAMEINTERPOLATION_OPTION_UPSAMPLE_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FRAMEINTERPOLATION_OPTION_ACCUMULATE_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FRAMEINTERPOLATION_OPTION_REPROJECT_SAMPLERS_USE_DATA_HALF=1
        -DFFX_FRAMEINTERPOLATION_OPTION_POSTPROCESSLOCKSTATUS_SAMPLERS_USE_DATA_HALF=0
        -DFFX_FRAMEINTERPOLATION_OPTION_UPSAMPLE_USE_LANCZOS_TYPE=2)

    set(deps ffx_sc glslang-standalone)
    set(all_outputs "")

    # --- FSR3 upscaler: 10 passes, 6 binary options -> 64 permutations per variant.
    file(GLOB fsr3_shaders "${shader_root}/fsr3upscaler/*.glsl")
    set(fsr3_perm_args
        "-DFFX_FSR3UPSCALER_OPTION_REPROJECT_USE_LANCZOS_TYPE={0,1}"
        "-DFFX_FSR3UPSCALER_OPTION_HDR_COLOR_INPUT={0,1}"
        "-DFFX_FSR3UPSCALER_OPTION_LOW_RESOLUTION_MOTION_VECTORS={0,1}"
        "-DFFX_FSR3UPSCALER_OPTION_JITTERED_MOTION_VECTORS={0,1}"
        "-DFFX_FSR3UPSCALER_OPTION_INVERTED_DEPTH={0,1}"
        "-DFFX_FSR3UPSCALER_OPTION_APPLY_SHARPENING={0,1}")
    rhine_ffx_compile_shaders(
        "${sc_executable}"
        "${tool_args}"
        "-reflection;-deps=gcc;-DFFX_GPU=1;${sampler_args}"
        "${api_base_args}"
        "${fsr3_perm_args}"
        "${gpu};${gpu}/fsr3upscaler"
        "${fsr3_shaders}"
        "${output}"
        fsr3_outputs
        ${deps})
    list(APPEND all_outputs ${fsr3_outputs})

    # --- Frame interpolation: 11 passes, 3 binary options -> 8 permutations per variant.
    file(GLOB fi_shaders "${shader_root}/frameinterpolation/*.glsl")
    set(fi_perm_args
        "-DFFX_FRAMEINTERPOLATION_OPTION_LOW_RES_MOTION_VECTORS={0,1}"
        "-DFFX_FRAMEINTERPOLATION_OPTION_JITTER_MOTION_VECTORS={0,1}"
        "-DFFX_FRAMEINTERPOLATION_OPTION_INVERTED_DEPTH={0,1}")
    rhine_ffx_compile_shaders(
        "${sc_executable}"
        "${tool_args}"
        "-reflection;-deps=gcc;-DFFX_GPU=1;${fi_sampler_args}"
        "${api_base_args}"
        "${fi_perm_args}"
        "${gpu};${gpu}/frameinterpolation"
        "${fi_shaders}"
        "${output}"
        fi_outputs
        ${deps})
    list(APPEND all_outputs ${fi_outputs})

    # --- Optical flow: 7 passes, 1 binary option -> 2 permutations per variant.
    file(GLOB of_shaders "${shader_root}/opticalflow/*.glsl")
    set(of_perm_args "-DFFX_OPTICALFLOW_OPTION_HDR_COLOR_INPUT={0,1}")
    rhine_ffx_compile_shaders(
        "${sc_executable}"
        "${tool_args}"
        "-reflection;-deps=gcc;-DFFX_GPU=1"
        "${api_base_args}"
        "${of_perm_args}"
        "${gpu};${gpu}/opticalflow"
        "${of_shaders}"
        "${output}"
        of_outputs
        ${deps})
    list(APPEND all_outputs ${of_outputs})

    list(LENGTH all_outputs _rhine_ffx_shader_count)
    message(STATUS "FidelityFX: generating ${_rhine_ffx_shader_count} Vulkan shader permutation headers")

    target_sources(${target} PRIVATE ${all_outputs})
    target_include_directories(${target} PRIVATE "${output}")
    set(RHINE_FFX_SHADER_OUTPUT_DIR
        "${output}"
        PARENT_SCOPE)
endfunction()

# ---------------------------------------------------------------------------
# Vulkan backend. Its FSR3 / frame-interpolation / optical-flow shaders are compiled from the SDK's GLSL
# sources at build time, so the permutation headers always match the vendored SDK revision and no prebuilt
# shader binary is consumed.
# ---------------------------------------------------------------------------

set(RHINE_FFX_VK_AVAILABLE FALSE)
set(RHINE_FFX_SHADER_BLOBS_AVAILABLE FALSE)

find_package(Vulkan QUIET)
if(Vulkan_FOUND OR VULKAN_FOUND)
    if(MSVC)
        set(_rhine_ffx_vk_source "${RHINE_FFX_SDK_DIR}/sdk/src/backends/vk/ffx_vk.cpp")
    else()
        file(MAKE_DIRECTORY "${RHINE_FFX_COMPAT_DIR}")
        _rhine_ffx_compat_copy("sdk/src/backends/vk/ffx_vk.cpp" "${RHINE_FFX_COMPAT_DIR}/ffx_vk.cpp")
        set(_rhine_ffx_vk_source "${RHINE_FFX_COMPAT_DIR}/ffx_vk.cpp")
    endif()

    set(_rhine_ffx_blob_dir "${RHINE_FFX_SDK_DIR}/sdk/src/backends/shared/blob_accessors")

    add_library(
        ffx_backend_vk STATIC
        "${_rhine_ffx_vk_source}"
        "${RHINE_FFX_SDK_DIR}/sdk/src/backends/shared/ffx_shader_blobs.cpp"
        "${RHINE_FFX_SDK_DIR}/sdk/src/backends/shared/ffx_shader_blobs.h"
        "${_rhine_ffx_blob_dir}/ffx_fsr3upscaler_shaderblobs.cpp"
        "${_rhine_ffx_blob_dir}/ffx_frameinterpolation_shaderblobs.cpp"
        "${_rhine_ffx_blob_dir}/ffx_opticalflow_shaderblobs.cpp"
        "${RHINE_FFX_SDK_DIR}/sdk/include/FidelityFX/host/backends/vk/ffx_vk.h")

    # ffx_vk.cpp always installs a frame-generation callback, so the symbol must exist. The stand-in reports
    # the feature as unavailable instead of breaking the link.
    #
    # 这里对 Windows 也用替身，而不是编 SDK 真正的交换链（见 ffx_fg_unsupported.cpp）。 原因不是"Windows 编不过"，而是两条独立的硬约束： * 呈现权在 Qt
    # 手里。交换链由 QRhi 创建和 present，SDK 的交换链要求调用方把 交换链交出来、由它接管 present（ffxReplaceSwapchainForFrameinterpolationVK 会
    # vkDestroySwapchainKHR 调用方传入的交换链），这在 QQuickWindow 下拿不到。 本项目的呈现层是自己写的 VulkanPresenter，见
    # docs/fg-integration-plan.md。 * 符号冲突。DX12 与 VK 两套交换链各自定义了同名非 static 符号 （interpolationThread /
    # ffxWaitForPresents / ffxFrameInterpolationUiComposition / s_debugPacingFrameIndex）。上游从不把
    # 两个后端链进同一个二进制，所以没暴露过；Rhine 同时支持两个后端，一旦两者 都参与链接就是 LNK2005 重复定义。只用替身可以彻底避开这一类冲突。 真需要 FG 呈现时补的是
    # VulkanPresenter 那条路径，不是把 SDK 交换链编回来。
    target_sources(ffx_backend_vk PRIVATE "${CMAKE_CURRENT_LIST_DIR}/ffx_fg_unsupported.cpp")
    _rhine_ffx_configure_target(ffx_backend_vk)
    # ffx_shader_blobs.cpp 用这些宏决定为哪些 effect 生成 wave64 查询分支。 缺任何一个，ffxGetEffectIsWave64 会落到 default 直接返回
    # FFX_ERROR_BACKEND_API_ERROR， 表现为 ffxFsr3UpscalerContextCreate 失败（实测返回码 -2147483635）。
    target_compile_definitions(ffx_backend_vk PRIVATE FFX_FSR3UPSCALER FFX_FI FFX_OF)
    # The blob accessors reach into each effect's private header through a "<effect>/..." path, so
    # sdk/src/components has to be an include root.
    target_include_directories(
        ffx_backend_vk
        PRIVATE "${RHINE_FFX_SDK_DIR}/sdk/src/backends/shared" "${RHINE_FFX_SDK_DIR}/sdk/src/components"
                "${RHINE_FFX_SDK_DIR}/sdk/src/shared")
    target_link_libraries(ffx_backend_vk PUBLIC ffx_shared Vulkan::Vulkan)
    add_library(FidelityFX::backend_vk ALIAS ffx_backend_vk)
    set(RHINE_FFX_VK_AVAILABLE TRUE)

    rhine_ffx_build_shader_compiler("${RHINE_FFX_SDK_DIR}" _rhine_ffx_sc_executable)
    rhine_ffx_resolve_glslang("${RHINE_FFX_SDK_DIR}" _rhine_ffx_glslang_executable)

    if(_rhine_ffx_sc_executable AND _rhine_ffx_glslang_executable)
        _rhine_ffx_generate_vk_shaders(ffx_backend_vk "${RHINE_FFX_SDK_DIR}" "${_rhine_ffx_sc_executable}"
                                       "${_rhine_ffx_glslang_executable}")
        set(RHINE_FFX_SHADER_BLOBS_AVAILABLE TRUE)
    else()
        message(
            STATUS
                "FidelityFX: Vulkan shader permutations cannot be generated "
                "(ffx_shader_compiler or glslangValidator unavailable); FSR3 will report unavailable at runtime"
        )
    endif()

    message(STATUS "FidelityFX: Vulkan backend enabled (${Vulkan_LIBRARY})")
else()
    message(STATUS "FidelityFX: Vulkan not found; Vulkan backend target disabled")
endif()

# ---------------------------------------------------------------------------
# Aggregate target for the eventual FSR3 runtime wiring.
# ---------------------------------------------------------------------------

add_library(rhine_fidelityfx_sdk INTERFACE)
add_library(FidelityFX::SDK ALIAS rhine_fidelityfx_sdk)
target_link_libraries(rhine_fidelityfx_sdk INTERFACE FidelityFX::fsr3upscaler FidelityFX::frameinterpolation
                                                     FidelityFX::opticalflow)
if(TARGET FidelityFX::backend_vk)
    target_link_libraries(rhine_fidelityfx_sdk INTERFACE FidelityFX::backend_vk)
endif()
target_include_directories(rhine_fidelityfx_sdk INTERFACE "${RHINE_FFX_SDK_DIR}/sdk/include")
# Consumers of the aggregate target must see the same context layout as the SDK translation units, so the
# override copy comes first here as well.
if(NOT MSVC)
    target_include_directories(rhine_fidelityfx_sdk BEFORE INTERFACE "${RHINE_FFX_OVERRIDE_INCLUDE}")
endif()
if(NOT MSVC)
    target_compile_definitions(rhine_fidelityfx_sdk INTERFACE FFX_GCC)
    # ffx_types.h 只用 <stdint.h> 却引用 size_t/wchar_t；让消费方无需先手工包含。 必须写成单个 SHELL: 条目：target_compile_options 会去掉重复的
    # -include， 拆成两个参数时会被压成 `-include cstddef cwchar`，cwchar 就成了输入文件。
    target_compile_options(rhine_fidelityfx_sdk INTERFACE "SHELL:-include cstddef -include cwchar")
endif()

set(RHINE_FFX_FSR3_AVAILABLE TRUE)

# ---------------------------------------------------------------------------
# FSR1 reference sources + MIT license distribution.
# ---------------------------------------------------------------------------

if(EXISTS "${RHINE_FFX_FSR_DIR}/ffx-fsr/ffx_fsr1.h")
    add_library(rhine_fidelityfx_fsr1_reference INTERFACE)
    add_library(FidelityFX::fsr1_reference ALIAS rhine_fidelityfx_fsr1_reference)
    target_sources(rhine_fidelityfx_fsr1_reference INTERFACE "${RHINE_FFX_FSR_DIR}/ffx-fsr/ffx_a.h"
                                                             "${RHINE_FFX_FSR_DIR}/ffx-fsr/ffx_fsr1.h")
    install(FILES "${RHINE_FFX_FSR_DIR}/ffx-fsr/ffx_a.h" "${RHINE_FFX_FSR_DIR}/ffx-fsr/ffx_fsr1.h"
            DESTINATION share/rhine/reference/fsr1)
endif()

# MIT requires the copyright notice to travel with binary distributions.
install(
    FILES "${RHINE_FFX_SDK_DIR}/LICENSE.txt"
    DESTINATION share/rhine/licenses
    RENAME FidelityFX-SDK-LICENSE.txt)
if(EXISTS "${RHINE_FFX_FSR_DIR}/license.txt")
    install(
        FILES "${RHINE_FFX_FSR_DIR}/license.txt"
        DESTINATION share/rhine/licenses
        RENAME FidelityFX-FSR-LICENSE.txt)
endif()

message(
    STATUS
        "FidelityFX: FSR3 components=ON vk=${RHINE_FFX_VK_AVAILABLE} shader_blobs=${RHINE_FFX_SHADER_BLOBS_AVAILABLE}"
)
