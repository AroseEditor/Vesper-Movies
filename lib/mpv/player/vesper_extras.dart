
import 'dart:async';

import 'package:flutter/foundation.dart';

@immutable
class SubPicture {
  const SubPicture(this.bytes, {required this.width, required this.height});
  final Uint8List bytes;
  final double width;
  final double height;
}

mixin VesperExtrasMixin {
  final _subTextController = StreamController<String>.broadcast();
  final _subPictureController = StreamController<SubPicture?>.broadcast();
  final _videoSizeController = StreamController<(int, int)>.broadcast();
  final _secondaryController = StreamController<(double, double)>.broadcast();

  SubPicture? _subPicture;

  SubPicture? get currentSubPicture => _subPicture;

  Stream<SubPicture?> get subPicture => _subPictureController.stream;

  void vyseShowSubPicture(SubPicture? picture) {
    if (identical(picture, _subPicture)) return;
    _subPicture = picture;
    if (!_subPictureController.isClosed) _subPictureController.add(picture);
  }

  String _subText = '';
  int _videoWidth = 0;
  int _videoHeight = 0;
  double? _secStart, _secEnd, _secSent;

  String get currentSubText => _subText;

  Stream<String> get subText => _subTextController.stream;

  (int, int) get currentVideoSize => (_videoWidth, _videoHeight);

  Stream<(int, int)> get videoSize => _videoSizeController.stream;

  Stream<(double, double)> get secondaryLines => _secondaryController.stream;

  static const List<(String, String)> vyseObservations = [
    ('sub-text', 'string'),
    ('dwidth', 'int64'),
    ('dheight', 'int64'),
    ('secondary-sub-start', 'double'),
    ('secondary-sub-end', 'double'),
  ];

  bool vyseHandleProperty(String name, dynamic value) {
    switch (name) {
      case 'sub-text':
        final text = value is String ? value : '';
        if (text != _subText) {
          _subText = text;
          if (!_subTextController.isClosed) _subTextController.add(text);
        }
        return true;
      case 'dwidth':
      case 'dheight':
        final v = value is num ? value.toInt() : 0;
        final w = name == 'dwidth' ? v : _videoWidth;
        final h = name == 'dheight' ? v : _videoHeight;
        if (w != _videoWidth || h != _videoHeight) {
          _videoWidth = w;
          _videoHeight = h;
          if (!_videoSizeController.isClosed) _videoSizeController.add((w, h));
        }
        return true;
      case 'secondary-sub-start':
      case 'secondary-sub-end':
        final v = value is num ? value.toDouble() : null;
        if (name == 'secondary-sub-start') {
          _secStart = v;
          if (v == null) _secSent = null;
        } else {
          _secEnd = v;
        }
        final s = _secStart, e = _secEnd;
        if (s != null && e != null && e > s && s != _secSent) {
          _secSent = s;
          if (!_secondaryController.isClosed) _secondaryController.add((s, e));
        }
        return true;
    }
    return false;
  }

  void vyseResetForNewFile() {
    _subText = '';
    if (!_subTextController.isClosed) _subTextController.add('');
    vyseShowSubPicture(null);
  }

  Future<void> closeVyseExtras() async {
    await _subTextController.close();
    await _subPictureController.close();
    await _videoSizeController.close();
    await _secondaryController.close();
  }
}
