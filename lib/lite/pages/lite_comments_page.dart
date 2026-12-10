// [file] lite_comments_page.dart - 区块索引: [lite-comments-page]
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../basic/basic_models.dart';
import '../../domain/comments/comment_controller.dart';
import '../../provider/provider_gateway.dart';
import '../app/lite_theme.dart';
import '../widgets/lite_controls.dart';
import '../widgets/lite_frosted.dart';
import '../widgets/lite_image_fade.dart';

// [comments] Lite 评论页：对应 Full 的 comments modal（basic_app
// 'music:comments'）。数据面复用 [CommentController]；控制器不是
// Listenable，重建信号经 [rebuild]（onChanged 递增的 ValueNotifier）注入。

// [lite-comments-page] LiteCommentsPage
/// 评论页：排序签 + 按阶段渲染（loading/empty/failed/loaded）+ 回复区。
class LiteCommentsPage extends StatefulWidget {
  const LiteCommentsPage({
    super.key,
    required this.comments,
    required this.rebuild,
    required this.song,
  });

  /// 评论控制器（lite_app 按 provider 安装时创建，构造后不变）。
  final CommentController comments;

  /// 重建信号：控制器每次 `_set` 后递增。
  final ValueListenable<int> rebuild;

  /// 打开详情时传入的曲目（评论归属）。
  final SirenSong song;

  @override
  State<LiteCommentsPage> createState() => _LiteCommentsPageState();
}

class _LiteCommentsPageState extends State<LiteCommentsPage> {
  /// 已加载列表的滚动控制（页签双击回顶用）。
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final CommentController comments = widget.comments;
    return ListenableBuilder(
      listenable: widget.rebuild,
      builder: (BuildContext context, _) {
        final CommentState state = comments.state;
        return Column(
          children: <Widget>[
            LitePageHeading(
              title: '评论',
              index: 'CO',
              caption: 'COMMENTS / ${state.total.toString().padLeft(2, '0')}',
            ),
            LiteSegmentedTabs(
              items: <LiteTabItem>[
                LiteTabItem(ProviderCommentSort.hot.label, ProviderCommentSort.hot),
                LiteTabItem(
                  ProviderCommentSort.newest.label,
                  ProviderCommentSort.newest,
                ),
              ],
              selected: state.sort,
              onSelected: (Object value) =>
                  comments.setSort(value as ProviderCommentSort),
              // [tabs] 连点页签回顶（与队列页同款交互）；列表未挂载时是 no-op。
              onDoubleTap: (Object value) => liteScrollToTop(
                _scroll,
                target: 'comments',
                rows: state.comments.length,
              ),
            ),
            Expanded(
              child: switch (state.phase) {
                CommentPhase.idle ||
                CommentPhase.loading => Center(
                  child: Text(
                    state.status.isEmpty ? '正在读取评论…' : state.status,
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ),
                CommentPhase.empty => Center(
                  child: Text(
                    state.status.isEmpty ? '暂无评论' : state.status,
                    style: TextStyle(color: palette.muted, fontSize: 13),
                  ),
                ),
                CommentPhase.failed => ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: LiteScrollPhysics(),
                  ),
                  children: <Widget>[
                    SizedBox(
                      height: 200,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              state.status,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: palette.muted, fontSize: 13),
                            ),
                            const SizedBox(height: 14),
                            LiteTerminalButton(
                              label: '重试',
                              onPressed: comments.refresh,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                CommentPhase.loaded => _CommentList(
                  comments: comments,
                  scroll: _scroll,
                ),
              },
            ),
          ],
        );
      },
    );
  }
}

// [list] 已加载列表：评论行 + 尾部「加载更多」。
class _CommentList extends StatelessWidget {
  const _CommentList({required this.comments, required this.scroll});

  final CommentController comments;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final CommentState state = comments.state;
    return ListView.builder(
      controller: scroll,
      physics: const AlwaysScrollableScrollPhysics(parent: LiteScrollPhysics()),
      // [detail] 全屏详情无底部浮层，只留滚动收尾余量。
      padding: const EdgeInsets.only(bottom: liteDetailBottomInset),
      itemCount: state.comments.length + (state.hasMore ? 1 : 0),
      itemBuilder: (BuildContext context, int index) {
        if (index >= state.comments.length) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
            child: LiteTerminalButton(
              label: '加载更多',
              onPressed: comments.loadMore,
            ),
          );
        }
        return _CommentRow(comments: comments, comment: state.comments[index]);
      },
    );
  }
}

