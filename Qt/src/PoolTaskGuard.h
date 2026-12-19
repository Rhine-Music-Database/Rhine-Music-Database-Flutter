#pragma once

#include <QtGlobal>
#include <exception>
#include <type_traits>
#include <utility>

namespace Rhine {
namespace Detail {

inline void warnPoolTaskFailure(const char *task, const std::exception &error) noexcept
{
    try {
        qWarning("Thread pool task %s failed: %s", task, error.what());
    } catch (...) {
    }
}

inline void warnPoolTaskFailure(const char *task) noexcept
{
    try {
        qWarning("Thread pool task %s failed: unknown exception", task);
    } catch (...) {
    }
}

}

template <typename Fn>
inline bool runPoolTask(const char *task, Fn &&fn) noexcept
{
    try {
        std::forward<Fn>(fn)();
        return true;
    } catch (const std::exception &error) {
        Detail::warnPoolTaskFailure(task, error);
        return false;
    } catch (...) {
        Detail::warnPoolTaskFailure(task);
        return false;
    }
}

template <typename Fn, typename Result>
inline std::invoke_result_t<Fn> runPoolTaskValue(const char *task, Fn &&fn, Result fallback) noexcept
{
    try {
        return std::forward<Fn>(fn)();
    } catch (const std::exception &error) {
        Detail::warnPoolTaskFailure(task, error);
        return fallback;
    } catch (...) {
        Detail::warnPoolTaskFailure(task);
        return fallback;
    }
}

}
