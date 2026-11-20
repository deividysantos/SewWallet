import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/sew_logo.dart';

/// Abertura do app: continua a splash do sistema (mesmo fundo azul-tinta e mesmo logo) com
/// uma animação curta — a moeda sobe, o pesponto é costurado e o nome aparece — e então
/// troca para [child] num esmaecer.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.child, this.duration = const Duration(milliseconds: 1500)});

  final Widget child;
  final Duration duration;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> with SingleTickerProviderStateMixin {
  late final _anim = AnimationController(vsync: this, duration: widget.duration);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _anim.forward().whenComplete(() {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: _done
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : GestureDetector(
              key: const ValueKey('splash'),
              // Toque pula a animação.
              onTap: () => setState(() => _done = true),
              child: SplashView(animation: _anim),
            ),
    );
  }
}

/// A tela da splash em si, conduzida por [animation] (0 a 1).
class SplashView extends StatelessWidget {
  const SplashView({super.key, required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    Animation<double> part(double a, double b, [Curve c = Curves.easeOutCubic]) =>
        CurvedAnimation(parent: animation, curve: Interval(a, b, curve: c));
    final coin = part(0.0, 0.4, Curves.easeOutBack);
    final stitch = part(0.15, 0.75, Curves.easeInOut);
    final title = part(0.5, 0.85);
    final tagline = part(0.62, 0.95);

    return Material(
      type: MaterialType.transparency,
      child: _body(coin, stitch, title, tagline),
    );
  }

  Widget _body(Animation<double> coin, Animation<double> stitch, Animation<double> title, Animation<double> tagline) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [SewLogoPainter.tintaClara, SewLogoPainter.tinta],
        ),
      ),
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) => Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Mesmo tamanho e posição do logo da splash do sistema (160dp, conteúdo 1,6×).
                  CustomPaint(
                    size: const Size.square(160),
                    painter: SewLogoPainter(
                      background: false,
                      contentScale: 1.6,
                      coin: coin.value,
                      stitch: stitch.value,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Opacity(
                    opacity: title.value,
                    child: Transform.translate(
                      offset: Offset(0, 10 * (1 - title.value)),
                      child: Text(
                        'SewWallet',
                        style: SewFonts.display(
                          const TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.5,
                            color: SewLogoPainter.linho,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Opacity(
                    opacity: tagline.value,
                    child: Text(
                      'finanças sob medida',
                      style: SewFonts.display(
                        TextStyle(
                          fontSize: 16,
                          fontStyle: FontStyle.italic,
                          color: SewLogoPainter.linho.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Uma linha de pesponto que atravessa o rodapé, costurada junto com o logo.
            Positioned(
              left: 32,
              right: 32,
              bottom: 56,
              child: CustomPaint(size: const Size.fromHeight(2), painter: _SeamPainter(stitch.value)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SeamPainter extends CustomPainter {
  const _SeamPainter(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = SewLogoPainter.cobre.withValues(alpha: 0.8)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final end = size.width * progress;
    for (var x = 0.0; x < end; x += 10) {
      canvas.drawLine(Offset(x, 1), Offset((x + 6).clamp(0, end), 1), paint);
    }
  }

  @override
  bool shouldRepaint(_SeamPainter old) => old.progress != progress;
}
