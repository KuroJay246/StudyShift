import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../application/usage_count.dart';
import '../../platform/secure_screen_bridge.dart';
import '../widgets/privacy_information_dialog.dart';
import '../widgets/settings_list.dart';
import 'app_diagnostics_page.dart';

class SecurityPrivacyPage extends ConsumerWidget {
  const SecurityPrivacyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferences = ref.watch(appPreferencesProvider);
    final secureScreenBridge = ref.watch(secureScreenBridgeProvider);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget settingsList({required List<Widget> children}) => Theme(
      data: theme.copyWith(
        listTileTheme: theme.listTileTheme.copyWith(
          horizontalTitleGap: 8,
          minLeadingWidth: 24,
          subtitleTextStyle: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurface,
            height: 1.4,
          ),
        ),
        switchTheme: theme.switchTheme.copyWith(
          thumbColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return null;
            return states.contains(WidgetState.selected)
                ? colors.onPrimary
                : colors.onSurface;
          }),
          trackColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return null;
            return states.contains(WidgetState.selected)
                ? colors.primary
                : colors.surfaceContainerHighest;
          }),
          trackOutlineColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return null;
            return states.contains(WidgetState.selected)
                ? Colors.transparent
                : colors.onSurfaceVariant;
          }),
        ),
      ),
      child: SettingsList(children: children),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Security & privacy')),
      body: preferences.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: TextButton(
            onPressed: () => ref.invalidate(appPreferencesProvider),
            child: const Text('Could not load privacy settings. Try again.'),
          ),
        ),
        data: (value) => settingsList(
          children: [
            SettingsSection(
              title: 'Security',
              children: [
                SwitchListTile(
                  key: const ValueKey('secureScreenSwitch'),
                  minTileHeight: 72,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  secondary: Icon(
                    Icons.screen_lock_portrait_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Secure screen'),
                  subtitle: Text(
                    secureScreenBridge.isAvailable
                        ? 'Hide StudyShift in screenshots and the app switcher. Home-screen widgets and notifications stay visible.'
                        : 'Available on Android devices.',
                  ),
                  value: value.secureScreenEnabled ?? false,
                  onChanged: secureScreenBridge.isAvailable
                      ? (enabled) => _setSecureScreen(
                          context,
                          ref,
                          secureScreenBridge,
                          enabled,
                        )
                      : null,
                ),
                const ListTile(
                  minTileHeight: 64,
                  contentPadding: EdgeInsets.symmetric(horizontal: 8),
                  leading: Icon(Icons.storage_outlined),
                  title: Text('On-device schedule storage'),
                  subtitle: Text(
                    'Your schedule is kept in this app on this device. Screen protection does not encrypt the database.',
                  ),
                ),
              ],
            ),
            SettingsSection(
              title: 'Privacy',
              children: [
                if (usageAvailable)
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    secondary: Icon(
                      Icons.insights_outlined,
                      color: colors.primary,
                    ),
                    title: const Text('Include this app in monthly counts'),
                    subtitle: const Text(
                      'Send a random code that changes each month. No names or schedule details. Turn off to stop future reports.',
                    ),
                    value: ref.watch(usageEnabledProvider).value ?? false,
                    onChanged: ref.watch(usageEnabledProvider).hasValue
                        ? (enabled) async {
                            try {
                              final counter = ref.read(usageCounterProvider);
                              await counter.setEnabled(enabled);
                              if (context.mounted) {
                                ref.invalidate(usageEnabledProvider);
                              }
                              if (enabled) await counter.refresh();
                            } on Exception {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Could not save this choice. Try again.',
                                    ),
                                  ),
                                );
                              }
                            }
                          }
                        : null,
                  ),
                if (usageAvailable)
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    secondary: Icon(
                      Icons.system_update_alt,
                      color: colors.primary,
                    ),
                    title: const Text('Report installs and updates'),
                    subtitle: const Text(
                      'When you open a new build, send its number, install or update status, month and a random code. Includes this build. No schedule or device ID.',
                    ),
                    value: ref.watch(installationEnabledProvider).value ?? false,
                    onChanged: ref.watch(installationEnabledProvider).hasValue
                        ? (enabled) async {
                            try {
                              final counter = ref.read(installationCounterProvider);
                              await counter.setEnabled(enabled);
                              if (context.mounted) {
                                ref.invalidate(installationEnabledProvider);
                              }
                              if (enabled) await counter.refresh();
                            } on Exception {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Could not save this choice. Try again.',
                                    ),
                                  ),
                                );
                              }
                            }
                          }
                        : null,
                  ),
                const ListTile(
                  minTileHeight: 64,
                  contentPadding: EdgeInsets.symmetric(horizontal: 8),
                  leading: Icon(Icons.shield_outlined),
                  title: Text('Offline by default'),
                  subtitle: Text(
                    'StudyShift does not automatically send schedules or diagnostic reports.',
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('hideSensitiveNotificationContentSwitch'),
                  minTileHeight: 72,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  secondary: Icon(
                    Icons.notifications_paused_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  title: const Text('Hide sensitive notification content'),
                  subtitle: const Text(
                    'Use a general reminder title without event names or details.',
                  ),
                  value: value.hideSensitiveNotificationContent ?? false,
                  onChanged: (enabled) => _setHideSensitiveNotificationContent(
                    context,
                    ref,
                    enabled,
                  ),
                ),
                const ListTile(
                  minTileHeight: 64,
                  contentPadding: EdgeInsets.symmetric(horizontal: 8),
                  leading: Icon(Icons.document_scanner_outlined),
                  title: Text('Smart Import'),
                  subtitle: Text(
                    'Text recognition runs offline on this device.',
                  ),
                ),
                SettingsNavigationRow(
                  icon: Icons.share_outlined,
                  title: AppDiagnosticsPage.pageTitle,
                  subtitle: 'Review device information before copying it',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AppDiagnosticsPage(),
                    ),
                  ),
                ),
                SettingsNavigationRow(
                  icon: Icons.policy_outlined,
                  title: 'Privacy information',
                  onTap: () => showPrivacyInformationDialog(context),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _setHideSensitiveNotificationContent(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    // The privacy choice also applies to queued reminders after leaving Settings.
    final scope = ProviderScope.containerOf(context, listen: false);
    final service = ref.read(localReminderServiceProvider);
    final previous = service.hideSensitiveContent;
    service.hideSensitiveContent = enabled;
    try {
      await ref
          .read(preferencesRepositoryProvider)
          .setHideSensitiveNotificationContent(enabled);
    } catch (_) {
      service.hideSensitiveContent = previous;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Notification privacy could not be saved.'),
          ),
        );
      }
      return;
    }
    scope.invalidate(appPreferencesProvider);
    try {
      final items = await scope.read(scheduleRepositoryProvider).getItems();
      await service.reconcile(items);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Privacy was saved, but scheduled reminders could not be updated.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _setSecureScreen(
    BuildContext context,
    WidgetRef ref,
    SecureScreenBridge secureScreenBridge,
    bool enabled,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final repository = ref.read(preferencesRepositoryProvider);
    bool? restoreOnFailure;
    try {
      final previous = (await repository.load()).secureScreenEnabled ?? false;
      await repository.setSecureScreenEnabled(enabled);
      restoreOnFailure = previous;
      if (!await secureScreenBridge.setEnabled(enabled)) {
        await repository.setSecureScreenEnabled(previous);
        scope.invalidate(appPreferencesProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Screen protection could not be changed.'),
            ),
          );
        }
        return;
      }
      scope.invalidate(appPreferencesProvider);
    } catch (_) {
      var message = 'Screen protection could not be saved.';
      if (restoreOnFailure != null) {
        try {
          await repository.setSecureScreenEnabled(restoreOnFailure);
        } catch (_) {
          message = 'Screen protection is uncertain. Check the setting and try again.';
        }
      }
      scope.invalidate(appPreferencesProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }
}
