#include "AppBrand.h"
#include "NativeHud.h"
#include "MusicGrouping.h"
#include "DiscoverArtwork.h"
#include "HudScroll.h"
#include "ProviderRegistry.h"
#include <QUrl>
#include <algorithm>
#include <cmath>

namespace {
constexpr double LibraryInset = 53;
constexpr double LibraryBarTop = 172;
constexpr double LibraryBarHeight = 66;
constexpr double LibraryTabTop = 242;
constexpr double LibraryTabHeight = 48;
constexpr double LibraryTableY = 300;
constexpr double LibraryFooterY = 786;
constexpr double LibraryCreateWidth = 150;
constexpr double LibraryRefreshWidth = 136;
constexpr double LibraryActionGap = 10;
constexpr double CoverOffset = 62;
constexpr double ActionWidth = 96;
constexpr double IdOffset = 406;

QJsonArray libraryAccent(bool dark) {
    return dark ? QJsonArray{0.835, 0.639, 0.282, 1} : QJsonArray{0.502, 0.337, 0., 1};
}

QJsonArray mutedInk(const QJsonArray &ink) {
    auto value = ink;
    value[3] = 0.79;
    return value;
}

QJsonArray faintInk(const QJsonArray &ink, double alpha) {
    auto value = ink;
    value[3] = alpha;
    return value;
}

QJsonArray libraryBarFill(bool dark) {
    return dark ? QJsonArray{0.169, 0.200, 0.173, 1} : QJsonArray{0.898, 0.906, 0.855, 1};
}

}

void NativeHud::libraryPanel(double x, double y, double width) {
    if (modal == "search") {
        searchPanel(x, y, width);
        return;
    }
    savedPanel(x, y, width);
}

/** 图录的页眉、检索栏与封面阵列共用左基线，保留宿主输入框与滚动视口的坐标。 */
void NativeHud::savedPanel(double x, double y, double width) {
    const double left = x + LibraryInset;
    const double right = x + width - LibraryInset;
    const auto accent = glassAccent(libraryAccent(dark));
    const auto muted = mutedInk(ink());
    const bool glass = m_glassBackend != GlassBackend::None;
    const auto paper = dark ? QJsonArray{0.075, 0.110, 0.094, 1} : QJsonArray{0.945, 0.941, 0.906, 1};
    fill(x, y, width, 836, glass ? QJsonArray{0.044, 0.081, 0.116, 0.56} : paper);
    fill(left, y + 34, 36, 3, accent);
    text(RHINE_HUD_BRAND "   /   PERSONAL ARCHIVE", left + CoverOffset, y + 26, 12, "demibold", 0.65, muted);
    rule(left, y + 65, right - left, 0.26);
    hit(right - 116, y + 9, 116, 54, "close-modal", "返回");
    centeredText("←  返回", right - 53, y + 35, 16, "demibold", true);

    const auto titleSize = 50. / textScale();
    text("MY MUSIC", left, y + 79, titleSize, "demibold");
    const auto divider = left + m_glyphs->width("MY MUSIC", titleSize, "demibold") + 32;
    fill(divider, y + 89, 1, 54, faintInk(ink(), 0.29));
    const auto name = m_music->nickname.isEmpty() ? m_music->providerName()
                                                   : m_music->providerName() + "   /   " + m_music->nickname;
    const auto available = right - divider - 282;
    limited("我的音乐", divider + 26, y + 82, 19, available, "demibold");
    text(fit(name, 14, available, "regular"), divider + 26, y + 118, 14, "regular", 0, muted);

    const auto count = rows(musicCollection).size();
    const auto number = QString::number(count).rightJustified(2, '0');
    const auto numberSize = 42. / textScale();
    const auto countX = right - m_glyphs->width(number, numberSize, "demibold");
    text(number, countX, y + 88, numberSize, "demibold", 0, accent);
    const auto caption = query.isEmpty() ? QStringLiteral("当前列表") : QStringLiteral("匹配结果");
    text(caption, countX - 110, y + 108, 13, "regular", 0, muted);
    libraryToolbar(x, y, width);
    libraryResultList(x, y, width);
    libraryFooter(x, y, width);
}

