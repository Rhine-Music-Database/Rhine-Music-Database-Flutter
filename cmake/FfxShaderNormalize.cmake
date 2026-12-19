# FidelityFX 着色器置换头规范化器（CMake -P 脚本）。
#
# ffx_shader_compiler 用多线程编译排列，每个唯一排列按“完成先后”进入
# m_UniquePermutations，因此同一份着色器每次输出的 #include 顺序、
# PermutationInfo[] 顺序和 IndirectionTable 索引都会变。三块各自自洽
# （key -> permutation 的映射不变），所以运行结果一致，但文件字节每次都不同，
# 入库的 generated/ffx_shaders/vk 会被构建反复改写。
#
# 这里把三块一起重排到“按 hashDigest 字典序”的规范顺序，并据旧索引到新索引的
# 映射改写 IndirectionTable。语义等价：每个 key 仍指向同一个排列。
#
# 用法：cmake -P FfxShaderNormalize.cmake -- <permutations.h>

cmake_policy(SET CMP0007 NEW) # list() 保留空项，便于按行对齐

if(NOT CMAKE_ARGV4)
    message(FATAL_ERROR "用法: cmake -P FfxShaderNormalize.cmake -- <permutations.h>")
endif()
set(RHINE_FFX_NORM_FILE "${CMAKE_ARGV4}")
if(NOT EXISTS "${RHINE_FFX_NORM_FILE}")
    message(FATAL_ERROR "找不到需要规范化的文件: ${RHINE_FFX_NORM_FILE}")
endif()

# CMake 的 list 以 ';' 分隔，而生成的 C++ 头里含分号（位域声明、语句结尾），
# 直接 string(REPLACE) 会把这些行拆散。先把分号换成私有占位符，读完再还原。
set(_SEMI "__RHINE_FFX_SEMICOLON__")
file(READ "${RHINE_FFX_NORM_FILE}" _content)
string(REPLACE "\r\n" "\n" _content "${_content}")
if("${_content}" STREQUAL "")
    # 空文件说明生成器没有写出任何内容，交给构建失败而不是假装成功。
    message(FATAL_ERROR "FidelityFX 规范化：${RHINE_FFX_NORM_FILE} 是空文件")
endif()
string(REPLACE ";" "${_SEMI}" _content_escaped "${_content}")
string(REPLACE "\n" ";" _lines "${_content_escaped}")

# --- 1) include 块：一段连续的 #include 行 -------------------------------------
set(_inc_indices)
list(LENGTH _lines _line_count)
math(EXPR _last "${_line_count} - 1")
foreach(_i RANGE ${_last})
    list(GET _lines ${_i} _line)
    if(_line MATCHES "^#include \"")
        list(APPEND _inc_indices ${_i})
    elseif(NOT "${_inc_indices}" STREQUAL "")
        # 已经收集到 include 块，遇到第一条非 include 行即结束。
        break()
    endif()
endforeach()
if("${_inc_indices}" STREQUAL "")
    # 没有 include 块就不是 ffx_sc 生成的置换头；这个输入本身有问题，
    # 交给构建失败，避免把可疑文件当成已规范化放过去。
    if("${_content}" STREQUAL "")
        return()
    endif()
    message(FATAL_ERROR "FidelityFX 规范化：${RHINE_FFX_NORM_FILE} 没有 #include 块，不是 ffx_sc 输出")
endif()
list(GET _inc_indices 0 _inc_first)
list(LENGTH _inc_indices _inc_count)
math(EXPR _inc_last "${_inc_first} + ${_inc_count} - 1")

# 用“hash|原文行”做条目，按 hash 排序。
set(_inc_sorted "")
foreach(_idx IN LISTS _inc_indices)
    list(GET _lines ${_idx} _line)
    string(REGEX MATCH "[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]" _inc_hash "${_line}")
    if(NOT _inc_hash)
        # 不是按 ffx_sc 规范命名的 include，保持原顺序。
        set(_inc_hash "zzzz")
    endif()
    list(APPEND _inc_sorted "${_inc_hash}|${_line}")
endforeach()
list(SORT _inc_sorted)
set(_new_inc)
foreach(_entry IN LISTS _inc_sorted)
    string(FIND "${_entry}" "|" _bar)
    math(EXPR _bar_next "${_bar} + 1")
    string(SUBSTRING "${_entry}" ${_bar_next} -1 _line)
    list(APPEND _new_inc "${_line}")
endforeach()

# --- 2) PermutationInfo[] 表体（每个排列一行）----------------------------------
set(_info_start -1)
set(_info_end -1)
foreach(_i RANGE ${_last})
    list(GET _lines ${_i} _line)
    # 只匹配数组定义（g_xxx_PermutationInfo[] = {），不要命中前面的 typedef struct ..._PermutationInfo。
    if(_info_start LESS 0 AND _line MATCHES "static const .*g_.*_PermutationInfo\\[\\] *=")
        set(_info_start ${_i})
    elseif(_info_start GREATER 0 AND (_line MATCHES "^}" OR _line MATCHES "^}${_SEMI}"))
        set(_info_end ${_i})
        break()
    endif()
endforeach()
if(_info_start LESS 0 OR _info_end LESS 0)
    return()
endif()
math(EXPR _info_first "${_info_start} + 1")
math(EXPR _info_after "${_info_end} - 1")

set(_info_entries)
foreach(_i RANGE ${_info_first} ${_info_after})
    list(GET _lines ${_i} _line)
    list(APPEND _info_entries "${_line}")
endforeach()

