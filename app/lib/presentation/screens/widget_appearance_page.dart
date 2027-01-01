import 'package:flutter/material.dart';

import '../widgets/guide_highlight.dart';

import 'package:flutter/services.dart';

import '../../platform/active_widget_manager.dart';
import '../widgets/settings_list.dart';
import '../widgets/widget_add_dialog.dart';

class WidgetAppearancePage extends StatefulWidget {
  const WidgetAppearancePage({super.key});

  @override
  State<WidgetAppearancePage> createState() => _WidgetAppearancePageState();
}

class _WidgetAppearancePageState extends State<WidgetAppearancePage>
    with WidgetsBindingObserver {
  final _manager = const ActiveWidgetManager();
  late Future<List<ActiveWidgetInstance>> _widgets;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _widgets = _manager.activeInstances();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _reload();
  }

  void _reload() {
    final next = _manager.activeInstances();
    // A platform failure can arrive before the next frame subscribes, or
    // after resume has superseded this read. Mark the future handled now.
    // FutureBuilder still receives the original error and offers Try again.
    next.ignore();
    setState(() {
      _widgets = next;
    });
  }

  Future<void> _edit(ActiveWidgetInstance widget) async {
    try {
      await _manager.configure(widget.id);
    } on PlatformException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Widget settings could not open.'),
        ),
      );
      return;
    } on StateError {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Widget settings could not open.')),
      );
      return;
    } on MissingPluginException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Widget settings are available on Android.'),
        ),
      );
      return;
    }
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Home-screen widgets')),
    body: FutureBuilder<List<ActiveWidgetInstance>>(
      future: _widgets,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return SettingsList(
            children: [
              Semantics(
                liveRegion: true,
                child: SettingsActionRow(
                  icon: Icons.refresh_rounded,
                  title: 'Try again',
                  subtitle: 'Could not load your StudyShift widgets.',
                  onTap: _reload,
                ),
              ),
            ],
          );
        }
        final widgets = snapshot.data ?? const <ActiveWidgetInstance>[];
        if (widgets.isEmpty) {
          final theme = Theme.of(context);
          return SettingsList(
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.widgets_outlined,
                        size: 36,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No StudyShift widgets are on your Home screen yet.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Choose a schedule view. Each widget keeps its own content and appearance choices.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      GuideHighlight(
                        hint: 'Choose a widget layout',
                        child: FilledButton.icon(
                          onPressed: () => showAddWidgetDialog(context),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Add a widget'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }
        final counts = <(String, String), int>{};
        for (final instance in widgets) {
          counts.update(
            (instance.title, instance.subtitle),
            (n) => n + 1,
            ifAbsent: () => 1,
          );
        }
        final occurrence = <(String, String), int>{};
        String label(ActiveWidgetInstance instance) {
          final key = (instance.title, instance.subtitle);
          if (counts[key] == 1) return instance.title;
          final index = occurrence.update(key, (n) => n + 1, ifAbsent: () => 1);
          return '${instance.title} · $index of ${counts[key]}';
        }

        return SettingsList(
          children: [
            SettingsSection(
              title: 'On your Home screen',
              children: [
                for (final instance in widgets)
                  SettingsNavigationRow(
                    icon: switch (instance.family) {
                      'today' => Icons.today_outlined,
                      'today_expanded' => Icons.view_agenda_outlined,
                      'week' => Icons.date_range_outlined,
                      'month' => Icons.calendar_month_outlined,
                      'work_summary' => Icons.work_outline,
                      'next_class' => Icons.school_outlined,
                      'deadline' => Icons.event_busy_outlined,
                      _ => Icons.schedule_outlined,
                    },
                    title: label(instance),
                    subtitle: instance.subtitle,
                    onTap: () => _edit(instance),
                  ),
              ],
            ),
            GuideHighlight(
              hint: 'Choose a widget layout',
              child: SettingsActionRow(
                icon: Icons.add_box_outlined,
                title: 'Add a widget',
                subtitle: 'Choose another schedule view for your Home screen',
                onTap: () => showAddWidgetDialog(context),
              ),
            ),
          ],
        );
      },
    ),
  );
}
