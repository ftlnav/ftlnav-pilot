// Strongly-typed Dart models mirroring ftlnav-pilot-core JSON responses.

class EngineStatus {
  final String state; // stopped | starting | running | error
  final String engineName;
  final String? binaryPath;
  final String? version;
  final int mixedPort;
  final bool allowLan;
  final int uptimeSecs;
  final String? controllerAddr;
  final int? pid;
  final bool jobObjectActive;
  final String? lastError;

  const EngineStatus({
    required this.state,
    required this.engineName,
    this.binaryPath,
    this.version,
    required this.mixedPort,
    required this.allowLan,
    required this.uptimeSecs,
    this.controllerAddr,
    this.pid,
    required this.jobObjectActive,
    this.lastError,
  });

  bool get isRunning => state == 'running';

  factory EngineStatus.fromJson(Map<String, dynamic> j) => EngineStatus(
        state: (j['state'] ?? 'stopped') as String,
        engineName: (j['engine_name'] ?? 'mihomo') as String,
        binaryPath: j['binary_path'] as String?,
        version: j['version'] as String?,
        mixedPort: (j['mixed_port'] ?? 17890) as int,
        allowLan: (j['allow_lan'] ?? false) as bool,
        uptimeSecs: (j['uptime_secs'] ?? 0) as int,
        controllerAddr: j['controller_addr'] as String?,
        pid: j['pid'] as int?,
        jobObjectActive: (j['job_object_active'] ?? false) as bool,
        lastError: j['last_error'] as String?,
      );
}

class SystemProxyStatus {
  final bool enabledByPilot;
  final bool guardedDisabled;
  final String? activeEndpoint;

  const SystemProxyStatus({
    required this.enabledByPilot,
    required this.guardedDisabled,
    this.activeEndpoint,
  });

  factory SystemProxyStatus.fromJson(Map<String, dynamic> j) => SystemProxyStatus(
        enabledByPilot: (j['enabled_by_pilot'] ?? false) as bool,
        guardedDisabled: (j['guarded_disabled'] ?? false) as bool,
        activeEndpoint: j['active_endpoint'] as String?,
      );
}

class MemorySplit {
  final int appBytes;
  final int coreBytes;
  final int totalBytes;

  const MemorySplit({
    required this.appBytes,
    required this.coreBytes,
    required this.totalBytes,
  });

  factory MemorySplit.fromJson(Map<String, dynamic> j) => MemorySplit(
        appBytes: (j['app_bytes'] ?? 0) as int,
        coreBytes: (j['core_bytes'] ?? 0) as int,
        totalBytes: (j['total_bytes'] ?? 0) as int,
      );
}

class ExitIpInfo {
  final String? ip;
  final String? countryCode;
  final String? country;
  final String? city;
  final String? org;
  final String? asnType;
  final String? quality;
  final String mode;
  final int checkedAt;
  final String? error;

  const ExitIpInfo({
    this.ip,
    this.countryCode,
    this.country,
    this.city,
    this.org,
    this.asnType,
    this.quality,
    required this.mode,
    required this.checkedAt,
    this.error,
  });

  factory ExitIpInfo.fromJson(Map<String, dynamic> j) => ExitIpInfo(
        ip: j['ip'] as String?,
        countryCode: j['country_code'] as String?,
        country: j['country'] as String?,
        city: j['city'] as String?,
        org: j['org'] as String?,
        asnType: j['asn_type'] as String?,
        quality: j['quality'] as String?,
        mode: (j['mode'] ?? 'proxy') as String,
        checkedAt: (j['checked_at'] ?? 0) as int,
        error: j['error'] as String?,
      );
}

class ServiceProbeEntry {
  final String id;
  final String name;
  final String url;
  final String? iconKey;
  final bool pinned;
  final bool enabled;

  const ServiceProbeEntry({
    required this.id,
    required this.name,
    required this.url,
    this.iconKey,
    required this.pinned,
    required this.enabled,
  });

  ServiceProbeEntry copyWith({
    String? id,
    String? name,
    String? url,
    String? iconKey,
    bool? pinned,
    bool? enabled,
  }) =>
      ServiceProbeEntry(
        id: id ?? this.id,
        name: name ?? this.name,
        url: url ?? this.url,
        iconKey: iconKey ?? this.iconKey,
        pinned: pinned ?? this.pinned,
        enabled: enabled ?? this.enabled,
      );

