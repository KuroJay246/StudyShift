import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../data/preferences_repository.dart';
import '../../platform/app_version_bridge.dart';
import '../../platform/studyshift_website_bridge.dart';
import '../widgets/privacy_information_dialog.dart';
import '../widgets/shift_brand_mark.dart';
import '../widgets/settings_list.dart';

class AboutPage extends ConsumerStatefulWidget {
  const AboutPage({
    super.key,
    this.versionBridge = const AppVersionBridge(),
    this.websiteBridge,
  });

  final AppVersionBridge versionBridge;
  final StudyShiftWebsiteBridge? websiteBridge;

  @override
  ConsumerState<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<AboutPage> {
  late final Future<InstalledAppVersion> _version = widget.versionBridge
      .readInstalledVersion();

  @override
  Widget build(BuildContext context) {
    final accentTheme =
        ref.watch(appPreferencesProvider).value?.accentTheme ??
        AccentTheme.studyShiftBlue;
    return Scaffold(
      appBar: AppBar(title: const Text('About StudyShift')),
      body: SettingsList(
        children: [
          Center(
            child: StudyShiftBrandMark(size: 56, accentTheme: accentTheme),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 4),
            child: Center(child: StudyShiftWordmark()),
          ),
          const SizedBox(height: 8),
          FutureBuilder<InstalledAppVersion>(
            future: _version,
            builder: (context, snapshot) {
              final label = switch (snapshot.connectionState) {
                ConnectionState.waiting => 'Checking…',
                _ when snapshot.hasError => 'Unavailable',
                _ => snapshot.requireData.name,
              };
              final releaseChannel = snapshot.data?.releaseChannel;
              // Keep test builds identifiable at a glance. On the official
              // release, show the support details only when requested.
              if (releaseChannel == 'Stable') {
                return ExpansionTile(
                  tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('Installed version'),
                  subtitle: Text(label),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  childrenPadding: const EdgeInsetsDirectional.fromSTEB(
                    44,
                    0,
                    4,
                    12,
                  ),
                  children: [
                    Text(
                      '$releaseChannel · Build ${snapshot.requireData.code}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  ListTile(
                    minTileHeight: 64,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('Installed version'),
                    subtitle: Text(label),
                  ),
                  if (releaseChannel != null) ...[
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      minTileHeight: 56,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: const Icon(Icons.sell_outlined),
                      title: const Text('Release channel'),
                      subtitle: Text(releaseChannel),
                    ),
                  ],
                ],
              );
            },
          ),
          const Divider(height: 1, indent: 56),
          SettingsNavigationRow(
            icon: Icons.newspaper_outlined,
            title: 'What’s new',
            onTap: () => _openWebsite(StudyShiftWebsiteBridge.releaseNotesUri),
          ),
          const Divider(height: 1, indent: 56),
          SettingsActionRow(
            icon: Icons.article_outlined,
            title: 'Open source licenses',
            onTap: _showLicenses,
          ),
          const Divider(height: 1, indent: 56),
          SettingsNavigationRow(
            icon: Icons.policy_outlined,
            title: 'Privacy policy',
            onTap: () => showPrivacyInformationDialog(context),
          ),
          const Divider(height: 1, indent: 56),
          SettingsActionRow(
            icon: Icons.language_rounded,
            title: 'Official website',
            onTap: () => _openWebsite(StudyShiftWebsiteBridge.websiteUri),
          ),
        ],
      ),
    );
  }

  Future<void> _showLicenses() async {
    String? versionLabel;
    try {
      versionLabel = (await _version).label;
    } catch (_) {
      // License information remains available if package metadata is missing.
    }
    if (!mounted) return;
    showLicensePage(
      context: context,
      applicationName: 'StudyShift',
      applicationVersion: versionLabel,
    );
  }

  Future<void> _openWebsite(Uri uri) async {
    final opened = await (widget.websiteBridge ?? StudyShiftWebsiteBridge())
        .open(uri);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('The website could not be opened.')),
    );
  }
}
