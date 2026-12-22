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

  Future<void> _refresh() async {
    final next = _manager.activeInstances();
    setState(() {
      _widgets = next;
    });
    await next;
  }

  void _reload() {
    final next = _manager.activeInstances();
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
    } on MissingPluginException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Widget settings are available on Android.'),
        ),
      );
      return;
    }
    if (mounted) await _refresh();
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
              SettingsActionRow(
                icon: Icons.refresh_rounded,
                title: 'Try again',
                subtitle: 'Could not load your StudyShift widgets.',
                onTap: _reload,
              ),
            ],
          );
        }
        final widgets = snapshot.data ?? const <ActiveWidgetInstance>[];
        if (widgets.isEmpty) {
          return SettingsList(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
                child: Text(
                  'No StudyShift widgets are on your Home screen yet.',
                ),
              ),
              GuideHighlight(
                hint: 'Choose a widget layout',
                child: SettingsActionRow(
                  icon: Icons.add_box_outlined,
                  title: 'Add a widget',
                  subtitle: 'Choose a schedule view for your Home screen',
                  onTap: () => showAddWidgetDialog(context),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 8, 4, 12),
                child: Text(
                  'Each widget keeps its own content and appearance choices.',
                ),
              ),
            ],
          );
        }
        return SettingsList(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 12, 4, 8),
              child: Text(
                'Choose a widget to change what it shows and how it looks.',
              ),
            ),
            for (var index = 0; index < widgets.length; index++) ...[
              if (index > 0) const Divider(height: 1, indent: 56),
              SettingsNavigationRow(
                icon: Icons.widgets_outlined,
                title: widgets[index].title,
                subtitle: widgets[index].subtitle,
                onTap: () => _edit(widgets[index]),
              ),
            ],
            const Divider(height: 1, indent: 56),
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