  factory ServiceProbeEntry.fromJson(Map<String, dynamic> j) => ServiceProbeEntry(
        id: (j['id'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        url: (j['url'] ?? '') as String,
        iconKey: j['icon_key'] as String?,
        pinned: (j['pinned'] ?? false) as bool,
        enabled: (j['enabled'] ?? true) as bool,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'url': url,
        if (iconKey != null && iconKey!.isNotEmpty) 'icon_key': iconKey,
        'pinned': pinned,
        'enabled': enabled,
      };
}

class ServiceProbeResult {
  final String id;
  final String name;
  final String url;
  final String? iconKey;
  final bool pinned;
  final bool ok;
  final int? latencyMs;
  final int? statusCode;
  final String? exitIp;
  final String? exitCountry;
  final String? error;
  final int checkedAt;

  const ServiceProbeResult({
    required this.id,
    required this.name,
    required this.url,
    this.iconKey,
    required this.pinned,
    required this.ok,
    this.latencyMs,
    this.statusCode,
    this.exitIp,
    this.exitCountry,
    this.error,
    required this.checkedAt,
  });

  factory ServiceProbeResult.fromJson(Map<String, dynamic> j) => ServiceProbeResult(
        id: (j['id'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        url: (j['url'] ?? '') as String,
        iconKey: j['icon_key'] as String?,
        pinned: (j['pinned'] ?? false) as bool,
        ok: (j['ok'] ?? false) as bool,
        latencyMs: j['latency_ms'] as int?,
        statusCode: j['status_code'] as int?,
        exitIp: j['exit_ip'] as String?,
        exitCountry: j['exit_country'] as String?,
        error: j['error'] as String?,
        checkedAt: (j['checked_at'] ?? 0) as int,
      );
}

class PilotSettings {
  final int mixedPort;
  final String routingMode;
  final bool systemProxyAuto;
  final bool allowLan;
  final bool tunEnabled;
  final bool dnsCapture;
  final bool autoStart;
  final bool closeToTray;
  final List<String>? dashboardLayout;
  final List<String> hiddenCards;
  final String? geoipMmdbPath;
  final String exitIpMode;
  final String? mihomoBinaryPath;
  final String skin;
  final String themeMode;
  final String language;
  final String delayTestUrl;
  final int pollIntervalMs;
  final String androidPerAppMode;
  final List<String> androidPerAppPackages;
  final bool androidIpv6Enabled;
  final List<String> customRuleOverrides;
  final bool startMinimized;
  final bool privacyMask;
  final bool tunKillSwitch;
  final bool globalHotkeysEnabled;
  final String? updateChannelUrl;
  final int pilotPrefsRevision;
  final Map<String, dynamic> raw;

  const PilotSettings({
    required this.mixedPort,
    required this.routingMode,
    required this.systemProxyAuto,
    required this.allowLan,
    required this.tunEnabled,
    required this.dnsCapture,
    required this.autoStart,
    required this.closeToTray,
    this.dashboardLayout,
    this.hiddenCards = const [],
    this.geoipMmdbPath,
    required this.exitIpMode,
    this.mihomoBinaryPath,
    required this.skin,
    required this.themeMode,
    required this.language,
    required this.delayTestUrl,
    required this.pollIntervalMs,
    this.androidPerAppMode = 'all',
    this.androidPerAppPackages = const [],
    this.androidIpv6Enabled = false,
    this.customRuleOverrides = const [],
    this.startMinimized = false,
    this.privacyMask = false,
    this.tunKillSwitch = false,
    this.globalHotkeysEnabled = true,
    this.updateChannelUrl,
    this.pilotPrefsRevision = 0,
    required this.raw,
  });

  factory PilotSettings.fromJson(Map<String, dynamic> j) => PilotSettings(
        mixedPort: (j['mixed_port'] ?? 17890) as int,
        routingMode: (j['routing_mode'] ?? 'rule') as String,
        systemProxyAuto: (j['system_proxy_auto'] ?? false) as bool,
        allowLan: (j['allow_lan'] ?? false) as bool,
        tunEnabled: (j['tun_enabled'] ?? false) as bool,
        dnsCapture: (j['dns_capture'] ?? false) as bool,
        autoStart: (j['auto_start'] ?? false) as bool,
        closeToTray: (j['close_to_tray'] ?? true) as bool,
        dashboardLayout: (j['dashboard_layout'] as List?)?.map((e) => e.toString()).toList(),
        hiddenCards: ((j['hidden_cards'] as List?) ?? const []).map((e) => e.toString()).toList(),
        geoipMmdbPath: j['geoip_mmdb_path'] as String?,
        exitIpMode: (j['exit_ip_mode'] ?? 'proxy') as String,
        mihomoBinaryPath: j['mihomo_binary_path'] as String?,
        skin: (j['skin'] ?? 'command-deck') as String,
        themeMode: (j['theme_mode'] ?? 'dark') as String,
        language: (j['language'] ?? 'zh-CN') as String,
        delayTestUrl: (j['delay_test_url'] ?? 'https://www.gstatic.com/generate_204') as String,
        pollIntervalMs: (j['poll_interval_ms'] ?? 1000) as int,
        androidPerAppMode: (j['android_per_app_mode'] ?? 'all') as String,
        androidPerAppPackages:
            ((j['android_per_app_packages'] as List?) ?? const []).map((e) => e.toString()).toList(),
        androidIpv6Enabled: (j['android_ipv6_enabled'] ?? false) as bool,
        customRuleOverrides:
            ((j['custom_rule_overrides'] as List?) ?? const []).map((e) => e.toString()).toList(),
        startMinimized: (j['start_minimized'] ?? false) as bool,
        privacyMask: (j['privacy_mask'] ?? false) as bool,
        tunKillSwitch: (j['tun_kill_switch'] ?? false) as bool,
        globalHotkeysEnabled: (j['global_hotkeys_enabled'] ?? true) as bool,
        updateChannelUrl: j['update_channel_url'] as String?,
        pilotPrefsRevision: (j['pilot_prefs_revision'] ?? 0) as int,
        raw: Map<String, dynamic>.from(j),
      );

  Map<String, dynamic> toJsonWith({
    int? mixedPort,
    String? routingMode,
    bool? allowLan,
    bool? tunEnabled,
    bool? dnsCapture,
    bool? autoStart,
    bool? closeToTray,
    List<String>? dashboardLayout,
    bool clearDashboardLayout = false,
    List<String>? hiddenCards,
    String? geoipMmdbPath,
    bool clearGeoip = false,
    String? mihomoBinaryPath,
    bool clearMihomo = false,
    String? skin,
    String? themeMode,
    String? language,
    String? androidPerAppMode,
    List<String>? androidPerAppPackages,
    bool? androidIpv6Enabled,
    List<String>? customRuleOverrides,
    bool? startMinimized,
    bool? privacyMask,
    bool? tunKillSwitch,
    bool? globalHotkeysEnabled,
    String? updateChannelUrl,
    bool clearUpdateUrl = false,
  }) {
    final m = Map<String, dynamic>.from(raw);
    m['mixed_port'] = mixedPort ?? this.mixedPort;
    m['routing_mode'] = routingMode ?? this.routingMode;
    m['allow_lan'] = allowLan ?? this.allowLan;
    m['tun_enabled'] = tunEnabled ?? this.tunEnabled;
    m['dns_capture'] = dnsCapture ?? this.dnsCapture;
    m['auto_start'] = autoStart ?? this.autoStart;
    m['close_to_tray'] = closeToTray ?? this.closeToTray;
    m['dashboard_layout'] = clearDashboardLayout ? null : (dashboardLayout ?? this.dashboardLayout);
    m['hidden_cards'] = hiddenCards ?? this.hiddenCards;
    m['geoip_mmdb_path'] = clearGeoip ? null : (geoipMmdbPath ?? this.geoipMmdbPath);
    m['mihomo_binary_path'] = clearMihomo ? null : (mihomoBinaryPath ?? this.mihomoBinaryPath);
    m['skin'] = skin ?? this.skin;
    m['theme_mode'] = themeMode ?? this.themeMode;
    m['language'] = language ?? this.language;
    m['android_per_app_mode'] = androidPerAppMode ?? this.androidPerAppMode;
    m['android_per_app_packages'] = androidPerAppPackages ?? this.androidPerAppPackages;
    m['android_ipv6_enabled'] = androidIpv6Enabled ?? this.androidIpv6Enabled;
    m['custom_rule_overrides'] = customRuleOverrides ?? this.customRuleOverrides;
    m['start_minimized'] = startMinimized ?? this.startMinimized;
    m['privacy_mask'] = privacyMask ?? this.privacyMask;
    m['tun_kill_switch'] = tunKillSwitch ?? this.tunKillSwitch;
    m['global_hotkeys_enabled'] = globalHotkeysEnabled ?? this.globalHotkeysEnabled;
    m['update_channel_url'] = clearUpdateUrl ? null : (updateChannelUrl ?? this.updateChannelUrl);
    return m;
  }
}

class ProfileEntry {
  final String id;
  final String name;
  final String kind;
  final bool active;
  final int updatedAt;
  final String? routingMode;
  final String? groupNamingPreset;
  final int proxyCount;
  final int groupCount;
  final int ruleCount;
  final int revision;
  final String? hubOrigin;
  final String? hubFingerprint;
  final bool fleetObserveAuthorized;
  final int? fleetObserveExpiresAt;
  final bool fleetOperateAuthorized;
  final int? fleetOperateExpiresAt;

  const ProfileEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.active,
    required this.updatedAt,
    this.routingMode,
    this.groupNamingPreset,
    required this.proxyCount,
    required this.groupCount,
    required this.ruleCount,
    required this.revision,
    this.hubOrigin,
    this.hubFingerprint,
    this.fleetObserveAuthorized = false,
    this.fleetObserveExpiresAt,
    this.fleetOperateAuthorized = false,
    this.fleetOperateExpiresAt,
  });

  factory ProfileEntry.fromJson(Map<String, dynamic> j) {
    final hub = j['paired_hub'] as Map<String, dynamic>?;
    return ProfileEntry(
      id: (j['id'] ?? '') as String,
      name: (j['name'] ?? '') as String,
      kind: (j['kind'] ?? 'local_yaml') as String,
      active: (j['active'] ?? false) as bool,
      updatedAt: (j['updated_at'] ?? 0) as int,
      routingMode: j['routing_mode'] as String?,
      groupNamingPreset: j['group_naming_preset'] as String?,
      proxyCount: (j['proxy_count'] ?? 0) as int,
      groupCount: (j['group_count'] ?? 0) as int,
      ruleCount: (j['rule_count'] ?? 0) as int,
      revision: (j['revision'] ?? 1) as int,
      hubOrigin: hub?['hub_origin'] as String?,
      hubFingerprint: hub?['hub_key_fingerprint'] as String?,
      fleetObserveAuthorized: (hub?['fleet_observe_authorized'] ?? false) as bool,
      fleetObserveExpiresAt: hub?['fleet_observe_expires_at'] as int?,
      fleetOperateAuthorized: (hub?['fleet_operate_authorized'] ?? false) as bool,
      fleetOperateExpiresAt: hub?['fleet_operate_expires_at'] as int?,
    );
  }
}

class PendingPairingSummary {
  final String pendingId;
  final String hubOrigin;
  final String hubKeyFingerprint;
  final String deviceKeyFingerprint;
  final String comparisonCode;
  final int scopeCount;

  const PendingPairingSummary({
    required this.pendingId,
    required this.hubOrigin,
    required this.hubKeyFingerprint,
    required this.deviceKeyFingerprint,
    required this.comparisonCode,
    required this.scopeCount,
  });

  factory PendingPairingSummary.fromJson(Map<String, dynamic> j) => PendingPairingSummary(
        pendingId: (j['pending_id'] ?? '') as String,
        hubOrigin: (j['hub_origin'] ?? '') as String,
        hubKeyFingerprint: (j['hub_key_fingerprint'] ?? '') as String,
        deviceKeyFingerprint: (j['device_key_fingerprint'] ?? '') as String,
        comparisonCode: (j['comparison_code'] ?? '') as String,
        scopeCount: (j['scope_count'] ?? 0) as int,
      );
}

class GeoPoint {
  final String id;
  final String label;
  final String countryCode;
  final String city;
  final double lat;
  final double lon;

  const GeoPoint({
    required this.id,
    required this.label,
    required this.countryCode,
    required this.city,
    required this.lat,
    required this.lon,
  });

  factory GeoPoint.fromJson(Map<String, dynamic> j) => GeoPoint(
        id: (j['id'] ?? '') as String,
        label: (j['label'] ?? '') as String,
        countryCode: (j['country_code'] ?? '') as String,
        city: (j['city'] ?? '') as String,
        lat: ((j['lat'] ?? 0) as num).toDouble(),
        lon: ((j['lon'] ?? 0) as num).toDouble(),
      );
}

class GeoMapArc {
  final String id;
  final String fromId;
  final String toId;
  final String disposition;
  final int bytes;
  final int activeConnections;
  final String label;

  const GeoMapArc({
    required this.id,
    required this.fromId,
    required this.toId,
    required this.disposition,
    required this.bytes,
    required this.activeConnections,
    required this.label,
  });

  factory GeoMapArc.fromJson(Map<String, dynamic> j) => GeoMapArc(
        id: (j['id'] ?? '') as String,
        fromId: (j['from_id'] ?? '') as String,
        toId: (j['to_id'] ?? '') as String,
        disposition: (j['disposition'] ?? 'DIRECT') as String,
        bytes: (j['bytes'] ?? 0) as int,
        activeConnections: (j['active_connections'] ?? 0) as int,
        label: (j['label'] ?? '') as String,
      );
}

class ConnectionRecord {
  final String id;
  final String host;
  final String destinationPort;
  final String network;
  final String processName;
  final String rule;
  final String exitNode;
  final String disposition;
  final int uploadBytes;
  final int downloadBytes;
  final int durationSecs;
  final bool active;

  const ConnectionRecord({
    required this.id,
    required this.host,
    required this.destinationPort,
    required this.network,
    required this.processName,
    required this.rule,
    required this.exitNode,
    required this.disposition,
    required this.uploadBytes,
    required this.downloadBytes,
    required this.durationSecs,
    required this.active,
  });

  factory ConnectionRecord.fromJson(Map<String, dynamic> j) => ConnectionRecord(
        id: (j['id'] ?? '') as String,
        host: (j['host'] ?? '') as String,
        destinationPort: (j['destination_port'] ?? '') as String,
        network: (j['network'] ?? 'TCP') as String,
        processName: (j['process_name'] ?? '') as String,
        rule: (j['rule'] ?? '') as String,
        exitNode: (j['exit_node'] ?? '') as String,
        disposition: (j['disposition'] ?? 'DIRECT') as String,
        uploadBytes: (j['upload_bytes'] ?? 0) as int,
        downloadBytes: (j['download_bytes'] ?? 0) as int,
        durationSecs: (j['duration_secs'] ?? 0) as int,
        active: (j['active'] ?? false) as bool,
      );
}

class DnsQueryRecord {
  final String id;
  final int ts;
  final String domain;
  final String qtype;
  final String answer;
  final String source;

  const DnsQueryRecord({
    required this.id,
    required this.ts,
    required this.domain,
    required this.qtype,
    required this.answer,
    required this.source,
  });

  factory DnsQueryRecord.fromJson(Map<String, dynamic> j) => DnsQueryRecord(
        id: (j['id'] ?? '') as String,
        ts: (j['ts'] ?? 0) as int,
        domain: (j['domain'] ?? '') as String,
        qtype: (j['qtype'] ?? 'A') as String,
        answer: (j['answer'] ?? '') as String,
        source: (j['source'] ?? '') as String,
      );
}

class RateSample {
  final int ts;
  final double uploadBps;
  final double downloadBps;

  const RateSample({
    required this.ts,
    required this.uploadBps,
    required this.downloadBps,
  });

  factory RateSample.fromJson(Map<String, dynamic> j) => RateSample(
        ts: (j['ts'] ?? 0) as int,
        uploadBps: ((j['upload_bps'] ?? 0) as num).toDouble(),
        downloadBps: ((j['download_bps'] ?? 0) as num).toDouble(),
      );
}

class TelemetrySnapshot {
  final double uploadBps;
  final double downloadBps;
  final double peakUploadBps;
  final double peakDownloadBps;
  final int uploadTotalBytes;
  final int downloadTotalBytes;
  final int activeConnections;
  final int tcpConnections;
  final int udpConnections;
  final int totalRequests;
  final int dnsQueriesTotal;
  final int proxyConns;
  final int directConns;
  final int rejectConns;
  final List<RateSample> series;
  final List<ConnectionRecord> connections;
  final List<ConnectionRecord> recentRequests;
  final List<DnsQueryRecord> dnsQueries;
  final GeoPoint? clientOrigin;
  final List<GeoPoint> geoNodes;
  final List<GeoMapArc> geoArcs;

  const TelemetrySnapshot({
    required this.uploadBps,
    required this.downloadBps,
    required this.peakUploadBps,
    required this.peakDownloadBps,
    required this.uploadTotalBytes,
    required this.downloadTotalBytes,
    required this.activeConnections,
    required this.tcpConnections,
    required this.udpConnections,
    required this.totalRequests,
    required this.dnsQueriesTotal,
    required this.proxyConns,
    required this.directConns,
    required this.rejectConns,
    required this.series,
    required this.connections,
    required this.recentRequests,
    required this.dnsQueries,
    this.clientOrigin,
    required this.geoNodes,
    required this.geoArcs,
  });

  factory TelemetrySnapshot.fromJson(Map<String, dynamic> j) {
    final totals = (j['totals'] as Map<String, dynamic>?) ?? const {};
    final gm = (j['geo_map'] as Map<String, dynamic>?) ?? const {};
    return TelemetrySnapshot(
      uploadBps: ((j['upload_bps'] ?? 0) as num).toDouble(),
      downloadBps: ((j['download_bps'] ?? 0) as num).toDouble(),
      peakUploadBps: ((j['peak_upload_bps'] ?? 0) as num).toDouble(),
      peakDownloadBps: ((j['peak_download_bps'] ?? 0) as num).toDouble(),
      uploadTotalBytes: (j['upload_total_bytes'] ?? 0) as int,
      downloadTotalBytes: (j['download_total_bytes'] ?? 0) as int,
      activeConnections: (j['active_connections'] ?? 0) as int,
      tcpConnections: (j['tcp_connections'] ?? 0) as int,
      udpConnections: (j['udp_connections'] ?? 0) as int,
      totalRequests: (j['total_requests'] ?? 0) as int,
      dnsQueriesTotal: (j['dns_queries_total'] ?? 0) as int,
      proxyConns: (totals['proxy_connections'] ?? 0) as int,
      directConns: (totals['direct_connections'] ?? 0) as int,
      rejectConns: (totals['reject_connections'] ?? 0) as int,
      series: ((j['series'] as List?) ?? const [])
          .map((e) => RateSample.fromJson(e as Map<String, dynamic>))
          .toList(),
      connections: ((j['connections'] as List?) ?? const [])
          .map((e) => ConnectionRecord.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentRequests: ((j['recent_requests'] as List?) ?? const [])
          .map((e) => ConnectionRecord.fromJson(e as Map<String, dynamic>))
          .toList(),
      dnsQueries: ((j['dns_queries'] as List?) ?? const [])
          .map((e) => DnsQueryRecord.fromJson(e as Map<String, dynamic>))
          .toList(),
      clientOrigin: gm['client_origin'] != null
          ? GeoPoint.fromJson(gm['client_origin'] as Map<String, dynamic>)
          : null,
      geoNodes: ((gm['nodes'] as List?) ?? const [])
          .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
          .toList(),
      geoArcs: ((gm['arcs'] as List?) ?? const [])
          .map((e) => GeoMapArc.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class PilotOverview {
  final String version;
  final String license;
  final String storageBackend;
  final String dataDir;
  final String? lanIp;
  final bool tunAdminAvailable;
  final bool wintunPresent;
  final bool geoipMmdbLoaded;
  final String? geoipMmdbPath;
  final bool autoStartEnabled;
  final MemorySplit memory;
  final ExitIpInfo? exitIp;
  final List<ServiceProbeResult> serviceProbes;
  final List<ServiceProbeEntry> serviceProbesCatalog;
  final int serviceProbesRevision;
  final String serviceProbesSyncStatus;
  final EngineStatus engine;
  final SystemProxyStatus systemProxy;
  final PilotSettings settings;
  final String? activeProfileId;
  final List<ProfileEntry> profiles;
  final List<PendingPairingSummary> pendingPairings;
  final TelemetrySnapshot telemetry;

  const PilotOverview({
    required this.version,
    required this.license,
    required this.storageBackend,
    required this.dataDir,
    this.lanIp,
    required this.tunAdminAvailable,
    required this.wintunPresent,
    required this.geoipMmdbLoaded,
    this.geoipMmdbPath,
    required this.autoStartEnabled,
    required this.memory,
    this.exitIp,
    required this.serviceProbes,
    required this.serviceProbesCatalog,
    required this.serviceProbesRevision,
    required this.serviceProbesSyncStatus,
    required this.engine,
    required this.systemProxy,
    required this.settings,
    this.activeProfileId,
    required this.profiles,
    required this.pendingPairings,
    required this.telemetry,
  });

  ProfileEntry? get activeProfile {
    for (final p in profiles) {
      if (p.active) return p;
    }
    return profiles.isNotEmpty ? profiles.first : null;
  }

  factory PilotOverview.fromJson(Map<String, dynamic> j) => PilotOverview(
        version: (j['version'] ?? '0.1.0-alpha.4') as String,
        license: (j['license'] ?? 'GPL-3.0-only') as String,
        storageBackend: (j['storage_backend'] ?? 'Windows DPAPI') as String,
        dataDir: (j['data_dir'] ?? '') as String,
        lanIp: j['lan_ip'] as String?,
        tunAdminAvailable: (j['tun_admin_available'] ?? false) as bool,
        wintunPresent: (j['wintun_present'] ?? false) as bool,
        geoipMmdbLoaded: (j['geoip_mmdb_loaded'] ?? false) as bool,
        geoipMmdbPath: j['geoip_mmdb_path'] as String?,
        autoStartEnabled: (j['auto_start_enabled'] ?? false) as bool,
        memory: MemorySplit.fromJson((j['memory'] as Map<String, dynamic>?) ?? const {}),
        exitIp: j['exit_ip'] != null ? ExitIpInfo.fromJson(j['exit_ip'] as Map<String, dynamic>) : null,
        serviceProbes: ((j['service_probes'] as List?) ?? const [])
            .map((e) => ServiceProbeResult.fromJson(e as Map<String, dynamic>))
            .toList(),
        serviceProbesCatalog: ((j['service_probes_catalog'] as List?) ?? const [])
            .map((e) => ServiceProbeEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        serviceProbesRevision: (j['service_probes_revision'] ?? 0) as int,
        serviceProbesSyncStatus: (j['service_probes_sync_status'] ?? 'local_default') as String,
        engine: EngineStatus.fromJson((j['engine'] as Map<String, dynamic>?) ?? const {}),
        systemProxy: SystemProxyStatus.fromJson((j['system_proxy'] as Map<String, dynamic>?) ?? const {}),
        settings: PilotSettings.fromJson((j['settings'] as Map<String, dynamic>?) ?? const {}),
        activeProfileId: j['active_profile_id'] as String?,
        profiles: ((j['profiles'] as List?) ?? const [])
            .map((e) => ProfileEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        pendingPairings: ((j['pending_pairings'] as List?) ?? const [])
            .map((e) => PendingPairingSummary.fromJson(e as Map<String, dynamic>))
            .toList(),
        telemetry: TelemetrySnapshot.fromJson((j['telemetry'] as Map<String, dynamic>?) ?? const {}),
      );
}

class ProxyNodeInfo {
  final String name;
  final String proxyType;
  final String? now;
  final List<String> all;
  final bool alive;
  final int? delayMs;
  final String? logicalSlot;

  const ProxyNodeInfo({
    required this.name,
    required this.proxyType,
    this.now,
    required this.all,
    required this.alive,
    this.delayMs,
    this.logicalSlot,
  });

  factory ProxyNodeInfo.fromJson(Map<String, dynamic> j) => ProxyNodeInfo(
        name: (j['name'] ?? '') as String,
        proxyType: (j['proxy_type'] ?? '') as String,
        now: j['now'] as String?,
        all: ((j['all'] as List?) ?? const []).map((e) => e.toString()).toList(),
        alive: (j['alive'] ?? true) as bool,
        delayMs: j['delay_ms'] as int?,
        logicalSlot: j['logical_slot'] as String?,
      );
}

class LogEntry {
  final int ts;
  final String level;
  final String component;
  final String message;

  const LogEntry({
    required this.ts,
    required this.level,
    required this.component,
    required this.message,
  });

  factory LogEntry.fromJson(Map<String, dynamic> j) => LogEntry(
        ts: (j['ts'] ?? 0) as int,
        level: (j['level'] ?? 'info') as String,
        component: (j['component'] ?? '') as String,
        message: (j['message'] ?? '') as String,
      );
}
