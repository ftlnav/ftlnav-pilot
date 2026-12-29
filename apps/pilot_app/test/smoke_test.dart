import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ftlnav_pilot/main.dart';
import 'package:ftlnav_pilot/models.dart';
import 'package:ftlnav_pilot/pages/fleet_commander_page.dart';
import 'package:ftlnav_pilot/pages/proxies_page.dart';
import 'package:ftlnav_pilot/pages/secondary_pages.dart';
import 'package:ftlnav_pilot/pilot_controller.dart';
import 'package:ftlnav_pilot/widgets/geo_map_widget.dart';
import 'package:ftlnav_pilot/widgets/sparkline_card.dart';

PilotOverview _sampleOverview({String skin = 'command-deck', String themeMode = 'dark'}) {
  return PilotOverview.fromJson({
    'version': '0.2.0-alpha.1',
    'license': 'GPL-3.0-only',
    'storage_backend': 'Windows DPAPI',
    'data_dir': 'C:/Temp/PilotTest',
    'lan_ip': '192.168.31.205',
    'tun_admin_available': false,
    'wintun_present': true,
    'geoip_mmdb_loaded': true,
    'auto_start_enabled': false,
    'memory': {'app_bytes': 195000000, 'core_bytes': 48000000, 'total_bytes': 243000000},
    'service_probes': [
      {'id': 'google', 'name': 'Google', 'url': 'https://www.google.com/generate_204', 'pinned': true, 'ok': true, 'latency_ms': 185, 'checked_at': 1700000000},
      {'id': 'github', 'name': 'GitHub', 'url': 'https://github.com', 'pinned': true, 'ok': true, 'latency_ms': 240, 'checked_at': 1700000000},
    ],
    'service_probes_catalog': [
      {'id': 'google', 'name': 'Google', 'url': 'https://www.google.com/generate_204', 'pinned': true, 'enabled': true},
      {'id': 'github', 'name': 'GitHub', 'url': 'https://github.com', 'pinned': true, 'enabled': true},
      {'id': 'youtube', 'name': 'YouTube', 'url': 'https://www.youtube.com', 'pinned': true, 'enabled': true},
      {'id': 'chatgpt', 'name': 'ChatGPT', 'url': 'https://chatgpt.com', 'pinned': false, 'enabled': true},
    ],
    'service_probes_revision': 3,
    'service_probes_sync_status': 'synced_hub_rev_3',
    'engine': {
      'state': 'running',
      'engine_name': 'mihomo',
      'version': 'v1.19.36',
      'mixed_port': 17890,
      'allow_lan': true,
      'uptime_secs': 3661,
      'pid': 12345,
      'job_object_active': true,
    },
    'system_proxy': {'enabled_by_pilot': false, 'guarded_disabled': true},
    'settings': {
      'mixed_port': 17890,
      'routing_mode': 'rule',
      'system_proxy_auto': false,
      'allow_lan': true,
      'tun_enabled': false,
      'dns_capture': false,
      'auto_start': false,
      'close_to_tray': true,
      'exit_ip_mode': 'proxy',
      'skin': skin,
      'theme_mode': themeMode,
      'language': 'zh-CN',
      'delay_test_url': 'https://www.gstatic.com/generate_204',
      'poll_interval_ms': 1000,
    },
    'profiles': [],
    'pending_pairings': [],
    'telemetry': {
      'upload_bps': 12400,
      'download_bps': 94200,
      'peak_upload_bps': 48000,
      'peak_download_bps': 320000,
      'upload_total_bytes': 10485760,
      'download_total_bytes': 83886080,
      'series': [
        {'ts': 1, 'upload_bps': 1000, 'download_bps': 5000},
        {'ts': 2, 'upload_bps': 12400, 'download_bps': 94200},
      ],
      'active_connections': 4,
      'connections': [],
      'recent_requests': [],
      'dns_queries': [],
      'geo_map': {
        'nodes': [
          {'id': 'client-origin', 'label': 'Client', 'city': 'Beijing', 'lat': 39.9, 'lon': 116.4, 'disposition': 'DIRECT'},
          {'id': 'lax', 'label': 'LAX', 'city': 'Los Angeles', 'lat': 34.05, 'lon': -118.24, 'disposition': 'PROXY'},
        ],
        'arcs': [
          {'from_id': 'client-origin', 'to_id': 'lax', 'disposition': 'PROXY', 'active_connections': 4, 'total_bytes': 50000},
        ],
      },
    },
  });
}

