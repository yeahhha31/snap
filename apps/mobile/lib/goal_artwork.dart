import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

enum GoalModel {
  porsche('porsche-911-gt3-rs', 'Porsche 911 GT3 RS'),
  bmw('bmw-m1000rr', 'BMW M 1000 RR'),
  iphone('iphone-17-pro', 'iPhone 17 Pro'),
  rolex('rolex-daytona', 'Rolex Daytona'),
  gulfstream('gulfstream-g700', 'Gulfstream G700'),
  villa('modern-villa', ''),
  macbook('macbook-pro', 'MacBook Pro');

  const GoalModel(this.id, this.title);

  final String id;
  final String title;

  String label(AppLocalizations text) =>
      this == GoalModel.villa ? text.goalModelVilla : title;

  String asset({required bool covered}) =>
      'assets/goals/$id${covered ? '-covered' : ''}.jpg';

  static GoalModel? fromId(Object? id) =>
      values.where((model) => model.id == id).firstOrNull;
}

double goalRevealFraction(int saved, int target) =>
    target <= 0 ? 0 : (saved / target).clamp(0.0, 1.0);

class GoalArtwork extends StatelessWidget {
  const GoalArtwork({super.key, required this.model, required this.progress});

  final GoalModel model;
  final double progress;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: AspectRatio(
      aspectRatio: 2,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: progress),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (context, visible, _) => Stack(
          fit: StackFit.expand,
          children: [
            if (visible < 1) _image(covered: true),
            if (visible >= 1)
              _image(covered: false)
            else if (visible > 0)
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  colors: const [
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                    Colors.transparent,
                  ],
                  stops: [
                    0,
                    (visible - 0.025).clamp(0, 1).toDouble(),
                    (visible + 0.025).clamp(0, 1).toDouble(),
                    1,
                  ],
                ).createShader(bounds),
                child: _image(covered: false),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _image({required bool covered}) => Image.asset(
    model.asset(covered: covered),
    fit: BoxFit.cover,
    errorBuilder: (context, error, stackTrace) => ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.savings_outlined, size: 36)),
    ),
  );
}
