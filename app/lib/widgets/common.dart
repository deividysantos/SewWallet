import 'package:flutter/material.dart';

import '../theme.dart';
import '../util/format.dart';

/// Valor em reais; vermelho se negativo.
class Amount extends StatelessWidget {
  const Amount(this.cents, {super.key, this.style, this.color});

  final int cents;
  final TextStyle? style;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = FinanceColors.of(context);
    return Text(
      money(cents),
      style: SewFonts.mono(
        style ?? DefaultTextStyle.of(context).style,
      ).copyWith(color: color ?? (cents < 0 ? colors.expense : null)),
    );
  }
}

/// Valor de destaque (saldos dos resumos): Fraunces grande, encolhe para caber numa linha.
class HeroAmount extends StatelessWidget {
  const HeroAmount(this.cents, {super.key, this.fontSize = 26, this.color});

  final int cents;
  final double fontSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = FinanceColors.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        money(cents),
        maxLines: 1,
        style: SewFonts.display(
          TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.6,
            color: color ?? (cents < 0 ? colors.expense : Theme.of(context).colorScheme.onSurface),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonal(onPressed: onRetry, child: const Text('Tentar de novo')),
          ],
        ),
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.icon, required this.message, this.action});

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: scheme.outline),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// "Etiqueta": quadrado arredondado com ícone colorido (categoria, conta, cartão).
class IconBadge extends StatelessWidget {
  const IconBadge({super.key, required this.icon, this.color, this.radius = 18});

  final IconData icon;
  final Color? color;

  /// Metade do lado (mantém a medida do antigo círculo).
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.tertiary;
    final side = radius * 2;
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(radius * 0.55),
        border: Border.all(color: c.withValues(alpha: 0.28)),
      ),
      child: Icon(icon, size: radius * 1.05, color: c),
    );
  }
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirmar',
  bool destructive = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Cores sugeridas para contas, cartões, categorias e tags, por família de tom.
/// A primeira é o padrão de quem ainda não escolheu.
const swatches = [
  // roxos
  '#820AD1', '#5E35B1', '#8E24AA', '#BA68C8', '#311B92',
  // azuis
  '#1E88E5', '#0D47A1', '#3949AB', '#039BE5', '#64B5F6',
  // verdes-azulados
  '#00897B', '#00ACC1', '#004D40', '#4DB6AC', '#80DEEA',
  // verdes
  '#43A047', '#1B5E20', '#7CB342', '#81C784', '#C0CA33',
  // amarelos e laranjas
  '#FDD835', '#FFB300', '#FB8C00', '#EC7000', '#F4511E',
  // vermelhos e rosas
  '#E53935', '#B71C1C', '#D81B60', '#F06292', '#880E4F',
  // os tons do app: tijolo, cobre, mostarda, musgo, petróleo, tinta, e terrosos
  '#AE4029', '#B8612A', '#A8740F', '#3A7449', '#2E6A6E', '#1F2C38', '#6D4C41', '#A1887F',
  // neutros
  '#546E7A', '#78909C', '#263238', '#9E9E9E', '#424242',
];

/// Cor padrão das tags.
const tagDefaultColor = '#1E88E5';

class ColorChoice extends StatelessWidget {
  const ColorChoice({super.key, required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String> onChanged;

  Future<void> _custom(BuildContext context) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _CustomColorDialog(initial: hexColor(value) ?? hexColor(swatches.first)!),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final v = value?.toUpperCase();
    final isCustom = v != null && hexColor(v) != null && !swatches.contains(v);

    Widget dot(String hex) {
      final sel = v == hex;
      final c = hexColor(hex)!;
      return Tooltip(
        message: hex,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onChanged(hex),
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: sel ? scheme.onSurface : Colors.transparent, width: 3),
            ),
            child: sel
                ? Icon(
                    Icons.check,
                    size: 16,
                    color: ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Colors.white : Colors.black,
                  )
                : null,
          ),
        ),
      );
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        if (isCustom) dot(v),
        for (final hex in swatches) dot(hex),
        Tooltip(
          message: 'Outra cor…',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _custom(context),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const SweepGradient(
                  colors: [
                    Color(0xFFE53935),
                    Color(0xFFFDD835),
                    Color(0xFF43A047),
                    Color(0xFF00ACC1),
                    Color(0xFF1E88E5),
                    Color(0xFF8E24AA),
                    Color(0xFFE53935),
                  ],
                ),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: const Icon(Icons.add, size: 18, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}

/// Escolha livre de cor: matiz, saturação e brilho, ou o código #RRGGBB.
class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({required this.initial});
  final Color initial;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final _hex = TextEditingController(text: colorHex(widget.initial));

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  void _set(HSVColor h) => setState(() {
    _hsv = h;
    _hex.text = colorHex(h.toColor());
  });

  Widget _slider(String label, double value, double max, List<Color> track, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        Container(
          height: 28,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(colors: track),
          ),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 0,
              activeTrackColor: Colors.transparent,
              inactiveTrackColor: Colors.transparent,
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
            ),
            child: Slider(value: value, max: max, onChanged: onChanged),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _hsv.toColor();
    return AlertDialog(
      title: const Text('Outra cor'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 56,
              decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(14)),
            ),
            const SizedBox(height: 16),
            _slider('Tom', _hsv.hue, 360, [
              for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
            ], (v) => _set(_hsv.withHue(v))),
            const SizedBox(height: 12),
            _slider('Intensidade', _hsv.saturation, 1, [
              _hsv.withSaturation(0).toColor(),
              _hsv.withSaturation(1).toColor(),
            ], (v) => _set(_hsv.withSaturation(v))),
            const SizedBox(height: 12),
            _slider('Brilho', _hsv.value, 1, [Colors.black, _hsv.withValue(1).toColor()], (v) => _set(_hsv.withValue(v))),
            const SizedBox(height: 16),
            TextField(
              controller: _hex,
              decoration: const InputDecoration(labelText: 'Código', hintText: '#RRGGBB', isDense: true),
              onChanged: (t) {
                var s = t.trim().toUpperCase();
                if (!s.startsWith('#')) s = '#$s';
                final parsed = hexColor(s);
                if (parsed != null) setState(() => _hsv = HSVColor.fromColor(parsed));
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(context, colorHex(_hsv.toColor())), child: const Text('Usar')),
      ],
    );
  }
}
