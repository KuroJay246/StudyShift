import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/dependencies.dart';
import '../../domain/work_overtime.dart';
import '../design/studyshift_spacing.dart';
import '../widgets/settings_list.dart';

import 'pay_profiles_page.dart';

class WorkOvertimeSettingsPage extends ConsumerWidget {
  const WorkOvertimeSettingsPage({super.key});

  Future<void> _editRule(
    BuildContext context,
    WidgetRef ref, {
    String? employer,
    int? thresholdMinutes,
    double? multiplier,
    double? callOutMultiplier,
  }) async {
    final value = await showDialog<_OvertimeRuleValue>(
      context: context,
      builder: (_) => _OvertimeRuleDialog(
        employer: employer,
        thresholdMinutes: thresholdMinutes,
        multiplier: multiplier,
        callOutMultiplier: callOutMultiplier,
      ),
    );
    if (value == null) return;
    await ref
        .read(preferencesRepositoryProvider)
        .setOvertimeThreshold(
          value.employer,
          value.thresholdMinutes,
          multiplier: value.multiplier,
          callOutMultiplier: value.callOutMultiplier,
        );
    ref.invalidate(appPreferencesProvider);
  }

  Future<void> _removeRule(
    BuildContext context,
    WidgetRef ref,
    String employer,
  ) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove overtime rule?'),
        content: Text(
          'Overtime and call-out rules for $employer will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep rule'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove rule'),
          ),
        ],
      ),
    );
    if (remove != true) return;
    await ref
        .read(preferencesRepositoryProvider)
        .clearOvertimeThreshold(employer);
    ref.invalidate(appPreferencesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appPreferencesProvider);
    final preferences = settings.hasError ? null : settings.value;
    final rules = preferences?.overtimeThresholdsByEmployer.entries.toList()
      ?..sort((left, right) => left.key.compareTo(right.key));
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Overtime rules'),
        actions: [
          if (preferences != null)
            IconButton(
              tooltip: 'Add employer rule',
              onPressed: () => _editRule(context, ref),
              icon: const Icon(Icons.add_rounded),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.x3,
          StudyShiftSpacing.pageMargin,
          StudyShiftSpacing.x8,
        ),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(StudyShiftSpacing.x4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'How your rule works',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: StudyShiftSpacing.x2),
                  const Text(
                    'Set the standard-hours limit and overtime rate, plus a '
                    'separate call-out rate. Call-outs are extra shifts worked '
                    'on a day off. StudyShift tracks credited hours, not pay.',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: StudyShiftSpacing.x3),
          ListTile(
            leading: const Icon(Icons.request_quote_outlined),
            title: const Text('Pay profiles'),
            subtitle: const Text(
              'Optional estimates by contract, separate from actual pay',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PayProfilesPage(
                  clock: DateTime.now,
                  employers: <String>{
                    ...?ref
                        .read(scheduleItemsProvider)
                        .value
                        ?.map((s) => s.employerName?.trim() ?? ''),
                    ...?ref
                        .read(workSessionsProvider)
                        .value
                        ?.map((s) => s.employerName?.trim() ?? ''),
                    ...?preferences?.overtimeThresholdsByEmployer.keys,
                  }.where((name) => name.isNotEmpty).toList(),
                ),
              ),
            ),
          ),
          if (preferences == null || rules == null)
            SettingsReadStatus(
              loading: settings.isLoading,
              onRetry: () => ref.invalidate(appPreferencesProvider),
            )
          else if (rules.isEmpty)
            _EmptyOvertimeRules(onAdd: () => _editRule(context, ref))
          else ...[
            Text(
              'Employer rules',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: StudyShiftSpacing.x2),
            for (final rule in rules)
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      title: Text(preferences.overtimeEmployerLabel(rule.key)),
                      subtitle: Text(
                        '${_hoursLabel(rule.value)}h standard · '
                        '${_multiplierLabel(preferences.overtimeMultiplierForEmployer(rule.key))}× overtime · '
                        '${_multiplierLabel(preferences.callOutMultiplierForEmployer(rule.key))}× call-out',
                      ),
                      onTap: () => _editRule(
                        context,
                        ref,
                        employer: preferences.overtimeEmployerLabel(rule.key),
                        thresholdMinutes: rule.value,
                        multiplier: preferences.overtimeMultiplierForEmployer(
                          rule.key,
                        ),
                        callOutMultiplier: preferences
                            .callOutMultiplierForEmployer(rule.key),
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip:
                            'Manage ${preferences.overtimeEmployerLabel(rule.key)} rule',
                        onSelected: (choice) {
                          if (choice == 'edit') {
                            _editRule(
                              context,
                              ref,
                              employer: preferences.overtimeEmployerLabel(
                                rule.key,
                              ),
                              thresholdMinutes: rule.value,
                              multiplier: preferences
                                  .overtimeMultiplierForEmployer(rule.key),
                              callOutMultiplier: preferences
                                  .callOutMultiplierForEmployer(rule.key),
                            );
                          } else if (choice == 'remove') {
                            _removeRule(
                              context,
                              ref,
                              preferences.overtimeEmployerLabel(rule.key),
                            );
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'remove', child: Text('Remove')),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: Text(
                        _workedExample(
                          thresholdMinutes: rule.value,
                          multiplier: preferences.overtimeMultiplierForEmployer(
                            rule.key,
                          ),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  static String _hoursLabel(int minutes) {
    final hours = minutes / 60;
    return hours == hours.roundToDouble()
        ? hours.toStringAsFixed(0)
        : hours.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  }

  static String _workedExample({
    required int thresholdMinutes,
    required double multiplier,
  }) {
    final summary = WorkHoursSummary.fromMinutes(
      scheduledMinutes: 7 * 60,
      overtimeMinutes: 3 * 60,
      standardDayMinutes: thresholdMinutes,
    );
    return 'Example: 7h rostered + 3h extra · '
        '${_hoursLabel(summary.standardRateTopUpMinutes)}h standard-rate top-up · '
        '${_hoursLabel(summary.premiumEligibleMinutes)}h at '
        '${_multiplierLabel(multiplier)}×';
  }
}

String _multiplierLabel(double multiplier) =>
    multiplier.toString().replaceFirst(RegExp(r'\.0$'), '');

class _OvertimeRuleValue {
  const _OvertimeRuleValue(
    this.employer,
    this.thresholdMinutes,
    this.multiplier,
    this.callOutMultiplier,
  );

  final String employer;
  final int thresholdMinutes;
  final double multiplier;
  final double callOutMultiplier;
}

class _OvertimeRuleDialog extends StatefulWidget {
  const _OvertimeRuleDialog({
    this.employer,
    this.thresholdMinutes,
    this.multiplier,
    this.callOutMultiplier,
  });

  final String? employer;
  final int? thresholdMinutes;
  final double? multiplier;
  final double? callOutMultiplier;

  @override
  State<_OvertimeRuleDialog> createState() => _OvertimeRuleDialogState();
}

class _OvertimeRuleDialogState extends State<_OvertimeRuleDialog> {
  late final TextEditingController _employerController;
  late final TextEditingController _hoursController;
  late final TextEditingController _multiplierController;
  late final TextEditingController _callOutMultiplierController;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _employerController = TextEditingController(text: widget.employer ?? '');
    _hoursController = TextEditingController(
      text: widget.thresholdMinutes == null
          ? ''
          : (widget.thresholdMinutes! / 60).toString(),
    );
    _multiplierController = TextEditingController(
      text: (widget.multiplier ?? 1.5).toString(),
    );
    _callOutMultiplierController = TextEditingController(
      text: (widget.callOutMultiplier ?? callOutOvertimeMultiplier).toString(),
    );
  }

  @override
  void dispose() {
    _employerController.dispose();
    _hoursController.dispose();
    _multiplierController.dispose();
    _callOutMultiplierController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final minutes = (double.parse(_hoursController.text.trim()) * 60).round();
    Navigator.of(context).pop(
      _OvertimeRuleValue(
        _employerController.text.trim(),
        minutes,
        double.parse(_multiplierController.text.trim()),
        double.parse(_callOutMultiplierController.text.trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    // Keep the form reachable when the keyboard or larger accessibility text
    // leaves less vertical space on compact phones.
    scrollable: true,
    title: Text(widget.employer == null ? 'Add employer rule' : 'Edit rule'),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _employerController,
            autofocus: widget.employer == null,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Employer name',
              hintText: 'e.g. your employer',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter an employer name'
                : null,
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          TextFormField(
            controller: _hoursController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Standard hours per day',
              suffixText: 'hours',
              hintText: 'e.g. 8',
            ),
            validator: (value) {
              final hours = double.tryParse(value?.trim() ?? '');
              if (hours == null || hours <= 0 || hours > 24) {
                return 'Enter a value greater than 0, up to 24';
              }
              return null;
            },
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          TextFormField(
            controller: _multiplierController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Overtime multiplier',
              suffixText: '×',
              helperText: 'Applies above the standard daily hours.',
              helperMaxLines: 3,
            ),
            validator: (value) {
              final multiplier = double.tryParse(value?.trim() ?? '');
              if (multiplier == null ||
                  !multiplier.isFinite ||
                  multiplier < 1 ||
                  multiplier > 3) {
                return 'Enter a multiplier from 1 to 3';
              }
              return null;
            },
          ),
          const SizedBox(height: StudyShiftSpacing.x2),
          TextFormField(
            controller: _callOutMultiplierController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Call-out multiplier',
              suffixText: '×',
              helperText:
                  'Applies from the first call-out hour, including extra time.',
              helperMaxLines: 3,
            ),
            validator: (value) {
              final multiplier = double.tryParse(value?.trim() ?? '');
              if (multiplier == null ||
                  !multiplier.isFinite ||
                  multiplier < 1 ||
                  multiplier > 3) {
                return 'Enter a multiplier from 1 to 3';
              }
              return null;
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save rule')),
    ],
  );
}

class _EmptyOvertimeRules extends StatelessWidget {
  const _EmptyOvertimeRules({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(StudyShiftSpacing.x4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No employer rule is saved',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: StudyShiftSpacing.x1),
          const Text('Add an employer rule for overtime and call-out hours.'),
          const SizedBox(height: StudyShiftSpacing.x3),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add employer rule'),
          ),
        ],
      ),
    ),
  );
}