double NativeHud::libraryToolbarActionWidth() const {
    if (modal != "saved") {
        return 0;
    }
    double total = 0;
    if (m_music->editable()) {
        total += LibraryCreateWidth;
    }
    if (!m_music->isSiren() && !m_music->isLocal()) {
        total += (total > 0 ? LibraryActionGap : 0) + LibraryRefreshWidth;
    }
    return total > 0 ? total + LibraryActionGap : 0;
}

void NativeHud::libraryOutlineButton(const QRectF &rect, const QString &label, const QString &action,
                                     double size, bool plus) {
    const auto line = faintInk(ink(), 0.46);
    fill(rect.left(), rect.top(), rect.width(), rect.height(), faintInk(plus ? glassAccent(libraryAccent(dark)) : ink(), plus ? 0.14 : 0.035));
    fill(rect.left(), rect.top(), rect.width(), 1, line);
    fill(rect.left(), rect.bottom() - 1, rect.width(), 1, line);
    fill(rect.left(), rect.top(), 1, rect.height(), line);
    fill(rect.right() - 1, rect.top(), 1, rect.height(), line);
    if (plus) {
        // 原型按钮的小加号图标；与文字作为一个整体居中。
        const auto textWidth = m_glyphs->width(label, size, "regular");
        const auto start = rect.center().x() - (12 + 8 + textWidth) / 2;
        fill(start + 5.25, rect.center().y() - 6, 1.5, 12, faintInk(ink(), 0.55));
        fill(start, rect.center().y() - 0.75, 12, 1.5, faintInk(ink(), 0.55));
        centeredText(label, start + 20, rect.center().y(), size, "regular", false);
    } else {
        centeredText(label, rect.center().x(), rect.center().y(), size, "regular", true);
    }
    hit(rect.left(), rect.top(), rect.width(), rect.height(), action, label);
}

