import 'dart:ui' show Size;

enum PictureShape {
  fit('fit', 'Fit'),
  fill('fill', 'Fill'),
  stretch('stretch', 'Stretch'),
  wide('16:9', '16:9'),
  square('4:3', '4:3'),
  cinema('21:9', '21:9');

  const PictureShape(this.id, this.label);

  final String id;
  final String label;

  bool get kept => index <= PictureShape.stretch.index;

  static PictureShape remembered(String id) => values.firstWhere((s) => s.kept && s.id == id, orElse: () => fit);

  PictureShape get next => switch (this) {
    fit => fill,
    fill => stretch,
    _ => fit,
  };

  int get boxFit => switch (this) {
    fill => 1,
    stretch => 2,
    _ => 0,
  };

  String get panscan => this == fill ? '1.0' : '0';

  String aspectOverride(Size? box) {
    switch (this) {
      case wide || square || cinema:
        return id;
      case stretch when box != null && box.width > 0 && box.height > 0:
        return (box.width / box.height).toStringAsFixed(4);
      default:
        return 'no';
    }
  }

  bool forceMargins({required int zoomPercent}) => this == fill || zoomPercent > 100;
}
