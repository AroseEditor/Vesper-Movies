import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/widgets/ambient.dart';

void main() {
  test('a bright picture is dimmed more than a dark one, and no page goes grey', () {
    var last = 0.0;
    for (var b = 0.0; b <= 1.0; b += .05) {
      final dim = AmbientBake.dimFor(b);
      expect(dim, hasLength(3));
      expect(dim[0] < dim[1] && dim[1] < dim[2] && dim[2] < 1, isTrue, reason: 'darkest at the foot, at $b');
      expect(b * (1 - dim[0]), lessThanOrEqualTo(.1501), reason: 'what is left of it at the top, at $b');
      expect(dim[0], greaterThanOrEqualTo(last));
      last = dim[0];
    }
  });
}