void NativeHud::libraryToolbar(double x, double y, double width) {
    const auto left = x + LibraryInset;
    const auto usable = width - LibraryInset * 2;
    const auto muted = mutedInk(ink());
    const auto gold = glassAccent(libraryAccent(dark));
    const auto barWidth = usable - libraryToolbarActionWidth();

    const auto inset = glassInsetFill();
    fill(left, y + LibraryBarTop, barWidth, LibraryBarHeight, inset.isEmpty() ? libraryBarFill(dark) : inset);
    fill(left, y + LibraryBarTop, 3, LibraryBarHeight, gold);

    const double right = x + width - LibraryInset;
    double buttonRight = right;
    if (m_music->editable()) {
        const QRectF create(buttonRight - LibraryCreateWidth, y + LibraryBarTop, LibraryCreateWidth,
                            LibraryBarHeight);
        libraryOutlineButton(create, QStringLiteral("创建歌单"), "music:create-playlist", 15, true);
        buttonRight = create.left() - LibraryActionGap;
    }
    if (!m_music->isSiren() && !m_music->isLocal()) {
        const QRectF refresh(buttonRight - LibraryRefreshWidth, y + LibraryBarTop, LibraryRefreshWidth,
                             LibraryBarHeight);
        libraryOutlineButton(refresh, QStringLiteral("刷新个人库"), "music:refresh-personal", 15);
    }

    double cursor = left;
    for (int lane = 1; lane < m_music->columns.size(); ++lane) {
        if (!m_music->laneVisible(lane)) {
            continue;
        }
        const auto label = m_music->columns.at(lane);
        const auto labelWidth = std::max(36., m_glyphs->width(label, 16, "demibold"));
        const bool active = lane == musicCollection;
        hit(cursor - 4, y + LibraryTabTop, labelWidth + 8, LibraryTabHeight,
            "music:collection:" + QString::number(lane), label);
        text(label, cursor, y + LibraryTabTop + 13, 16, active ? "demibold" : "regular", 0,
             active ? ink() : muted);
        if (active) {
            fill(cursor, y + LibraryTabTop + LibraryTabHeight - 3, labelWidth, 3, gold);
        }
        cursor += labelWidth + 36;
    }

    const auto lane = musicCollection;
    const bool songs =
        std::any_of(m_music->lists[lane].cbegin(), m_music->lists[lane].cend(),
                    [](const QJsonValue &value) { return value.toObject()["kind"].toString() == "song"; });
    if (songs) {
        const auto modes = MusicGrouping::modes(m_music->isLocal());
        QVector<double> widths;
        double labelTotal = 0;
        for (const auto &mode : modes) {
            const auto labelWidth = std::max(38., m_glyphs->width(mode.label, 13, "demibold"));
            widths.append(labelWidth);
            labelTotal += labelWidth;
        }
        const double sortRight = x + width - LibraryInset;
        const double fitGap = modes.size() > 1
                                  ? (sortRight - cursor - 24 - labelTotal) / (modes.size() - 1)
                                  : 20.;
        const double gap = std::clamp(fitGap, 8., 20.);
        double sortX = sortRight - labelTotal - gap * (modes.size() - 1);
        fill(sortX - 16, y + LibraryTabTop + 6, 1, LibraryTabHeight - 12, faintInk(ink(), 0.18));
        for (int index = 0; index < modes.size(); ++index) {
            const auto &mode = modes.at(index);
            const bool active = groupBy == mode.key;
            hit(sortX - 4, y + LibraryTabTop, widths.at(index) + 8, LibraryTabHeight,
                "music:group:" + QString::number(index), mode.label);
            text(mode.label, sortX, y + LibraryTabTop + 15, 13, active ? "demibold" : "regular", 0,
                 active ? ink() : muted);
            if (active) {
                fill(sortX, y + LibraryTabTop + LibraryTabHeight - 2, widths.at(index), 2, gold);
            }
            sortX += widths.at(index) + gap;
        }
    }

    rule(left, y + LibraryTabTop + LibraryTabHeight, usable, 0.18);
    const auto header = [&](const QString &label, double pos) {
        text(label, pos, y + LibraryTableY, 11, "demibold", 0.38, muted);
    };
    header("NO.", left);
    header("TITLE   /   名称", left + CoverOffset + LibraryCoverColumn);
    if (activeGroup.isEmpty()) {
        header("ID   /   编号", right - IdOffset);
    }
    header("ACTION   /   操作", right - ActionWidth * 2);
    rule(left, y + ResultListTop - 1, usable, 0.34);

    if (!activeGroup.isEmpty()) {
        const auto label = QStringLiteral("← 全部分组");
        const auto labelWidth = m_glyphs->width(label, 11, "regular") + 16;
        const auto actionX = right - IdOffset;
        hit(actionX, y + ResultListTop - 44, labelWidth, 44, "music:group-back", "全部分组");
        text(label, actionX + 8, y + LibraryTableY, 11, "regular", 0, ink());
    }
}

