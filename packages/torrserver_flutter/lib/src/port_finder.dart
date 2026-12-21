import 'dart:io';
import 'exceptions.dart';

class PortFinder {
  static Future<int> findFreePort() async {
    ServerSocket? socket;
    try {
      socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        shared: false,
      );
      final port = socket.port;
      await socket.close();
      return port;
    } catch (e) {
      if (socket != null) {
        try {
          await socket.close();
        } catch (_) {}
      }
      throw TorrServerPortException(
        'Failed to find an available local TCP port for TorrServer',
        null,
        e,
      );
    }
  }

  static Future<bool> isPortAvailable(int port) async {
    ServerSocket? socket;
    try {
      socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: false,
      );
      await socket.close();
      return true;
    } catch (_) {
      if (socket != null) {
        try {
          await socket.close();
        } catch (_) {}
      }
      return false;
    }
  }
}
