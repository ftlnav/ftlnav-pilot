import 'dart:io';
import 'package:flutter/material.dart';

import '../android_vpn_bridge.dart';
import '../pilot_controller.dart';
import '../widgets/sparkline_card.dart';

class ProfilesPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const ProfilesPage({super.key, required this.palette, required this.ctrl});

  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  final _pairInputCtrl = TextEditingController();
  final _pairKeyCtrl = TextEditingController();
  final _pairLabelCtrl = TextEditingController();

  int _importTab = 0; // 0 URL, 1 URI, 2 YAML
  final _impNameCtrl = TextEditingController();
  final _impBodyCtrl = TextEditingController();

  @override
  void dispose() {
    _pairInputCtrl.dispose();
    _pairKeyCtrl.dispose();
    _pairLabelCtrl.dispose();
    _impNameCtrl.dispose();
    _impBodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanQrAndRoute() async {
    final raw = await AndroidVpnBridge.scanQrCode();
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    final trimmed = raw.trim();
    setState(() {
      if (trimmed.startsWith('{') || trimmed.contains('/pair#')) {
        _pairInputCtrl.text = trimmed;
      } else if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        _importTab = 0;
        if (_impNameCtrl.text.trim().isEmpty) {
          _impNameCtrl.text = 'FTLNAV-QR';
        }
        _impBodyCtrl.text = trimmed;
      } else if (trimmed.contains('hysteria2://') ||
          trimmed.contains('hy2://') ||
          trimmed.contains('vless://')) {
        _importTab = 1;
        if (_impNameCtrl.text.trim().isEmpty) {
          _impNameCtrl.text = 'FTLNAV-Node';
        }
        _impBodyCtrl.text = trimmed;
      } else {
        _pairInputCtrl.text = trimmed;
      }
    });
    widget.ctrl.infoMessage = widget.ctrl.isZh
        ? '已识别二维码内容并自动填入对应表单，请核对后点击提交'
        : 'QR decoded and populated into the matching form';
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    widget.ctrl.notifyListeners();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final ov = ctrl.overview;
    final isZh = ctrl.isZh;
    final profiles = ov?.profiles ?? const [];
    final pendings = ov?.pendingPairings ?? const [];

    final pairingCard = BentoCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_rounded, size: 16, color: p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isZh ? 'FTL Hub 原生配对 (native-pairing-v1)' : 'FTL Hub Native Pairing v1',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
                ),
              ),
              if (Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: _scanQrAndRoute,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 15),
                  label: Text(isZh ? '扫码' : 'Scan QR'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _field(p, _pairInputCtrl, isZh ? '粘贴 <origin>/pair#... 或 .ftlnav-pair JSON' : 'Paste carrier or .ftlnav-pair JSON', maxLines: 2),
          const SizedBox(height: 8),
          _field(p, _pairKeyCtrl, isZh ? 'Hub Ed25519 固定公钥（.ftlnav-pair 可留空）' : 'Hub Ed25519 Verify Key (optional for bundle)'),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: ctrl.busy || _pairInputCtrl.text.trim().isEmpty
                ? null
                : () => ctrl.runAction(() async {
                      await ctrl.client.pairBegin(_pairInputCtrl.text, hubVerifyKey: _pairKeyCtrl.text);
                      _pairInputCtrl.clear();
                    }),
            icon: const Icon(Icons.link_rounded, size: 15),
            label: Text(isZh ? '发起加密配对请求' : 'Begin Pairing'),
          ),
          for (final pend in pendings) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: p.accent),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${pend.hubOrigin} · ${pend.scopeCount} endpoints',
                      style: TextStyle(fontSize: 12, color: p.text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(
                    pend.comparisonCode,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 6,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _field(p, _pairLabelCtrl, isZh ? '备注名称（可选）' : 'Label (optional)'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: p.accent),
                        onPressed: ctrl.busy
                            ? null
                            : () => ctrl.runAction(
                                  () => ctrl.client.pairFinish(pend.pendingId, label: _pairLabelCtrl.text),
                                  okNote: isZh ? '配对完成并同步配置' : 'Paired & synced',
                                ),
                        child: Text(isZh ? '已在 Hub 批准，完成配对' : 'Finish Pairing'),
                      ),
                      OutlinedButton(
                        onPressed: ctrl.busy
                            ? null
                            : () => ctrl.runAction(() => ctrl.client.pairCancel(pend.pendingId)),
                        child: Text(isZh ? '取消' : 'Cancel'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final importCard = BentoCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.download_rounded, size: 16, color: p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isZh ? '标准订阅 / 单节点 / 本地 YAML 导入' : 'Import Subscription / URI / YAML',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
                ),
              ),
              if (Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: _scanQrAndRoute,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 15),
                  label: Text(isZh ? '扫码导入' : 'Scan QR'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tab in [(0, 'Clash HTTPS'), (1, 'hysteria2 / vless'), (2, isZh ? '本地 YAML' : 'Local YAML')])
                ChoiceChip(
                  label: Text(tab.$2, style: const TextStyle(fontSize: 12)),
                  selected: _importTab == tab.$1,
                  onSelected: (_) => setState(() => _importTab = tab.$1),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _field(p, _impNameCtrl, isZh ? '配置名称 (如 FTLNAV)' : 'Profile Name'),
          const SizedBox(height: 8),
          _field(
            p,
            _impBodyCtrl,
            _importTab == 0
                ? 'https://...'
                : _importTab == 1
                    ? 'hysteria2://... / vless://...'
                    : 'proxies:\n  - ...',
            maxLines: 3,
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: ctrl.busy
                ? null
                : () {
                    final n = _impNameCtrl.text.trim();
                    final v = _impBodyCtrl.text.trim();
                    if (n.isEmpty || v.isEmpty) return;
                    ctrl.runAction(() async {
                      if (_importTab == 0) {
                        await ctrl.client.importUrl(n, v);
                      } else if (_importTab == 1) {
                        await ctrl.client.importUris(n, v);
                      } else {
                        await ctrl.client.importYaml(n, v);
                      }
                      _impNameCtrl.clear();
                      _impBodyCtrl.clear();
                    }, okNote: isZh ? '已导入 $n' : 'Imported $n');
                  },
            icon: const Icon(Icons.add_rounded, size: 15),
            label: Text(isZh ? '导入配置' : 'Import'),
          ),
        ],
      ),
    );

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (_, c) {
              if (c.maxWidth >= 740) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: pairingCard),
                    const SizedBox(width: 12),
                    Expanded(child: importCard),
                  ],
                );
              }
              return Column(
                children: [
                  pairingCard,
                  const SizedBox(height: 12),
                  importCard,
                ],
              );
            },
          ),
          const SizedBox(height: 12),

          // Saved Profiles List
          BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${isZh ? '已保存配置' : 'Saved Profiles'} (${profiles.length})',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
                ),
                const SizedBox(height: 10),
                if (profiles.isEmpty)
                  Text(isZh ? '暂无配置，请通过上方配对或导入。' : 'No saved profiles yet.',
                      style: TextStyle(color: p.muted, fontSize: 12.5))
                else
                  for (final prof in profiles)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: prof.active ? p.accentSoft : p.surfaceAlt,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: prof.active ? p.accent : p.border),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            prof.active ? Icons.check_circle_rounded : Icons.description_outlined,
                            size: 18,
                            color: prof.active ? p.accent : p.muted,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(prof.name, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text)),
                                Text(
                                  '${prof.kind} · rev #${prof.revision} · ${prof.groupCount} groups · ${prof.proxyCount} proxies · ${prof.ruleCount} rules',
                                  style: TextStyle(fontSize: 11.5, color: p.muted),
                                ),
                              ],
                            ),
                          ),
                          if (!prof.active)
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: p.accent),
                              onPressed: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.activateProfile(prof.id)),
                              child: Text(isZh ? '启用' : 'Activate'),
                            ),
                          if (prof.kind == 'paired_hub' || prof.kind == 'clash_subscription_url') ...[
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.syncProfile(prof.id)),
                              icon: const Icon(Icons.sync_rounded, size: 14),
                              label: Text(isZh ? '热同步' : 'Sync'),
                            ),
                          ],
                          const SizedBox(width: 8),
                          IconButton(
                            icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.danger),
                            onPressed: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.deleteProfile(prof.id)),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(PilotPalette p, TextEditingController c, String hint, {int maxLines = 1}) {
    return TextField(
      controller: c,
      maxLines: maxLines,
      onChanged: (_) => setState(() {}),
      style: TextStyle(fontSize: 12.5, color: p.text),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: p.muted),
        filled: true,
        fillColor: p.surfaceAlt,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: p.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: p.border)),
      ),
    );
  }
}