void NativeHud::libraryResultList(double x, double y, double width) {
    const auto left = x + LibraryInset;
    const auto usable = width - LibraryInset * 2;
    const auto muted = mutedInk(ink());
    const auto accent = glassAccent(libraryAccent(dark));
    const QRectF viewport(left, y + ResultListTop, usable, ResultListBottom - ResultListTop);
    const auto lane = musicCollection;
    const auto values = rows(lane);
    savedRowCount = int(values.size());
    savedScroll = std::clamp(savedScroll, 0., savedScrollMaximum());

    if (values.isEmpty()) {
        const auto message = m_music->sourceMessage(lane);
        text(fit(message, 18, usable, "demibold"), left, y + ResultListTop + 92, 18, "demibold");
        if (!m_music->isLocal() && !m_music->isSiren() && lane > 0 && m_music->uid.isEmpty() &&
            !m_music->restoringAccount) {
            libraryOutlineButton(QRectF(left, y + ResultListTop + 132, 300, 44),
                                 QStringLiteral("登录") + m_music->providerName() + " →", "music:login", 14);
        }
        return;
    }

    const auto firstHit = hits.size();
    save();
    clip(viewport.x(), viewport.y(), viewport.width(), viewport.height());
    const auto first = std::max(0, int(std::floor(savedScroll / ResultRowHeight)) - 1);
    const auto last = std::min(int(values.size()),
                               int(std::ceil((savedScroll + viewport.height()) / ResultRowHeight)) + 2);
    auto &artwork = prepareLibraryArtwork(values, lane, first, last);
    for (int index = first; index < last; ++index) {
        const auto rowY = y + ResultListTop + index * ResultRowHeight - savedScroll;
        const auto &row = values.at(index);
        const auto cover = artwork.image(row.value["cover"].toString());
        const auto &item = row.value;
        const auto title = item["title"].toString();
        const auto toggle = playlistVisibilityAction(row, lane);
        const bool hidden = !toggle.isEmpty() && row.index < 0;
        const bool group = item["kind"] == "group";
        const auto right = viewport.right();
        const auto actionX = right - ActionWidth * 2;
        const auto titleX = left + CoverOffset + LibraryCoverColumn;
        const auto titleWidth = right - IdOffset - titleX - 24;
        if (hidden) {
            fill(left, rowY, usable, ResultRowHeight - 1, faintInk(accent, 0.07));
            fill(left, rowY + 12, 3, LibraryCoverSize, accent);
        }
        rule(left, rowY + ResultRowHeight - 1, usable, 0.18);
        text(QString::number(index + 1).rightJustified(2, '0'), left + 10, rowY + 26, 13, "regular", 0, muted);
        const double coverX = left + CoverOffset;
        fill(coverX, rowY + 12, LibraryCoverSize, LibraryCoverSize, faintInk(ink(), 0.09));
        if (!cover.isEmpty() && !group) {
            image(cover, coverX, rowY + 12, LibraryCoverSize, LibraryCoverSize);
        } else {
            centeredText(group ? "≡" : "♪", coverX + 24, rowY + 36, 19, "regular", true);
        }
        auto detail = item["artist"].toString();
        if (detail.isEmpty()) {
            detail = item["album"].toString();
        }
        if (item.contains("playCount")) {
            if (!detail.isEmpty()) {
                detail += "   /   ";
            }
            detail += QString::number(item["playCount"].toDouble(), 'f', 0) + " 次播放";
        }
        searchTitle(title, query, titleX, rowY + (detail.isEmpty() ? 21 : 8), 18, titleWidth, "demibold", accent);
        text(fit(detail, 13, titleWidth, "regular"), titleX, rowY + 41, 13, "regular", 0, muted);
        if (activeGroup.isEmpty()) {
            const auto id = group ? QString() : item["id"].toString();
            text(fit(id.isEmpty() ? QStringLiteral("—") : id, 14, IdOffset - ActionWidth * 2 - 24, "regular"),
                 right - IdOffset, rowY + 25, 14, "regular", 0, muted);
        }
        if (!toggle.isEmpty()) {
            const auto label = hidden ? QStringLiteral("恢复") : QStringLiteral("隐藏");
            const QRectF button(actionX, rowY + 10, ActionWidth - 8, 52);
            fill(button.x(), button.y(), button.width(), button.height(),
                 hidden ? faintInk(accent, 0.19) : faintInk(ink(), 0.07));
            centeredText(label, button.center().x(), button.center().y(), 15, "demibold", true);
            hit(button.x(), button.y(), button.width(), button.height(), toggle, label + " " + title);
        }
        const double openX = right - ActionWidth;
        if (hidden) {
            text("已隐藏", openX + 18, rowY + 25, 14, "demibold", 0, accent);
            continue;
        }
        const auto route = group ? "music:expand:" + QString::fromLatin1(QUrl::toPercentEncoding(item["key"].toString()))
                                 : "music:result:" + QString::number(lane) + ":" + QString::number(row.index);
        centeredText(group ? "展开  ↗" : "查看  ↗", openX + ActionWidth / 2, rowY + 36, 15, "demibold", true);
        hit(left, rowY, toggle.isEmpty() ? usable : actionX - left, ResultRowHeight, route, title);
        if (!toggle.isEmpty()) {
            hit(openX, rowY, ActionWidth, ResultRowHeight, route, "查看 " + title);
        }
    }
    restore();
    HudScroll::clipHits(hits, int(firstHit), viewport);

    const auto railX = x + width - 24;
    const auto railTop = viewport.top() + 8;
    const auto railHeight = viewport.height() - 16;
    const auto track = QRectF(railX, railTop, 3, railHeight);
    const auto rail =
        HudScroll::rail(track, savedRowCount * ResultRowHeight, viewport.height(), savedScroll, 30.);
    fill(track.x(), track.y(), track.width(), track.height(), faintInk(ink(), 0.10));
    if (rail.visible) {
        fill(rail.thumb.x(), rail.thumb.y(), rail.thumb.width(), rail.thumb.height(), faintInk(ink(), 0.45));
    }
}

