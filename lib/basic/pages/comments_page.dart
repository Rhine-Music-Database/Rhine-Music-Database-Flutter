/// 横屏评论面板：详情卡整块底色 + 右侧评论面板。
///
/// Qt 对应 `NativeHudComments.cpp` 的 `commentsPanel(x, usable)`，唯一调用点
/// `Qt/src/NativeHudDetail.cpp:45-100`：x = width*0.56、usable = width - x - 59，
/// 走 save/alpha/.../restore 自己管透明度。
///
/// 与 `search_page.dart` / `queue_page.dart` 同一形状：页面只收上下文、sink 与自己
/// 那份负载，外加宿主持有的跨帧滚动状态；跨帧状态由返回值回写，页面自身不留状态。
library;

import '../../hud/modals/comments_modal.dart' as comments_modal;
import '../../hud/portrait/portrait_pages_comments.dart';
import '../basic_hud_resources.dart';
import '../basic_hud_sink.dart';
import '../basic_view_context.dart';

/// 画横屏评论面板，返回本帧内容总高（内容底），供宿主下一帧据此夹取滚动。
///
/// [contentBottom] 是上一帧回存的内容总高（Qt 成员 `commentsContentBottom`，
/// 每帧由面板回存，下一帧据此夹取滚动；不存会让越滚可滚范围越小、滚轮抽搐）。
double paintCommentsPage(
  BasicViewContext context,
  BasicHudSink sink,
  PortraitCommentsModel model,
  double scroll,
  double contentBottom,
) {
  final BasicGlyphPorts ports = context.ports;
  final double width = context.width;
  final double height = context.height;
  final bool dark = context.dark;
  final double x = width * 0.56;
  final double usable = width - x - 59;
  // 评论态先把详情卡整块底色铺掉再画评论面板，否则文字与底下 TRACK RECORD 互相透叠。
  // Qt 的卡片本就 return，我们是叠画，所以用不透明纸色。
  final List<Object?> paper = dark
      ? <Object?>[0.08, 0.095, 0.09, 1]
      : <Object?>[0.973, 0.969, 0.933, 1];
  sink.addDrawing(<List<Object?>>[
    <Object?>['fill', paper, x - 24, 200, usable + 48, height - 200],
  ], const <Map<String, Object?>>[]);
  final comments_modal.CommentPanelDrawing drawing = comments_modal.paintCommentsPanel(
    _commentPanelModel(model, x: x, width: usable, dark: dark),
    _CommentsPageGlyphs(ports),
    scroll: comments_modal.cmtClampPanelScroll(scroll, contentBottom),
  );
  sink.addDrawing(drawing.commands, drawing.hits);
  return drawing.contentBottom;
}

/// 领域层的竖屏视图模型 → 横屏面板模型（字段一一同名，只是面板多了
/// x/width/dark 三个宿主上下文）。
comments_modal.CommentPanelModel _commentPanelModel(
  PortraitCommentsModel model, {
  required double x,
  required double width,
  required bool dark,
}) {
  return comments_modal.CommentPanelModel(
    x: x,
    width: width,
    dark: dark,
    status: model.status,
    message: model.message,
    sort: model.sort,
    totalLabel: model.totalLabel,
    hasMore: model.hasMore,
    loadingMore: model.loadingMore,
    sourceName: model.sourceName,
    sourceLabel: model.sourceLabel,
    providerId: model.providerId,
    items: <comments_modal.CommentPanelItem>[
      for (final PortraitCommentRow row in model.items)
        comments_modal.CommentPanelItem(
          id: row.id,
          nickname: row.nickname,
          content: row.content,
          avatarKey: row.avatarKey,
          timeLabel: row.timeLabel,
          likedLabel: row.likedLabel,
          replyCount: row.replyCount,
          expanded: row.expanded,
          inlineReplies: <comments_modal.CommentPanelReply>[
            for (final PortraitCommentReply reply in row.inlineReplies)
              _commentPanelReply(reply),
          ],
          replies: <comments_modal.CommentPanelReply>[
            for (final PortraitCommentReply reply in row.replies) _commentPanelReply(reply),
          ],
          repliesExpanded: row.repliesExpanded,
          repliesHasMore: row.repliesHasMore,
          repliesLoading: row.repliesLoading,
          repliesError: row.repliesError,
        ),
    ],
  );
}

comments_modal.CommentPanelReply _commentPanelReply(PortraitCommentReply reply) =>
    comments_modal.CommentPanelReply(
      id: reply.id,
      nickname: reply.nickname,
      content: reply.content,
      replyTo: reply.replyTo,
    );

/// `comments_modal.CommentPanelGlyphs` 适配：面板要量宽度，也要按限宽折行。
class _CommentsPageGlyphs implements comments_modal.CommentPanelGlyphs {
  const _CommentsPageGlyphs(this.ports);

  final BasicGlyphPorts ports;

  @override
  double width(String value, double size, String weight) => ports.width(value, size, weight);

  @override
  List<String> wrap(String value, double limit, double size, String weight) =>
      ports.wrap(value, limit, size, weight);
}
