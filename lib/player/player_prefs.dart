import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SkipLength {
  s10('10 s', Duration(seconds: 10)),
  s15('15 s', Duration(seconds: 15)),
  s30('30 s', Duration(seconds: 30));

  const SkipLength(this.label, this.duration);

  final String label;
  final Duration duration;
}

enum VideoFit {
  fit('Fit', BoxFit.contain),
  fill('Fill', BoxFit.fill),
  zoom('Zoom', BoxFit.cover);

  const VideoFit(this.label, this.boxFit);

  final String label;
  final BoxFit boxFit;
}

const _skipLengthKey = 'pref.skip_length';
const _videoFitKey = 'pref.video_fit';
const _autoplayKey = 'pref.autoplay_next';
const _volumeBoostKey = 'pref.volume_boost';

class SkipLengthNotifier extends Notifier<SkipLength> {
  @override
  SkipLength build() {
    unawaited(_load());
    return SkipLength.s10;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_skipLengthKey);
      for (final value in SkipLength.values) {
        if (value.name == name) state = value;
      }
    } on Object {
      return;
    }
  }

  Future<void> set(SkipLength value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_skipLengthKey, value.name);
    } on Object {
      return;
    }
  }
}

final skipLengthProvider = NotifierProvider<SkipLengthNotifier, SkipLength>(SkipLengthNotifier.new);

class VideoFitNotifier extends Notifier<VideoFit> {
  @override
  VideoFit build() {
    unawaited(_load());
    return VideoFit.fit;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_videoFitKey);
      for (final value in VideoFit.values) {
        if (value.name == name) state = value;
      }
    } on Object {
      return;
    }
  }

  Future<void> set(VideoFit value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_videoFitKey, value.name);
    } on Object {
      return;
    }
  }
}

final videoFitProvider = NotifierProvider<VideoFitNotifier, VideoFit>(VideoFitNotifier.new);

class AutoplayNextNotifier extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_load());
    return true;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getBool(_autoplayKey) ?? true;
    } on Object {
      return;
    }
  }

  Future<void> toggle() async {
    state = !state;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoplayKey, state);
    } on Object {
      return;
    }
  }
}

final autoplayNextEpisodeProvider = NotifierProvider<AutoplayNextNotifier, bool>(
  AutoplayNextNotifier.new,
);

class VolumeBoostNotifier extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_load());
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getBool(_volumeBoostKey) ?? false;
    } on Object {
      return;
    }
  }

  Future<void> toggle() async {
    state = !state;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_volumeBoostKey, state);
    } on Object {
      return;
    }
  }
}

final volumeBoostProvider = NotifierProvider<VolumeBoostNotifier, bool>(VolumeBoostNotifier.new);
