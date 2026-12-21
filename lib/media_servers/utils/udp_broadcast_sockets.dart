import 'dart:async';
import 'dart:io';

import '../../core/logs/app_logger.dart';

class UdpBroadcastSocketSet {
  final List<RawDatagramSocket> _sockets;
  final List<StreamSubscription<RawSocketEvent>> _subscriptions = [];

  UdpBroadcastSocketSet._(this._sockets);

  bool get isEmpty => _sockets.isEmpty;

  Iterable<RawDatagramSocket> get sockets => _sockets;

  void listen(void Function(Datagram datagram) onDatagram, {required String debugLabel}) {
    for (final socket in _sockets) {
      _subscriptions.add(socket.listenDatagrams(onDatagram, debugLabel: debugLabel));
    }
  }

  void send(List<int> data, InternetAddress address, int port) {
    for (final socket in _sockets) {
      try {
        socket.send(data, address, port);
      } catch (e, st) {
        appLogger.w('UDP broadcast send failed from ${socket.address.address}', error: e, stackTrace: st);
      }
    }
  }

  void broadcastAll(List<int> data, int port) {
    final nicSockets = [
      for (final s in _sockets)
        if (!s.address.isLoopback && s.address != InternetAddress.anyIPv4) s,
    ];
    final targets = nicSockets.isNotEmpty ? nicSockets : _sockets;
    for (final socket in targets) {
      try {
        socket.send(data, UdpBroadcastSockets.limitedBroadcastAddress, port);
      } catch (e, st) {
        appLogger.w('UDP broadcast send failed from ${socket.address.address}', error: e, stackTrace: st);
      }
      final raw = socket.address.rawAddress;
      if (!socket.address.isLoopback && socket.address != InternetAddress.anyIPv4 && raw.length == 4) {
        try {
          final subnet = InternetAddress('${raw[0]}.${raw[1]}.${raw[2]}.255');
          socket.send(data, subnet, port);
        } catch (_) {}
      }
    }
  }

  Future<void> close() async {
    final subscriptions = List<StreamSubscription<RawSocketEvent>>.of(_subscriptions);
    _subscriptions.clear();
    for (final subscription in subscriptions) {
      try {
        await subscription.cancel();
      } catch (e, st) {
        appLogger.w('UDP datagram subscription cancel failed', error: e, stackTrace: st);
      }
    }
    for (final socket in _sockets) {
      socket.close();
    }
  }
}

extension DatagramSocketListen on RawDatagramSocket {
  StreamSubscription<RawSocketEvent> listenDatagrams(
    void Function(Datagram datagram) onDatagram, {
    required String debugLabel,
  }) {
    return listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = receive()) != null) {
          onDatagram(datagram!);
        }
      },
      onError: (Object e, StackTrace st) {
        appLogger.w('$debugLabel datagram socket error', error: e, stackTrace: st);
      },
    );
  }
}

class UdpBroadcastSockets {
  UdpBroadcastSockets._();

  static final InternetAddress limitedBroadcastAddress = InternetAddress('255.255.255.255');

  static Future<UdpBroadcastSocketSet> bind({int port = 0, bool includeAnyIpv4 = false}) async {
    final sockets = <RawDatagramSocket>[];
    if (includeAnyIpv4) {
      final anySock = await _tryBind(InternetAddress.anyIPv4, port);
      if (anySock != null) sockets.add(anySock);
    }
    final nicPort = includeAnyIpv4 && sockets.isNotEmpty ? 0 : port;
    for (final address in await _localIPv4Addresses()) {
      final socket = await _tryBind(address, nicPort);
      if (socket != null) sockets.add(socket);
    }

    if (sockets.isEmpty) {
      final socket = await _tryBind(InternetAddress.anyIPv4, port);
      if (socket != null) sockets.add(socket);
    }

    return UdpBroadcastSocketSet._(List.unmodifiable(sockets));
  }

  static Future<List<InternetAddress>> _localIPv4Addresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLinkLocal: false,
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final addresses = <InternetAddress>[];
      final seen = <String>{};
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          if (address.isLoopback || address.type != InternetAddressType.IPv4 || !seen.add(address.address)) continue;
          addresses.add(address);
        }
      }
      return List.unmodifiable(addresses);
    } catch (e, st) {
      appLogger.w('Failed to enumerate IPv4 interfaces for UDP broadcast', error: e, stackTrace: st);
      return const [];
    }
  }

  static Future<RawDatagramSocket?> _tryBind(InternetAddress address, int port) async {
    try {
      final socket = await RawDatagramSocket.bind(address, port, reuseAddress: true);
      socket.broadcastEnabled = true;
      return socket;
    } catch (e, st) {
      appLogger.w('Failed to bind UDP broadcast socket on ${address.address}:$port', error: e, stackTrace: st);
      return null;
    }
  }
}
