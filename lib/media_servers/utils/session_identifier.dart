import 'dart:math';

String generateSessionIdentifier() {
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final rand = Random();
  return List.generate(24, (_) => chars[rand.nextInt(chars.length)]).join();
}
