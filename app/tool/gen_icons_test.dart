// Gera os ícones e as imagens de splash a partir de SewLogoPainter.
// Rode de dentro de app/ (no container: docker compose exec -T web flutter test tool/gen_icons_test.dart).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sewwallet/widgets/sew_logo.dart';

const _densities = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0};
const _res = 'android/app/src/main/res';

Future<void> _png(String path, int px, SewLogoPainter painter) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  painter.paint(canvas, Size.square(px.toDouble()));
  final img = await rec.endRecording().toImage(px, px);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  final f = File(path);
  await f.parent.create(recursive: true);
  await f.writeAsBytes(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('gera ícones e splash', (tester) async {
    await tester.runAsync(() async {
      for (final MapEntry(key: d, value: k) in _densities.entries) {
        // Ícone antigo (sem máscara do sistema): quadrado arredondado, desenho maior.
        await _png('$_res/mipmap-$d/ic_launcher.png', (48 * k).round(), const SewLogoPainter(contentScale: 1.3));
        // Ícone adaptável (Android 8+): frente transparente + fundo em drawable; monocromático no 13+.
        await _png(
          '$_res/mipmap-$d/ic_launcher_foreground.png',
          (108 * k).round(),
          const SewLogoPainter(background: false),
        );
        await _png(
          '$_res/mipmap-$d/ic_launcher_monochrome.png',
          (108 * k).round(),
          const SewLogoPainter(background: false, monochrome: true),
        );
        // Splash até o Android 11: logo no meio do fundo azul-tinta.
        await _png(
          '$_res/drawable-$d/splash_logo.png',
          (160 * k).round(),
          const SewLogoPainter(background: false, contentScale: 1.6),
        );
        // Splash do Android 12+: ícone de 288dp, o desenho dentro do círculo de 192dp.
        await _png('$_res/drawable-$d/splash_icon.png', (288 * k).round(), const SewLogoPainter(background: false));
      }
      await _png('web/icons/Icon-192.png', 192, const SewLogoPainter(contentScale: 1.3));
      await _png('web/icons/Icon-512.png', 512, const SewLogoPainter(contentScale: 1.3));
      await _png('web/icons/Icon-maskable-192.png', 192, const SewLogoPainter(fullBleed: true));
      await _png('web/icons/Icon-maskable-512.png', 512, const SewLogoPainter(fullBleed: true));
      await _png('web/favicon.png', 32, const SewLogoPainter(contentScale: 1.45));
      await _png('web/icons/splash.png', 320, const SewLogoPainter(background: false, contentScale: 1.6));
    });
  });
}
