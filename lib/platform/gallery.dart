// [file] gallery.dart - 区块索引: [gallery-port]
// [file] gallery.dart - 相册写入端口：详情页长按封面保存到系统相册。
import 'package:flutter/services.dart';

typedef GallerySaver =
    Future<String?> Function({
      required Uint8List bytes,
      required String name,
      required String mime,
    });

// [gallery-port] GalleryPort
/// 把图片字节写进媒体库的通用标准目录（Android：Pictures/RHINE Music），
/// 系统相册应用立即可见。
///
/// 真值在 native（porting/GalleryChannel.kt，通道名必须逐字一致）：
/// API 29+ 走 MediaStore scoped storage，无需权限；API 28 需要运行时
/// WRITE_EXTERNAL_STORAGE，被拒/失败一律收敛成失败原因字符串，由调用方
/// 如实提示。
class GalleryPort {
  const GalleryPort({this.channel, this.saver});

  /// 测试注入假通道用；null 走默认生产通道。
  final MethodChannel? channel;

  /// Desktop/file-system saver. When present it replaces the Android channel.
  final GallerySaver? saver;

  static const MethodChannel _default = MethodChannel(
    'rhine.music.database/gallery',
  );

  /// 保存一份图片。返回 null 表示成功；非 null 为失败原因（native 错误码
  /// 与消息，供界面如实提示，不抛）。
  Future<String?> save({
    required Uint8List bytes,
    required String name,
    required String mime,
  }) async {
    final GallerySaver? custom = saver;
    if (custom != null) {
      try {
        return await custom(bytes: bytes, name: name, mime: mime);
      } on Object catch (error) {
        return '保存失败：$error';
      }
    }
    try {
      // native 成功时返回落盘的 MediaStore URI（String）；不限定返回类型，
      // 测试假通道也可能回 bool——只要非 null 就算成功。
      final Object? saved = await (channel ?? _default).invokeMethod<Object?>(
        'save',
        <String, Object?>{'bytes': bytes, 'name': name, 'mime': mime},
      );
      return saved == null ? '写入未完成' : null;
    } on PlatformException catch (error) {
      return '${error.code}: ${error.message ?? '未知错误'}';
    } on MissingPluginException {
      return '相册通道未实现';
    }
  }
}