DiscoverArtwork &NativeHud::prepareLibraryArtwork(const QVector<Row> &rows, int lane, int first, int last,
                                                    bool gallery) {
    auto *&artwork = gallery ? m_libraryGalleryArtwork : m_libraryArtwork;
    if (!artwork) {
        artwork = gallery ? new DiscoverArtwork(m_host, this)
                          : new DiscoverArtwork(m_host, this, CoverThumbnailDimension);
    }
    QStringList urls;
    for (int index = first; index < last; ++index) {
        const auto &row = rows.at(index);
        if (!row.playlistMatch) {
            urls.append(row.value["cover"].toString());
        }
    }
    const auto scope = m_music->provider + ":" + QString::number(m_music->accountGeneration()) +
                       ":" + QString::number(lane);
    artwork->show(scope, urls);
    return *artwork;
}

void NativeHud::libraryFooter(double x, double y, double width) {
    const auto muted = mutedInk(ink());
    rule(x + LibraryInset, y + 769, width - LibraryInset * 2, 0.30);
    fill(x + LibraryInset, y + LibraryFooterY + 6, 6, 6, glassAccent(libraryAccent(dark)));
    text(fit(m_music->status, 13, width - 465, "regular"), x + LibraryInset + 13, y + LibraryFooterY, 13,
         "regular", 0, muted);

    const auto lane = musicCollection;
    const auto loaded = m_savedLoadedCount;
    if (loaded == 0 && !m_music->sourceLoading()) {
        return;
    }
    const auto total = std::max(m_music->totals[lane], loaded);
    QString hint = QStringLiteral("全部已载入");
    if (m_music->sourceLoading()) {
        hint = QStringLiteral("正在加载…");
    } else if (m_music->hasMore[lane]) {
        hint = QStringLiteral("SCROLL / 滚动加载");
    }
    const auto label =
        QStringLiteral("已载入 ") + QString::number(loaded) + " / " + QString::number(total) + " · " + hint;
    const auto labelWidth = m_glyphs->width(label, 12, "regular", 0.04);
    text(label, x + width - LibraryInset - labelWidth, y + LibraryFooterY, 12, "regular", 0.04, muted);
}

double NativeHud::savedScrollMaximum() const {
    return HudScroll::maximum(savedRowCount * ResultRowHeight, ResultListBottom - ResultListTop);
}

