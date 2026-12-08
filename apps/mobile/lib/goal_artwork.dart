import 'package:material_ui/material_ui.dart';

enum GoalModel {
  porsche('porsche-911-gt3-rs', 'Porsche 911 GT3 RS');

  const GoalModel(this.id, this.title);

  final String id;
  final String title;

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
        child: Image.asset('assets/goals/${model.id}.jpg', fit: BoxFit.cover),
        builder: (context, visible, artwork) => Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              'assets/goals/${model.id}-covered.jpg',
              fit: BoxFit.cover,
            ),
            ClipRect(clipper: _RevealClip(visible), child: artwork),
          ],
        ),
      ),
    ),
  );
}

class _RevealClip extends CustomClipper<Rect> {
  const _RevealClip(this.visible);

  final double visible;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * visible, size.height);

  @override
  bool shouldReclip(_RevealClip oldClipper) => oldClipper.visible != visible;
}
