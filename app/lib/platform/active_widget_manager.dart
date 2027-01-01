import 'package:flutter/services.dart';

class ActiveWidgetInstance {
  const ActiveWidgetInstance({
    required this.id,
    required this.provider,
    required this.type,
    required this.content,
    required this.appearance,
    required this.opacity,
    this.privacy = false,
  });

  final int id;
  final String provider;
  final int type;
  final int content;
  final int appearance;
  final int opacity;
  final bool privacy;

  String get family => provider != 'schedule'
      ? provider
      : switch (type) {
          1 => 'today',
          2 => 'week',
          3 => 'month',
          4 => 'work_summary',
          5 => 'today_expanded',
          _ => 'next',
        };

  String get title => switch (family) {
    'today' => 'Today’s schedule',
    'today_expanded' => 'Today’s schedule · expanded',
    'week' => 'This week',
    'month' => 'Month calendar',
    'work_summary' => 'Work summary',
    'next_class' => 'Next class',
    'deadline' => 'Upcoming deadline',
    _ => 'Next event',
  };

  String get subtitle {
    final scope = switch (content) {
      1 => 'Work',
      2 => 'Study schedule',
      3 => 'Classes',
      4 => 'Deadlines',
      5 => 'Plans',
      _ => 'All schedules',
    };
    final style = switch (appearance) {
      1 => 'Light',
      2 => 'Dark',
      3 => 'Glass',
      4 => 'Transparent',
      _ => 'Match device',
    };
    final visibility = privacy ? ' · Private' : '';
    if (appearance == 4) return '$scope · $style$visibility';
    return '$scope · $style · $opacity% opacity$visibility';
  }

  static ActiveWidgetInstance? tryParse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final provider = value['provider'];
    final type = value['type'];
    final content = value['content'];
    final appearance = value['appearance'];
    final opacity = value['opacity'];
    if (value.containsKey('privacy') && value['privacy'] is! bool) return null;
    if (id is! int ||
        id < 0 ||
        provider is! String ||
        type is! int ||
        content is! int ||
        appearance is! int ||
        opacity is! int ||
        !const {
          'schedule',
          'today',
          'today_expanded',
          'week',
          'month',
          'work_summary',
          'next_class',
          'deadline',
        }.contains(provider) ||
        type < 0 ||
        type > 5 ||
        content < 0 ||
        content > 5 ||
        appearance < 0 ||
        appearance > 4 ||
        opacity < 50 ||
        opacity > 100) {
      return null;
    }
    return ActiveWidgetInstance(
      id: id,
      provider: provider,
      type: type,
      content: content,
      appearance: appearance,
      opacity: opacity,
      privacy: value['privacy'] == true,
    );
  }
}

class ActiveWidgetManager {
  const ActiveWidgetManager({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.shiftstudy/widget');

  final MethodChannel _channel;

  Future<List<ActiveWidgetInstance>> activeInstances() async {
    final result = await _channel.invokeListMethod<Object?>('activeInstances');
    final widgets = <ActiveWidgetInstance>[];
    for (final entry in result ?? const <Object?>[]) {
      final widget = ActiveWidgetInstance.tryParse(entry);
      if (widget == null) {
        throw const FormatException('A home-screen widget could not be read.');
      }
      widgets.add(widget);
    }
    return widgets;
  }

  Future<void> configure(int id) async {
    final started = await _channel.invokeMethod<bool>('configureInstance', {
      'id': id,
    });
    if (started != true) {
      throw StateError('The widget settings could not be opened.');
    }
  }
}
