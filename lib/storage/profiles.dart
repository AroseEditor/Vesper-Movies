import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const profileAvatars = <String>['🦕', '🐼', '🐱', '👻', '🦊', '🐧', '🐸', '🦁'];

class Profile {
  const Profile({required this.id, required this.name, required this.avatar});

  final String id;
  final String name;
  final String avatar;

  Profile copyWith({String? name, String? avatar}) {
    return Profile(id: id, name: name ?? this.name, avatar: avatar ?? this.avatar);
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'avatar': avatar};

  static Profile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final avatar = json['avatar'];
    if (id is! String || name is! String || avatar is! String) return null;
    return Profile(id: id, name: name, avatar: avatar);
  }
}

const _profilesKey = 'pref.profiles';
const _activeProfileKey = 'pref.active_profile_id';

class ProfilesNotifier extends Notifier<List<Profile>> {
  @override
  List<Profile> build() {
    unawaited(_load());
    return const [];
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_profilesKey);
      final loaded = raw == null
          ? <Profile>[]
          : [for (final entry in jsonDecode(raw) as List) ?Profile.fromJson(entry)];
      if (loaded.isEmpty) {
        final fallback = Profile(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          name: 'You',
          avatar: profileAvatars.first,
        );
        state = [fallback];
        await _save();
        await ref.read(activeProfileProvider.notifier).set(fallback.id);
      } else {
        state = loaded;
      }
    } on Object {
      return;
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_profilesKey, jsonEncode([for (final p in state) p.toJson()]));
    } on Object {
      return;
    }
  }

  Future<void> add(String name, String avatar) async {
    final profile = Profile(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      avatar: avatar,
    );
    state = [...state, profile];
    await _save();
  }

  Future<void> remove(String id) async {
    if (state.length <= 1) return;
    state = state.where((p) => p.id != id).toList();
    await _save();
    final active = ref.read(activeProfileProvider);
    if (active == id) await ref.read(activeProfileProvider.notifier).set(state.first.id);
  }

  Future<void> rename(String id, String name) async {
    state = [
      for (final p in state)
        if (p.id == id) p.copyWith(name: name) else p,
    ];
    await _save();
  }
}

final profilesProvider = NotifierProvider<ProfilesNotifier, List<Profile>>(ProfilesNotifier.new);

class ActiveProfileNotifier extends Notifier<String?> {
  @override
  String? build() {
    unawaited(_load());
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getString(_activeProfileKey);
    } on Object {
      return;
    }
  }

  Future<void> set(String id) async {
    state = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_activeProfileKey, id);
    } on Object {
      return;
    }
  }
}

final activeProfileProvider = NotifierProvider<ActiveProfileNotifier, String?>(
  ActiveProfileNotifier.new,
);

final activeProfileDataProvider = Provider<Profile?>((ref) {
  final profiles = ref.watch(profilesProvider);
  final activeId = ref.watch(activeProfileProvider);
  if (profiles.isEmpty) return null;
  for (final profile in profiles) {
    if (profile.id == activeId) return profile;
  }
  return profiles.first;
});