set(_info_sorted "")
set(_info_hashes "")
foreach(_entry IN LISTS _info_entries)
    string(REGEX MATCH "[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]" _hash "${_entry}")
    if(NOT _hash)
        set(_hash "zzzz")
    endif()
    list(APPEND _info_hashes "${_hash}")
    list(APPEND _info_sorted "${_hash}|${_entry}")
endforeach()

set(_inc_hashes "")
foreach(_idx IN LISTS _inc_indices)
    list(GET _lines ${_idx} _line)
    string(REGEX MATCH "[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]" _h "${_line}")
    if(NOT _h)
        set(_h "zzzz")
    endif()
    list(APPEND _inc_hashes "${_h}")
endforeach()

list(LENGTH _info_hashes _info_n)
list(LENGTH _inc_hashes _inc_n)
if(NOT _info_n EQUAL _inc_n)
    message(FATAL_ERROR "FidelityFX 规范化：include(${_inc_n}) 与 PermutationInfo(${_info_n}) 数量不一致，拒绝改写")
endif()

list(SORT _info_sorted)
set(_new_info)
foreach(_entry IN LISTS _info_sorted)
    string(FIND "${_entry}" "|" _bar)
    math(EXPR _bar_next "${_bar} + 1")
    string(SUBSTRING "${_entry}" ${_bar_next} -1 _line)
    list(APPEND _new_info "${_line}")
endforeach()

# --- 3) IndirectionTable：旧索引 -> 新索引 ------------------------------------
set(_table_start -1)
set(_table_end -1)
foreach(_i RANGE ${_last})
    list(GET _lines ${_i} _line)
    if(_table_start LESS 0 AND _line MATCHES "static const .*g_.*_IndirectionTable\\[\\] *=")
        set(_table_start ${_i})
    elseif(_table_start GREATER 0 AND (_line MATCHES "^}" OR _line MATCHES "^}${_SEMI}"))
        set(_table_end ${_i})
        break()
    endif()
endforeach()
if(_table_start LESS 0 OR _table_end LESS 0)
    return()
endif()

# 排序后的 hash 顺序即新索引。旧索引 i 对应旧 hash 在排序序列中的位置。
set(_sorted_inc_hashes)
foreach(_idx IN LISTS _inc_indices)
    # 复用已排序的 include：从 _inc_sorted 解析 hash
endforeach()
set(_sorted_hashes "")
foreach(_entry IN LISTS _inc_sorted)
    string(FIND "${_entry}" "|" _bar)
    string(SUBSTRING "${_entry}" 0 ${_bar} _hash)
    list(APPEND _sorted_hashes "${_hash}")
endforeach()

set(_remap)
set(_new_i 0)
foreach(_h IN LISTS _sorted_hashes)
    list(FIND _inc_hashes "${_h}" _old_i)
    list(APPEND _remap "${_old_i}=${_new_i}")
    math(EXPR _new_i "${_new_i} + 1")
endforeach()

math(EXPR _table_first "${_table_start} + 1")
math(EXPR _table_after "${_table_end} - 1")
set(_new_table)
foreach(_i RANGE ${_table_first} ${_table_after})
    list(GET _lines ${_i} _line)
    string(STRIP "${_line}" _val)
    string(REGEX REPLACE ",$" "" _val "${_val}")
    if(_val STREQUAL "")
        list(APPEND _new_table "${_line}")
        continue()
    endif()
    set(_mapped 0)
    foreach(_pair IN LISTS _remap)
        string(REGEX MATCH "^([0-9]+)=([0-9]+)$" _pm "${_pair}")
        if(_pm)
            string(REGEX REPLACE "^([0-9]+)=([0-9]+)$" "\\1" _from "${_pair}")
            string(REGEX REPLACE "^([0-9]+)=([0-9]+)$" "\\2" _to "${_pair}")
            if(_val STREQUAL _from)
                set(_mapped ${_to})
                break()
            endif()
        endif()
    endforeach()
    if(_val MATCHES "^[0-9]+$")
        list(APPEND _new_table "    ${_mapped},")
    else()
        list(APPEND _new_table "${_line}")
    endif()
endforeach()

# --- 4) 重新拼装 ------------------------------------------------------------
set(_out)
set(_i 0)
foreach(_line IN LISTS _lines)
    if(_i EQUAL _inc_first)
        list(APPEND _out ${_new_inc})
        math(EXPR _skip_until "${_inc_last}")
    elseif(_i GREATER _inc_first AND _i LESS_EQUAL _inc_last)
        # 被 include 块覆盖，跳过
    elseif(_i EQUAL _info_first)
        list(APPEND _out ${_new_info})
        math(EXPR _skip_info_until "${_info_after}")
    elseif(_i GREATER _info_first AND _i LESS_EQUAL _info_after)
        # 被 PermutationInfo 覆盖，跳过
    elseif(_i EQUAL _table_first)
        list(APPEND _out ${_new_table})
        math(EXPR _skip_tbl_until "${_table_after}")
    elseif(_i GREATER _table_first AND _i LESS_EQUAL _table_after)
        # 被 IndirectionTable 覆盖，跳过
    else()
        list(APPEND _out "${_line}")
    endif()
    math(EXPR _i "${_i} + 1")
endforeach()

string(REPLACE ";" "\n" _final "${_out}")
# 还原先前为避开 list 分隔符而替换的分号。
string(REPLACE "${_SEMI}" ";" _final "${_final}")
if(NOT _final STREQUAL _content)
    file(WRITE "${RHINE_FFX_NORM_FILE}" "${_final}")
endif()
