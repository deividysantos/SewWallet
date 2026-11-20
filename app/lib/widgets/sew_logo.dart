import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Marca do SewWallet: um bolso costurado (cobre, com pesponto de linho) e uma moeda saindo
/// dele, sobre o azul-tinta. Desenhada em código para servir ao ícone do app (gerado por
/// `tool/gen_icons_test.dart`), às splash screens e ao que mais precisar, sem imagem.
class SewLogo extends StatelessWidget {
  const SewLogo({
    super.key,
    this.size = 96,
    this.background = true,
    this.stitch = 1,
    this.coin = 1,
  });

  final double size;

  /// Com o quadrado arredondado de fundo.
  final bool background;

  /// Quanto do pesponto já foi "costurado" (0 a 1), para animar.
  final double stitch;

  /// Quanto a moeda já subiu para fora do bolso (0 a 1), para animar.
  final double coin;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: SewLogoPainter(background: background, stitch: stitch, coin: coin),
  );
}

class SewLogoPainter extends CustomPainter {
  const SewLogoPainter({
    this.background = true,
    this.fullBleed = false,
    this.contentScale = 1,
    this.stitch = 1,
    this.coin = 1,
    this.monochrome = false,
  });

  /// Fundo azul-tinta.
  final bool background;

  /// Fundo ocupando o quadrado todo (o sistema recorta: ícone adaptável, "maskable").
  final bool fullBleed;

  /// Aumenta o desenho em volta do centro (ícones sem máscara precisam de menos margem).
  final double contentScale;
  final double stitch;
  final double coin;

  /// Só a silhueta, em branco (ícone temático do Android 13+).
  final bool monochrome;

  static const tinta = Color(0xFF1F2C38);
  static const tintaClara = Color(0xFF2B4250);
  static const cobre = Color(0xFFB8612A);
  static const cobreEscuro = Color(0xFF94491C);
  static const linho = Color(0xFFF4EEE3);
  static const mostarda = Color(0xFFE4B75C);
  static const mostardaEscura = Color(0xFFA8740F);

  /// Contorno do bolso, numa grade de 108 × 108 (a do ícone adaptável do Android).
  static Path pocket() => Path()
    ..moveTo(31, 38)
    ..lineTo(77, 38)
    ..lineTo(77, 71)
    ..quadraticBezierTo(77, 73, 75.3, 74)
    ..lineTo(55.7, 85.5)
    ..quadraticBezierTo(54, 86.5, 52.3, 85.5)
    ..lineTo(32.7, 74)
    ..quadraticBezierTo(31, 73, 31, 71)
    ..close();

  /// Pesponto: a linha da bainha e o contorno por dentro do bolso.
  static List<Path> stitches() => [
    Path()
      ..moveTo(35, 43)
      ..lineTo(73, 43),
    Path()
      ..moveTo(35, 48)
      ..lineTo(35, 69.5)
      ..lineTo(54, 81)
      ..lineTo(73, 69.5)
      ..lineTo(73, 48),
  ];

  /// Tracejado de [path] até a fração [progress] do comprimento total.
  static Path dashed(List<Path> paths, double progress, {double dash = 3.4, double gap = 2.6}) {
    final out = Path();
    final metrics = [for (final p in paths) ...p.computeMetrics()];
    final total = metrics.fold<double>(0, (s, m) => s + m.length);
    final limit = total * progress.clamp(0.0, 1.0);
    var before = 0.0; // comprimento dos caminhos anteriores
    for (final m in metrics) {
      for (var d = 0.0; d < m.length && before + d < limit; d += dash + gap) {
        final end = [d + dash, m.length, limit - before].reduce((a, b) => a < b ? a : b);
        out.addPath(m.extractPath(d, end), Offset.zero);
      }
      before += m.length;
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 108;
    canvas.save();
    canvas.scale(s);

    if (background && !monochrome) {
      final rect = const Rect.fromLTWH(0, 0, 108, 108);
      final paint = Paint()
        ..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(108, 108), [tintaClara, tinta]);
      if (fullBleed) {
        canvas.drawRect(rect, paint);
      } else {
        canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(24)), paint);
      }
    }

    canvas.translate(54, 54);
    canvas.scale(contentScale);
    canvas.translate(-54, -54);

    final pocketPath = pocket();
    final stitchPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = monochrome ? Colors.white : linho;

    // Moeda: atrás do bolso, sobe conforme [coin].
    final coinY = 36 + (1 - coin.clamp(0.0, 1.0)) * 16;
    canvas.save();
    // Só a parte acima da boca do bolso aparece (o resto fica "dentro").
    canvas.clipRect(const Rect.fromLTRB(0, 0, 108, 38.5));
    if (monochrome) {
      canvas.drawCircle(Offset(54, coinY), 13, Paint()..color = Colors.white);
      canvas.drawCircle(
        Offset(54, coinY),
        8.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..blendMode = BlendMode.clear,
      );
    } else {
      canvas.drawCircle(Offset(54, coinY), 13, Paint()..color = mostarda);
      canvas.drawCircle(
        Offset(54, coinY),
        8.5,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = mostardaEscura,
      );
    }
    canvas.restore();

    if (monochrome) {
      canvas.drawPath(
        pocketPath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white,
      );
    } else {
      // Sombra curta da moeda na boca do bolso e o bolso com a bainha mais escura.
      canvas.drawPath(pocketPath, Paint()..color = cobre);
      canvas.save();
      canvas.clipPath(pocketPath);
      canvas.drawRect(const Rect.fromLTRB(0, 38, 108, 46.5), Paint()..color = cobreEscuro);
      canvas.restore();
    }
    canvas.drawPath(dashed(stitches(), stitch), stitchPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(SewLogoPainter old) =>
      old.stitch != stitch ||
      old.coin != coin ||
      old.background != background ||
      old.fullBleed != fullBleed ||
      old.contentScale != contentScale ||
      old.monochrome != monochrome;
}
