import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rhine_music_database/platform/linux_video_player.dart';
import 'package:video_player/video_player.dart';

Future<List<int>> _loadFixtureBytes() async {
  final Map<String, Object?> fixture = (jsonDecode(
    File('Qt/tests/fixtures/mv-sample.json').readAsStringSync(),
  ) as Map<String, Object?>).cast<String, Object?>();
  return base64Decode(fixture['base64']! as String);
}

Future<HttpServer> _startFixtureServer(
  List<int> videoBytes, {
  required bool supportsRanges,
}) async {
  final HttpServer server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  unawaited(
    server.forEach((HttpRequest request) async {
      if (request.uri.path != '/sample.mp4') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      int start = 0;
      int end = videoBytes.length - 1;
      final String? range = supportsRanges
          ? request.headers.value(HttpHeaders.rangeHeader)
          : null;
      if (range != null && range.startsWith('bytes=')) {
        final List<String> bounds = range.substring(6).split('-');
        if (bounds.length != 2) {
          request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await request.response.close();
          return;
        }
        final int? first = int.tryParse(bounds[0]);
        final int? last = int.tryParse(bounds[1]);
        if (first == null && last != null) {
          start = math.max(0, videoBytes.length - last);
        } else {
          start = first ?? 0;
          if (last != null) {
            end = last;
          }
        }
        if (start < 0 ||
            start >= videoBytes.length ||
            end < start ||
            end >= videoBytes.length) {
          request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes */${videoBytes.length}',
          );
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${videoBytes.length}',
        );
      }

      request.response.headers.contentType = ContentType('video', 'mp4');
      if (supportsRanges) {
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      }
      request.response.contentLength = end - start + 1;
      request.response.add(videoBytes.sublist(start, end + 1));
      await request.response.close();
    }),
  );
  return server;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('GStreamer decodes and controls the local MV fixture', (
    WidgetTester tester,
  ) async {
    LinuxVideoPlayerPlatform.registerWith();
    final List<int> videoBytes = await _loadFixtureBytes();
    final HttpServer server = await _startFixtureServer(
      videoBytes,
      supportsRanges: true,
    );

    final VideoPlayerController controller = VideoPlayerController.networkUrl(
      Uri.parse('http://127.0.0.1:${server.port}/sample.mp4'),
    );
    addTearDown(() async {
      await controller.dispose();
      await server.close(force: true);
    });

    await controller.initialize();
    expect(controller.value.isInitialized, isTrue);
    expect(controller.value.size, const Size(64, 64));
    expect(controller.value.duration, const Duration(seconds: 4));

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 128,
            height: 128,
            child: VideoPlayer(controller),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await controller.play();
    await tester.pump(const Duration(milliseconds: 700));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final Duration playedPosition =
        (await controller.position) ?? Duration.zero;
    expect(playedPosition.inMilliseconds, greaterThan(200));

    await controller.seekTo(const Duration(milliseconds: 1800));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final Duration soughtPosition =
        (await controller.position) ?? Duration.zero;
    expect(soughtPosition.inMilliseconds, inInclusiveRange(1500, 2600));

    await controller.pause();
    await controller.pause();
    expect(controller.value.isPlaying, isFalse);
  });

  testWidgets('GStreamer plays a non-range HTTP fixture at 1x', (
    WidgetTester _,
  ) async {
    LinuxVideoPlayerPlatform.registerWith();
    final List<int> videoBytes = await _loadFixtureBytes();
    final HttpServer server = await _startFixtureServer(
      videoBytes,
      supportsRanges: false,
    );
    final VideoPlayerController controller = VideoPlayerController.networkUrl(
      Uri.parse('http://127.0.0.1:${server.port}/sample.mp4'),
    );
    addTearDown(() async {
      await controller.dispose();
      await server.close(force: true);
    });

    await controller.initialize();
    expect(controller.value.duration, const Duration(seconds: 4));

    await controller.play();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final Duration playedPosition =
        (await controller.position) ?? Duration.zero;
    expect(playedPosition.inMilliseconds, greaterThan(200));

    await controller.pause();
  });

  testWidgets('GStreamer opens and plays a local file', (WidgetTester _) async {
    LinuxVideoPlayerPlatform.registerWith();
    final Directory directory = await Directory.systemTemp.createTemp(
      'rhine-linux-video-',
    );
    final File video = File('${directory.path}/sample.mp4');
    await video.writeAsBytes(await _loadFixtureBytes(), flush: true);
    final VideoPlayerController controller = VideoPlayerController.file(video);
    addTearDown(() async {
      await controller.dispose();
      await directory.delete(recursive: true);
    });

    await controller.initialize();
    expect(controller.value.isInitialized, isTrue);
    expect(controller.value.size, const Size(64, 64));
    expect(controller.value.duration, const Duration(seconds: 4));

    await controller.play();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final Duration playedPosition =
        (await controller.position) ?? Duration.zero;
    expect(playedPosition.inMilliseconds, greaterThan(150));
    await controller.pause();
  });
}
