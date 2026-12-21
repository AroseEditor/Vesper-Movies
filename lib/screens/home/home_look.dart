import 'package:flutter/foundation.dart';

import '../../data/app_settings.dart';
import '../../data/sources/addons.dart' show Addon;

enum HomeCards {
  classic('Classic', 'Each row in the style that suits it: posters, backdrops and top 10s'),
  posters('Posters', 'Every card a poster, all one size, Continue watching too'),
  backdrops('Backdrops', 'Every card a wide backdrop picture, all one size'),
  mixed('Mixed', "Rows take turns between posters and backdrops, your addons' rows too");

  const HomeCards(this.label, this.blurb);
  final String label;
  final String blurb;
}

enum HomeCardSize {
  smaller('Smaller', .85),
  standard('Standard', 1),
  larger('Larger', 1.2);

  const HomeCardSize(this.label, this.scale);
  final String label;
  final double scale;
}

enum CardShape { poster, backdrop }

abstract final class HomeLook {
  static HomeCards get cards => HomeCards.values.firstWhere((c) => c.name == AppSettings.homeCards.value, orElse: () => HomeCards.classic);
  static HomeCardSize get size => HomeCardSize.values.firstWhere((s) => s.name == AppSettings.homeCardSize.value, orElse: () => HomeCardSize.standard);

  static bool get hero => AppSettings.homeHero.value;

  static bool get categories => AppSettings.homeCategories.value;

  static bool get logos => AppSettings.homeLogos.value;

  static bool get names => AppSettings.homeNames.value;

  static bool get addonRows => AppSettings.homeAddonRows.value;

  static bool get pluginRows => AppSettings.homePluginRows.value;

  static bool rowsOf(Addon a) => a.manifestUrl == Addon.tmdb.manifestUrl || (a.plugins ? pluginRows : addonRows);

  static final Listenable changes = Listenable.merge([
    AppSettings.homeAddonRows,
    AppSettings.homePluginRows,
    AppSettings.homeCards,
    AppSettings.homeCardSize,
    AppSettings.homeHero,
    AppSettings.homeCategories,
    AppSettings.homeLogos,
    AppSettings.homeNames,
  ]);
}

class RowShapes {
  RowShapes(this.cards);
  final HomeCards cards;
  int _turn = 0;

  CardShape next(CardShape own) {
    final turn = _turn++;
    return switch (cards) {
      HomeCards.classic => own,
      HomeCards.posters => CardShape.poster,
      HomeCards.backdrops => CardShape.backdrop,
      HomeCards.mixed => turn.isEven ? CardShape.backdrop : CardShape.poster,
    };
  }

  List<CardShape> take(int count, CardShape own) => [for (var i = 0; i < count; i++) next(own)];
}
