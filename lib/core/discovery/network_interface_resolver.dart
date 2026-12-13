import 'dart:io';

/// Candidate IPv4 network interface on the host machine.
class NetworkInterfaceCandidate {
  const NetworkInterfaceCandidate({
    required this.name,
    required this.ip,
    required this.broadcastIp,
    required this.score,
    required this.isVirtual,
    this.isUsbTethering = false,
  });

  final String name;
  final String ip;
  final String broadcastIp;
  final int score;
  final bool isVirtual;
  final bool isUsbTethering;
}

/// Inspects active IPv4 network interfaces, deprioritizing virtual/tunnel adapters
/// (WSL, Hyper-V, Docker, VMware, VirtualBox, Tailscale, Loopback, link-local)
/// and prioritizing Android/Windows mobile hotspot and Wi-Fi subnets.
class NetworkInterfaceResolver {
  NetworkInterfaceResolver._();

  static const _virtualAdapterKeywords = [
    'vethernet',
    'wsl',
    'hyper-v',
    'docker',
    'vmware',
    'virtualbox',
    'vbox',
    'tailscale',
    'zerotier',
    'wireguard',
    'openvpn',
    'nordlynx',
    'tap-',
    'tun',
    'loopback',
    'bluetooth',
    'npcap',
    'hamachi',
    'radmin',
  ];

  /// Pure unit-testable scoring function for an `(interfaceName, ipAddress)` pair.
  static NetworkInterfaceCandidate scoreCandidate(
    String interfaceName,
    String ipAddress,
  ) {
    final lowerName = interfaceName.toLowerCase();
    final isVirtualName =
        _virtualAdapterKeywords.any((kw) => lowerName.contains(kw));
    final isLoopback = ipAddress.startsWith('127.');
    final isLinkLocal = ipAddress.startsWith('169.254.');
    final isVirtual = isVirtualName || isLoopback || isLinkLocal;

    var score = 0;
    if (isLoopback || isLinkLocal) {
      score -= 1000;
    } else if (isVirtualName) {
      score -= 500;
    } else {
      score += 100;
    }

    final isUsbName = !isVirtual &&
        (lowerName.contains('rndis') ||
            lowerName.contains('remote ndis') ||
            lowerName.contains('usb') ||
            lowerName.contains('android'));
    final isUsbSubnet = !isVirtual && ipAddress.startsWith('192.168.42.');
    final isUsbTethering = isUsbName || isUsbSubnet;

    // Prioritize USB cable tethering & common Android/Windows hotspot subnets.
    if (isUsbTethering) {
      score += 140;
    } else if (ipAddress.startsWith('192.168.43.') ||
        ipAddress.startsWith('192.168.137.')) {
      score += 80;
    } else if (ipAddress.startsWith('192.168.')) {
      score += 60;
    } else if (ipAddress.startsWith('10.')) {
      score += 40;
    } else if (_isPrivate172(ipAddress)) {
      score += 30;
    }

    if (lowerName.contains('wi-fi') ||
        lowerName.contains('wifi') ||
        lowerName.contains('wlan') ||
        lowerName.contains('wireless')) {
      score += 35;
    }

    return NetworkInterfaceCandidate(
      name: interfaceName,
      ip: ipAddress,
      broadcastIp: computeSubnetBroadcast(ipAddress),
      score: score,
      isVirtual: isVirtual,
      isUsbTethering: isUsbTethering,
    );
  }

  /// Computes `/24` directed broadcast address (`a.b.c.255`) for an IPv4 address.
  static String computeSubnetBroadcast(String ipAddress) {
    final parts = ipAddress.split('.');
    if (parts.length != 4) return '255.255.255.255';
    return '${parts[0]}.${parts[1]}.${parts[2]}.255';
  }

  /// Queries OS IPv4 interfaces and returns candidates sorted highest-priority first.
  static Future<List<NetworkInterfaceCandidate>> resolveInterfaces({
    String? preferredAdapterIp,
  }) async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );

    final candidates = <NetworkInterfaceCandidate>[];
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (addr.type != InternetAddressType.IPv4 || addr.isLoopback) continue;
        final candidate = scoreCandidate(iface.name, addr.address);
        if (preferredAdapterIp != null &&
            preferredAdapterIp == candidate.ip) {
          candidates.add(
            NetworkInterfaceCandidate(
              name: candidate.name,
              ip: candidate.ip,
              broadcastIp: candidate.broadcastIp,
              score: candidate.score + 5000,
              isVirtual: candidate.isVirtual,
              isUsbTethering: candidate.isUsbTethering,
            ),
          );
        } else {
          candidates.add(candidate);
        }
      }
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates;
  }

  static bool _isPrivate172(String ip) {
    if (!ip.startsWith('172.')) return false;
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final second = int.tryParse(parts[1]) ?? -1;
    return second >= 16 && second <= 31;
  }
}