void NativeHud::ensureSavedFilled() {
    if (modal != "saved" || closing || m_music->sourceLoading() || !m_music->hasMore[musicCollection]) {
        return;
    }
    const auto count = int(rows(musicCollection).size());
    if (count <= m_savedAutoFillSize) {
        return;
    }
    m_savedAutoFillSize = count;
    if (count * ResultRowHeight < ResultListBottom - ResultListTop) {
        m_music->loadMoreSource(musicCollection);
    }
}

void NativeHud::loginPanel(double x, double y, double width) {
    const auto &music = *m_music;
    const auto &registry = ProviderRegistry::instance();
    QVector<QJsonObject> methods;
    for (const auto &value : registry.loginMethods(music.provider)) {
        if (value.toObject()["id"].isString()) {
            methods.append(value.toObject());
        }
    }
    const auto variants = registry.variants(music.provider);
    int variantColumn = 0;
    for (int index = 0; index < variants.size(); ++index) {
        const auto variant = variants.at(index).toObject()["id"].toString();
        if (variant.isEmpty()) {
            continue;
        }
        const auto label = variants.at(index).toObject()["label"].toString(
            registry.nameForVariant(music.provider, variant));
        button((music.providerVariant == variant ? "✓ " : "") + label, x + 53 + variantColumn * 190, y + 207,
               180, 35, "music:variant:" + variant, 13);
        ++variantColumn;
    }
    const bool hasVariants = variantColumn > 0;
    const bool stackedRows = hasVariants && !methods.isEmpty();
    const double methodsY = hasVariants ? y + 252 : y + 207;
    for (int index = 0; index < methods.size(); ++index) {
        const auto method = methods.at(index)["id"].toString();
        const auto label = methods.at(index)["label"].toString(method);
        button(label, x + 53 + index * 145, methodsY, 140, 35, "music:login-method:" + method, 13);
    }
    const auto methodDescriptor = registry.loginMethod(music.provider, music.loginMethod);
    const auto type = methodDescriptor["type"].toString();
    if (type == "qr" || (type.isEmpty() && (music.loginMethod == "qr" || music.loginMethod == "wechat"))) {
        const double qrSize = stackedRows ? 220. : 240.;
        const double qrY = stackedRows ? y + 298. : y + 260.;
        const double noticeY = stackedRows ? y + 528. : y + 520.;
        image(music.qr, x + width / 2 - qrSize / 2., qrY, qrSize, qrSize);
        const auto notice = ProviderRegistry::instance().text(music.provider, "deviceNotice");
        if (!notice.isEmpty()) {
            const auto lines = m_glyphs->wrap(notice, width - 106, 13);
            for (int index = 0; index < lines.size(); ++index) {
                text(lines.at(index), x + 53, noticeY + index * 18, 13);
            }
        }
        if (music.canRegenerateLogin()) {
            button("重新生成二维码", x + 53, y + 626, 260, 40, "music:qr", 15);
        } else {
            const auto seconds = music.loginRetrySeconds();
            const auto label =
                seconds > 0 ? "请等待 " + QString::number(seconds) + " 秒后重新生成" : "正在处理扫码登录…";
            text(label, x + 53, y + 636, 15);
        }
    } else {
        if (m_contentSink) {
            m_contentSink->field("account", "手机号码（中国大陆）");
            m_contentSink->field("captcha", "短信验证码");
            m_contentSink->field("submit", "登录");
        }
        text("手机号码（中国大陆）", x + 53, stackedRows ? y + 292 : y + 278, 14);
        text("短信验证码", x + 53, y + 391, 14);
        text("按 ENTER 登录", x + 53, y + 532, 12);
    }
    limited(music.loginStatus, x + 53, y + 600, 15, width - 106);
    button("本轮跳过账号验证", x + 53, y + 709, 350, 45, "close-modal", 16);
    text("凭据仅保存至本机钥匙串，不读取官方 App 的登录信息。", x + 53, y + 785, 11);
}