// [row] 单条评论：昵称/时间头 + 正文（truncated 时可展开）+ 点赞/回复脚注，
// 回复区展开后内联渲染（expanded → replyState.comments，否则 inlineReplies）。
class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comments, required this.comment});

  final CommentController comments;
  final ProviderComment comment;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final CommentState state = comments.state;
    final CommentRepliesState? replies = state.replyState[comment.id];
    final bool contentTruncated = comment.truncated && !comments.isExpanded(comment.id);
    final bool hasReplies = comment.replyCount > 0 || comment.inlineMore;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line, width: .7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              _Avatar(url: comment.avatarUrl, nickname: comment.nickname),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  comment.nickname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.ink, fontSize: 13),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                comment.timeLabel,
                style: TextStyle(color: palette.muted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: comment.truncated
                ? () => comments.toggleExpanded(comment.id)
                : null,
            child: Text(
              comment.content,
              maxLines: contentTruncated ? 4 : null,
              overflow: contentTruncated ? TextOverflow.ellipsis : null,
              style: TextStyle(color: palette.ink, fontSize: 14, height: 1.35),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                comment.likedCount > 0 ? '♥ ${comment.likedCount}' : '',
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
              const Spacer(),
              if (hasReplies)
                InkWell(
                  onTap: () => comments.toggleReplies(comment.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      _repliesLabel(replies, expanded: replies?.expanded ?? false),
                      style: TextStyle(color: palette.muted, fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
          // [replies] 展开态显示全量回复页（含追加页），否则显示内联预览。
          if (replies != null && replies.expanded) ...<Widget>[
            for (final ProviderComment reply in replies.comments)
              _ReplyLine(comment: reply, palette: palette),
            if (replies.phase == CommentPhase.loading)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  replies.status,
                  style: TextStyle(color: palette.muted, fontSize: 12),
                ),
              ),
            if (replies.hasMore)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: InkWell(
                  onTap: () => comments.loadMoreReplies(comment.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '更多回复',
                      style: TextStyle(color: LitePalette.amber, fontSize: 12),
                    ),
                  ),
                ),
              ),
          ] else if (comment.inlineReplies.isNotEmpty) ...<Widget>[
            for (final ProviderComment reply in comment.inlineReplies)
              _ReplyLine(comment: reply, palette: palette),
          ],
        ],
      ),
    );
  }

  String _repliesLabel(CommentRepliesState? replies, {required bool expanded}) {
    final int count = replies?.comments.length ?? comment.inlineReplies.length;
    if (replies != null && replies.phase == CommentPhase.failed) {
      return replies.status;
    }
    return expanded ? '收起回复' : '回复 $count';
  }
}

// [reply] 内联回复行（缩进、弱化字号）；是回复时前缀被回复者昵称。
class _ReplyLine extends StatelessWidget {
  const _ReplyLine({required this.comment, required this.palette});

  final ProviderComment comment;
  final LitePalette palette;

  @override
  Widget build(BuildContext context) {
    final String prefix = comment.replyTo.isEmpty
        ? ''
        : '回复 @${comment.replyTo}：';
    return Padding(
      padding: const EdgeInsets.only(left: 16, top: 6),
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: '${comment.nickname}：$prefix',
              style: TextStyle(color: palette.muted, fontSize: 12),
            ),
            TextSpan(
              text: comment.content,
              style: TextStyle(color: palette.ink, fontSize: 12, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }
}

// [avatar] 评论头像：http(s) 网络图淡入，空/非 http/加载失败回退昵称首字
// 圆形占位（与账号页二维码同一套 URL 判定）。
class _Avatar extends StatelessWidget {
  const _Avatar({required this.url, required this.nickname});

  final String url;
  final String nickname;

  @override
  Widget build(BuildContext context) {
    final LitePalette palette = LitePalette.of(context);
    final Widget fallback = _fallback(palette);
    Widget child = fallback;
    final Uri? uri = Uri.tryParse(url);
    if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http')) {
      child = ClipOval(
        child: Image.network(
          url,
          width: 28,
          height: 28,
          fit: BoxFit.cover,
          frameBuilder: liteImageFadeBuilder(),
          errorBuilder: (_, _, _) => fallback,
        ),
      );
    }
    return child;
  }

  Widget _fallback(LitePalette palette) {
    final String char = nickname.isEmpty ? '?' : nickname.characters.first;
    return Container(
      width: 28,
      height: 28,
      alignment: AlignmentDirectional.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: palette.surface,
        border: Border.all(color: palette.line, width: .7),
      ),
      child: Text(char, style: TextStyle(color: palette.muted, fontSize: 12)),
    );
  }
}
