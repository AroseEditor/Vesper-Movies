import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/logs/app_logger.dart';

abstract final class CertificateTrust {
  @visibleForTesting
  static const MethodChannel channel = MethodChannel('vyse/user_certificates');

  static const Set<String> fixedEndpointDomains = {
    'plex.tv',
    'trakt.tv',
    'myanimelist.net',
    'anilist.co',
    'simkl.com',
    'simkl.in',
    'jsdelivr.net',
    'github.com',
    'githubusercontent.com',
    'image.tmdb.org',
  };

  static SecurityContext? _userAuthorities;

  static bool isFixedEndpoint(String host) {
    final candidate = host.toLowerCase();
    for (final domain in fixedEndpointDomains) {
      if (candidate == domain) return true;
      final parentStart = candidate.length - domain.length;
      if (parentStart > 0 && candidate.endsWith(domain) && candidate.codeUnitAt(parentStart - 1) == 0x2e  ) {
        return true;
      }
    }
    return false;
  }

  static SecurityContext? contextFor(String host) {
    final authorities = _userAuthorities;
    if (authorities == null || isFixedEndpoint(host)) return null;
    return authorities;
  }

  static Future<void> loadUserAuthorities() async {
    try {
      final pem = await channel.invokeMethod<String>('getUserAuthoritiesPem');
      if (pem == null || pem.isEmpty) return;
      final context = SecurityContext(withTrustedRoots: true)..setTrustedCertificatesBytes(utf8.encode(pem));
      _userAuthorities = context;
      final count = '-----BEGIN CERTIFICATE-----'.allMatches(pem).length;
      appLogger.i('Trusting $count user-installed certificate authorities for user-entered hosts');
    } catch (e, st) {
      appLogger.w(
        'User-installed certificate authorities unavailable; keeping system anchors',
        error: e,
        stackTrace: st,
      );
    }
  }

  @visibleForTesting
  static void debugReset() => _userAuthorities = null;
}
