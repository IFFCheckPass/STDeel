import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stdeel/widgets/glass.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      '$brightness 进入二级页、预测返回取消与完成时保持玻璃背景',
      (tester) async {
        final previous = G.brightness;
        addTearDown(() => G.brightness = previous);
        final frame = GlobalKey();
        final navigator = GlobalKey<NavigatorState>();
        const marker = Color(0xFFFF00FF);
        final theme = G.theme(brightness);
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: theme,
            builder: (_, child) => RepaintBoundary(
              key: frame,
              child: GlassBackground(child: child),
            ),
            home: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: FractionallySizedBox(
                  widthFactor: 0.4,
                  heightFactor: 0.4,
                  child: ColoredBox(color: marker),
                ),
              ),
            ),
          ),
        );

        // 同一高度取两点。中间是首页标记，右侧是避开光球的背景参照。
        Future<Color> pixel([double x = 0.5]) async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          return (await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 0.1);
            try {
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!
                  .buffer
                  .asUint8List();
              final row = (image.height * 0.8).floor();
              final i = (row * image.width + (image.width * x).floor()) * 4;
              return Color.fromARGB(
                bytes[i + 3],
                bytes[i],
                bytes[i + 1],
                bytes[i + 2],
              );
            } finally {
              image.dispose();
            }
          }))!;
        }

        Future<void> gesture(String method, [double? progress]) async {
          const channel = SystemChannels.backGesture;
          final args = progress == null
              ? null
              : {
                  'touchOffset': [5.0 + 300 * progress, 300.0],
                  'progress': progress,
                  'swipeEdge': 0,
                };
          await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(MethodCall(method, args)),
            null,
          );
          await tester.pump();
        }

        final glass = isSameColorAs(await pixel(0.8), threshold: 3 / 255);
        expect(theme.colorScheme.surface, isNot(glass));
        expect(await pixel(), isSameColorAs(marker));
        final detail =
            MaterialPageRoute<void>(builder: (_) => const Scaffold());
        navigator.currentState!.push(detail);
        // 光球一直在动，按转场时长推进帧，避免等待整棵树停止动画。
        await tester.pump();
        await tester.pump(detail.transitionDuration ~/ 2);
        expect(await pixel(), glass, reason: '推入过程中不应出现纯色遮罩');
        await tester.pump(detail.transitionDuration);
        expect(await pixel(), glass);

        for (final commit in [false, true]) {
          await gesture('startBackGesture', 0);
          await gesture('updateBackGestureProgress', 0.5);
          expect(detail.popGestureInProgress, isTrue);
          expect(await pixel(), glass, reason: '手势中当前页不应透出首页标记');
          await gesture(commit ? 'commitBackGesture' : 'cancelBackGesture');
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();
          expect(navigator.currentState!.canPop(), !commit);
          expect(await pixel(), commit ? isSameColorAs(marker) : glass);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
