#pragma once

#include "PoolTaskGuard.h"
#include <QImage>
#include <QMutex>
#include <QtConcurrent/QtConcurrentRun>
#include <array>
#include <chrono>
#include <optional>

namespace RhineRendering {

/**
 * 一张封面的预处理成品：整条 mip 链的像素首尾相接。
 * 交付契约是"要么整条链都在，要么判失败"——分层上传必须一次成型，缺层会被后端判成
 * 纹理不完整并采样为黑，所以渲染线程只认 valid()，不做"先传基层、后面补层"。
 */
struct CoverPrepareResult {
    qint64 revision = 0;      // QImage::cacheKey()，与 coverTextures 同一键空间
    quint64 serial = 0;       // 请求代号：过期判定看它，不看 revision 还在不在
    QString key;              // 发起请求的曲目，仅排障与统计
    int baseSize = 0;         // 基层边长；0 表示预处理失败
    int requestFrame = 0;     // 发起时的帧号，首次可见延迟由它算
    QVector<int> levelBytes;  // 每层字节数，顺序与 mip 层一致
    QByteArray pixels;        // 层内 RGBA8 行优先、不留行尾填充
    qint64 bytes = 0;         // == pixels.size()，上传预算按它计
    bool valid() const { return baseSize > 0 && bytes > 0 && !levelBytes.isEmpty(); }
};

// 名额只在取走结果后释放，因此每个在途任务都有一个完成槽，交付时无需扩容。
struct CoverMailbox {
    static constexpr int Capacity = 4;
    using Batch = std::array<CoverPrepareResult, Capacity>;

    QMutex mutex;
    QObject *completionReceiver = nullptr;
    Batch ready;
    int count = 0;

    template <typename Prepare, typename Wake>
    void complete(CoverPrepareResult result, Prepare prepare, Wake wake) noexcept {
        if (!Rhine::runPoolTask("cover-prepare", [&] { prepare(result); })) {
            result.pixels.clear();
            result.levelBytes.clear();
            result.baseSize = 0;
            result.bytes = 0;
        }
        QMutexLocker lock(&mutex);
        Q_ASSERT(count < Capacity);
        ready[count++] = std::move(result);
        // 与解绑共用锁。唤醒失败时仅重试通知，已交付的结果留给下一帧。
        if (completionReceiver) {
            auto notify = [&] { wake(completionReceiver); };
            if (!Rhine::runPoolTask("cover-wake", notify)) {
                Rhine::runPoolTask("cover-wake-retry", notify);
            }
        }
    }

    int take(Batch &incoming) {
        QMutexLocker lock(&mutex);
        for (int i = 0; i < count; ++i) {
            incoming[i] = std::move(ready[i]);
        }
        return std::exchange(count, 0);
    }
};

// 跨渲染器复用成功图集。失败后仅在后续有需求时重试，避免持续故障触发逐帧派发。
class ArchiveDigitsCache {
  public:
    using Clock = std::chrono::steady_clock;

    template <typename Rasterize>
    QImage get(Rasterize rasterize, bool wait, bool &pending, Clock::time_point now = Clock::now()) {
        QMutexLocker lock(&mutex);
        pending = false;
        if (now < retryAfter) {
            return {};
        }
        if (!digits) {
            digits = QtConcurrent::run([rasterize] {
                return Rhine::runPoolTaskValue("archive-index-rasterize", rasterize, QImage());
            });
        }
        if (!wait && !digits->isFinished()) {
            pending = true;
            return {};
        }
        const auto image = digits->result();
        if (image.isNull()) {
            digits.reset();
            retryAfter = now + std::chrono::seconds(1);
        }
        return image;
    }

  private:
    QMutex mutex;
    std::optional<QFuture<QImage>> digits;
    Clock::time_point retryAfter{};
};

} // namespace RhineRendering