void main() {
  testWidgets('Desktop 1340x860 renders all 4 skins cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(1340, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    for (final skin in ['command-deck', 'flight-hud', 'classic', 'minimal']) {
      final ctrl = PilotController()
        ..initializing = false
        ..overview = _sampleOverview(skin: skin);
      await tester.pumpWidget(PilotApp(controller: ctrl));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('FTL Nav Pilot'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Desktop skin $skin overflowed');
    }
  });

  testWidgets('Mobile 390x844 Android adaptive shell renders cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'command-deck');
    await tester.pumpWidget(PilotApp(controller: ctrl));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('FTL Nav Pilot'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GeoFlowMapWidget switches between 2D and 3D solar globe smoothly', (tester) async {
    final p = PilotPalette.resolve('flight-hud', 'dark', Brightness.dark);
    final ov = _sampleOverview(skin: 'flight-hud');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 520,
            height: 240,
            child: GeoFlowMapWidget(
              palette: p,
              nodes: ov.telemetry.geoNodes,
              arcs: ov.telemetry.geoArcs,
              isZh: true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('2D'), findsOneWidget);
    expect(find.text('3D'), findsOneWidget);
    await tester.tap(find.text('3D'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('BentoMagnetGrid supports drag-reorder, hide/restore, and compact 960x640 resize', (tester) async {
    tester.view.physicalSize = const Size(1340, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'command-deck');
    await tester.pumpWidget(PilotApp(controller: ctrl));
    await tester.pump(const Duration(milliseconds: 250));

    // Record initial X of upload vs download tiles
    final upBefore = tester.getTopLeft(find.byKey(const ValueKey('tile-upload')));
    final downBefore = tester.getTopLeft(find.byKey(const ValueKey('tile-download')));
    expect(upBefore.dx, lessThan(downBefore.dx));

    // Drag upload grip onto download tile and verify REAL-TIME live reflow BEFORE release!
    final grip = find.byKey(const ValueKey('grip-upload'));
    final target = find.byKey(const ValueKey('tile-download'));
    final gesture = await tester.startGesture(tester.getCenter(grip));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.moveTo(tester.getCenter(target));
    // Frame 1: apply _previewOrder & kick off AnimatedPositioned; Frame 2: advance 240ms glide!
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final upMidDrag = tester.getTopLeft(find.byKey(const ValueKey('tile-upload')));
    final downMidDrag = tester.getTopLeft(find.byKey(const ValueKey('tile-download')));
    expect(upMidDrag.dx, greaterThan(downMidDrag.dx), reason: 'Tiles must glide to live preview positions DURING drag before release');
    expect(find.textContaining('松手吸附此处'), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();

    final upAfter = tester.getTopLeft(find.byKey(const ValueKey('tile-upload')));
    final downAfter = tester.getTopLeft(find.byKey(const ValueKey('tile-download')));
    expect(upAfter.dx, greaterThan(downAfter.dx), reason: 'Swapped order must persist after release');
    expect(tester.takeException(), isNull);

    // Resize window down to compact 960x640 (6-col desktop) and verify drag-reorder STILL works!
    tester.view.physicalSize = const Size(960, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('grip-upload')), findsOneWidget);

    // Drag download back onto upload in narrow 960x640 6-col desktop mode!
    final upNarrowBefore = tester.getTopLeft(find.byKey(const ValueKey('tile-upload')));
    final downNarrowBefore = tester.getTopLeft(find.byKey(const ValueKey('tile-download')));
    expect(upNarrowBefore.dx, greaterThan(downNarrowBefore.dx));

    final narrowGrip = find.byKey(const ValueKey('grip-download'));
    final narrowTarget = find.byKey(const ValueKey('tile-upload'));
    final narrowGesture = await tester.startGesture(tester.getCenter(narrowGrip));
    await tester.pump(const Duration(milliseconds: 60));
    await narrowGesture.moveTo(tester.getCenter(narrowTarget));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final downNarrowMid = tester.getTopLeft(find.byKey(const ValueKey('tile-download')));
    final upNarrowMid = tester.getTopLeft(find.byKey(const ValueKey('tile-upload')));
    expect(downNarrowMid.dx, greaterThan(upNarrowMid.dx), reason: 'Real-time magnet drag MUST remain active at narrow 960x640 desktop widths');
    await narrowGesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('FleetCommanderPage renders authorized read-only snapshot & routing explain cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'flight-hud')
      ..fleetSnapshot = {
        'scope': 'hub_federated_proxy_only',
        'read_only': true,
        'excludes_client_direct': true,
        'fleet_observe_expires_at': '2027-01-05T00:00:00Z',
        'hub': {
          'name': 'Mos Eisley Hub',
          'product_version': '0.1.0-rc.20',
          'health': 'ready',
          'counts': {'subscriptions': 3},
        },
        'diagnostics': {'active_grants': 2, 'rules_status': 'ready'},
        'telemetry': {
          'upload_bps': 128000,
          'download_bps': 512000,
          'upload_bytes_24h': 4096000,
          'download_bytes_24h': 16384000,
        },
        'outposts': [
          {
            'outpost_id': 'op-1',
            'name': 'Bay 94 LAX',
            'status': 'active',
            'advertise_host': 'lax.example.invalid',
            'endpoint_count': 2,
            'healthy_endpoint_count': 2,
            'upload_bps': 128000,
            'download_bps': 512000,
            'upload_bytes_24h': 4096000,
            'download_bytes_24h': 16384000,
            'geo': {'lat': 34.05, 'lon': -118.24, 'country_code': 'US', 'city': 'Los Angeles'},
          },
        ],
        'endpoints': [],
        'alerts': [],
      }
      ..fleetExplainResult = {
        'target': 'github.com',
        'trace': {
          'policy': 'cn-whitelist-v1',
          'action': 'PROXY',
          'steps': [
            {'stage': 'overrides', 'matched': false, 'result': 'skip'},
            {'stage': 'gfw_set', 'matched': true, 'result': 'PROXY'},
          ],
        },
      };

    final p = PilotPalette.resolve('flight-hud', 'dark', Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FleetCommanderPage(palette: p, ctrl: ctrl),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('010-CMD · READ-ONLY'), findsOneWidget);
    expect(find.textContaining('Mos Eisley Hub'), findsOneWidget);
    expect(find.textContaining('Bay 94 LAX'), findsOneWidget);
    expect(find.textContaining('github.com'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('009-I ProxiesPage search, region filter & URLTest active leaf exit render cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'command-deck')
      ..proxies = const [
        ProxyNodeInfo(
          name: 'AUTO',
          proxyType: 'URLTest',
          now: 'Tokyo Edge 01',
          all: ['Tokyo Edge 01', 'LAX Bay 94'],
          alive: true,
          delayMs: 68,
        ),
        ProxyNodeInfo(
          name: 'PROXY',
          proxyType: 'Selector',
          now: 'AUTO',
          all: ['AUTO', 'Tokyo Edge 01', 'LAX Bay 94'],
          alive: true,
          delayMs: 68,
        ),
        ProxyNodeInfo(name: 'Tokyo Edge 01', proxyType: 'Hysteria2', all: [], alive: true, delayMs: 68),
        ProxyNodeInfo(name: 'LAX Bay 94', proxyType: 'Vless', all: [], alive: true, delayMs: 145),
      ];

    final p = PilotPalette.resolve('command-deck', 'dark', Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ProxiesPage(palette: p, ctrl: ctrl))),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Tokyo Edge 01'), findsWidgets);
    expect(find.textContaining('LAX Bay 94'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('009-I ToolsPage renders 30d Ledger, Overrides, Leak Check & 009-PKG Updater tabs cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'command-deck')
      ..ledgerSummary = {
        'window': 'today',
        'total_upload_bytes': 1048576,
        'total_download_bytes': 20971520,
        'proxy_bytes': 18000000,
        'direct_bytes': 4020096,
        'top_processes': [
          {'name': 'msedge.exe', 'upload_bytes': 512000, 'download_bytes': 12000000, 'total_bytes': 12512000},
        ],
        'top_nodes': [
          {'name': 'Bay 94 LAX', 'upload_bytes': 800000, 'download_bytes': 17200000, 'total_bytes': 18000000},
        ],
        'top_hosts': [
          {'name': 'github.com', 'upload_bytes': 200000, 'download_bytes': 8000000, 'total_bytes': 8200000},
        ],
        'hourly_series': [],
      }
      ..leakReport = {
        'overall_status': 'pass',
        'direct_ip': '198.51.100.10',
        'proxy_ip': '203.0.113.42',
        'checks': [
          {'id': 'exit_masking', 'title': 'Exit IP Masking', 'status': 'pass', 'detail': 'Masked cleanly'},
        ],
      }
      ..updateCheck = {
        'current_version': '0.3.0-beta.1',
        'latest_version': '0.3.0-beta.1',
        'update_available': false,
      };

    final p = PilotPalette.resolve('command-deck', 'dark', Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: ToolsPage(palette: p, ctrl: ctrl))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('30 天流量账本'));
    await tester.pumpAndSettle();
    expect(find.text('msedge.exe'), findsOneWidget);
    expect(find.text('Bay 94 LAX'), findsOneWidget);

    await tester.tap(find.textContaining('规则覆写'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Exit IP Masking'), findsOneWidget);
    expect(find.textContaining('已是最新版本'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('010-CMD Level 2 FleetCommanderPage renders audited remote command panel when authorized', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final ctrl = PilotController()
      ..initializing = false
      ..overview = _sampleOverview(skin: 'flight-hud')
      ..fleetSnapshot = {
        'scope': 'hub_federated_proxy_only',
        'read_only': false,
        'excludes_client_direct': true,
        'fleet_operate_authorized': true,
        'fleet_operate_expires_at': '2027-01-05T00:00:00Z',
        'fleet_operate_allowed_actions': ['subscription.edit', 'subscription.rotate_url', 'device.create'],
        'hub': {'name': 'Mos Eisley Hub', 'product_version': '0.1.0-rc.21', 'health': 'ready', 'counts': {'subscriptions': 1}},
        'diagnostics': {'active_grants': 1, 'rules_status': 'ready'},
        'telemetry': {'upload_bps': 0, 'download_bps': 0, 'upload_bytes_24h': 0, 'download_bytes_24h': 0},
        'outposts': [],
        'endpoints': [],
        'alerts': [],
        'subscriptions': [
          {'id': 'sub-1', 'user_name': 'Jerry', 'device_name': 'ZenBook Duo', 'status': 'active', 'policy': 'cn-whitelist-v1', 'routing_mode': 'client_selectable', 'effective_group_naming_preset': 'star_wars'},
        ],
        'devices': [
          {'id': 'dev-1', 'name': 'ZenBook Duo', 'enabled': true},
        ],
      };

    final p = PilotPalette.resolve('flight-hud', 'dark', Brightness.dark);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: FleetCommanderPage(palette: p, ctrl: ctrl))),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Level 2'), findsWidgets);
    expect(find.textContaining('ZenBook Duo'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
