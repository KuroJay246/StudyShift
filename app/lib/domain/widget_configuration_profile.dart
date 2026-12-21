/// A reusable widget setup. This deliberately contains no Android widget ID,
/// because launcher-assigned IDs can change after reinstalling the app.
class WidgetConfigurationProfile {
  const WidgetConfigurationProfile({
    required this.provider,
    required this.type,
    required this.content,
    required this.appearance,
    required this.background,
    required this.opacity,
  });

  final String provider;
  final int type;
  final int content;
  final int appearance;
  final int background;
  final int opacity;

  Map<String, Object> toJson() => {
    'provider': provider,
    'type': type,
    'content': content,
    'appearance': appearance,
    'background': background,
    'opacity': opacity,
  };

  static WidgetConfigurationProfile? tryParse(Object? value) {
    if (value is! Map) return null;
    final provider = value['provider'];
    final type = value['type'];
    final content = value['content'];
    final appearance = value['appearance'];
    final background = value['background'];
    final opacity = value['opacity'];
    if (provider is! String ||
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
        type is! int ||
        type < 0 ||
        type > 5 ||
        content is! int ||
        content < 0 ||
        content > 4 ||
        appearance is! int ||
        appearance < 0 ||
        appearance > 4 ||
        background is! int ||
        background < 0 ||
        background > 6 ||
        opacity is! int ||
        opacity < 50 ||
        opacity > 100) {
      return null;
    }
    return WidgetConfigurationProfile(
      provider: provider,
      type: type,
      content: content,
      appearance: appearance,
      background: background,
      opacity: opacity,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WidgetConfigurationProfile &&
      provider == other.provider &&
      type == other.type &&
      content == other.content &&
      appearance == other.appearance &&
      background == other.background &&
      opacity == other.opacity;

  @override
  int get hashCode =>
      Object.hash(provider, type, content, appearance, background, opacity);
}
