import 'dart:ui' show PointerDeviceKind;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import 'adaptive.dart';

String money(num v) => NumberFormat.currency(
  symbol: '\$',
  decimalDigits: v != 0 && v.abs() < 1 ? 4 : 2,
).format(v);

/// Spend against a campaign's budget (a campaign_spend_view row); null when it has none.
({double budget, double spent, double left, String text})? budgetOf(
  Rec? spend,
) {
  final budget = (spend?['budget_usd'] as num?)?.toDouble();
  if (spend == null || budget == null) return null;
  final spent = (spend['spent_usd'] as num? ?? 0).toDouble();
  final left = budget - spent;
  final month = spend['budget_period'] == 'monthly' ? ' this month' : '';
  return (
    budget: budget,
    spent: spent,
    left: left,
    text:
        'Budget: ${money(spent)} of ${money(budget)} spent$month · '
        '${left > 0 ? '${money(left)} left' : 'used up'}',
  );
}

String tokens(num v) => NumberFormat.decimalPattern().format(v);

DateTime fromEpoch(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);
int toEpoch(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

String fmtDateTime(int? s) =>
    s == null ? '-' : DateFormat('yyyy-MM-dd HH:mm').format(fromEpoch(s));
String fmtDate(int? s) =>
    s == null ? '-' : DateFormat('yyyy-MM-dd').format(fromEpoch(s));

int recordIdInt(RecordId id) => int.parse(id.toString());

String errorText(Object e) {
  if (e is HttpException) {
    if (e.status == 403) {
      final m = e.message;
      return m == null || m.isEmpty
          ? 'Permission denied (403): the server refused this request.'
          : 'Permission denied: $m';
    }
    if (e.status == 401) return 'Not authorized. Check email and password.';
    final m = e.message;
    return 'Request failed (${e.status})${m == null || m.isEmpty ? '' : ': $m'}';
  }
  return e.toString().replaceFirst('Exception: ', '');
}

void showError(BuildContext context, Object e) {
  // Also printed, so it shows in the terminal that launched the desktop app.
  debugPrint('Error: $e');
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(errorText(e)),
      backgroundColor: Theme.of(context).colorScheme.error,
    ),
  );
}

void showInfo(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}

/// Runs [action], reporting errors in a snackbar. Returns true on success.
Future<bool> guard(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
}) async {
  try {
    await action();
    if (success != null && context.mounted) showInfo(context, success);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

class FutureView<T> extends StatelessWidget {
  final Future<T> future;
  final Widget Function(BuildContext, T) builder;
  final VoidCallback? onRetry;

  const FutureView({
    super.key,
    required this.future,
    required this.builder,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(errorText(snap.error!)),
                if (onRetry != null)
                  TextButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return builder(context, snap.data as T);
      },
    );
  }
}

class PageScaffold extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  final Widget child;
  final Widget? floating;

  const PageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.floating,
  });

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    // Compact windows show the page title in the top app bar instead.
    final header = size.isCompact
        ? (actions.isEmpty
              ? null
              : Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: actions,
                  ),
                ))
        : Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          );
    return Scaffold(
      floatingActionButton: floating,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                size.margin,
                size.isCompact ? 12 : 20,
                size.margin,
                8,
              ),
              child: header,
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Dialog form body: scrolls when taller than the dialog, spaces fields evenly
/// and keeps the desktop scrollbar clear of the fields. Inside an
/// `AlertDialog(scrollable: true)` it leaves scrolling to the dialog.
class DialogForm extends StatelessWidget {
  final double width;
  final double spacing;
  final List<Widget> children;

  const DialogForm({
    super.key,
    required this.children,
    this.width = 460,
    this.spacing = 16,
  });

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.only(top: 8, right: 16, bottom: 4);
    final fields = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: spacing,
      children: children,
    );
    return SizedBox(
      width: width,
      child: Scrollable.maybeOf(context) != null
          ? Padding(padding: padding, child: fields)
          : SingleChildScrollView(padding: padding, child: fields),
    );
  }
}

class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const StatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Theme.of(context).textTheme.labelMedium),
                Text(value, style: Theme.of(context).textTheme.titleLarge),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  final String label;
  const StatusChip(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = switch (label) {
      'active' ||
      'posted' ||
      'paid' ||
      'completed' ||
      'succeeded' ||
      'verified' => Colors.green.shade700,
      'failed' ||
      'past_due' ||
      'cancelled' ||
      'rejected' ||
      'interrupted' => cs.error,
      'pending' ||
      'scheduled' ||
      'trial' ||
      'started' ||
      'cancelling' ||
      'awaiting approval' => Colors.orange.shade800,
      _ => cs.outline,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}

Future<bool> confirm(BuildContext context, String message) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

const kindIcons = {
  'text': Icons.notes,
  'image': Icons.image_outlined,
  'video': Icons.movie_outlined,
};

const platformIcons = {
  'facebook': Icons.facebook,
  'instagram': Icons.camera_alt_outlined,
  'tiktok': Icons.music_note,
};

/// Text copied from the library so a content item can be pasted elsewhere, e.g. when scheduling.
String contentRef(Rec c) => 'Content #${c['id']}: ${c['prompt'] ?? ''}';

/// Content items matching pasted or typed text: a "#12" reference, or words from the prompt or text.
List<Rec> matchContent(List<Rec> contents, String input) {
  final q = input.trim().toLowerCase();
  if (q.isEmpty) return const [];
  // Only a copied "Content #12…" or a bare "#12" is a reference; "#1 reason to switch" is text.
  final ref = RegExp(r'^content\s*#\s*(\d+)\s*(?::|$)|^#\s*(\d+)$')
      .firstMatch(q);
  if (ref != null) {
    final id = int.parse(ref.group(1) ?? ref.group(2)!);
    return contents.where((c) => c['id'] == id).toList();
  }
  // Whitespace is ignored because single-line fields drop the line breaks of pasted text.
  String squash(Object? v) =>
      '${v ?? ''}'.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  final needle = squash(q);
  return contents.where((c) {
    final text = squash(c['text_output']);
    final hay = '${squash(c['prompt'])}\n$text';
    return hay.contains(needle) || (text.isNotEmpty && needle.contains(text));
  }).toList();
}

/// "Name · email · phone" from a record's optional contact_* fields; empty when none are set.
String contactSummary(Rec? r) => [
  r?['contact_name'],
  r?['contact_email'],
  r?['contact_phone'],
].where((v) => v != null && '$v'.isNotEmpty).join(' · ');

/// Horizontal scrolling for wide content (tables, strips) with an always-visible scrollbar.
/// Material only adds desktop scrollbars to vertical scroll views; mouse users can also drag.
class HorizontalScroll extends StatefulWidget {
  final Widget? child;
  final int itemCount;
  final IndexedWidgetBuilder? itemBuilder;
  final double spacing;
  const HorizontalScroll({super.key, required Widget this.child})
    : itemCount = 0,
      itemBuilder = null,
      spacing = 0;

  /// Lazily built items, for long strips such as image tiles; needs a bounded height.
  const HorizontalScroll.builder({
    super.key,
    required this.itemCount,
    required IndexedWidgetBuilder this.itemBuilder,
    this.spacing = 0,
  }) : child = null;

  @override
  State<HorizontalScroll> createState() => _HorizontalScrollState();
}

class _HorizontalScrollState extends State<HorizontalScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.only(bottom: 14);
    final builder = widget.itemBuilder;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        scrollbars: false,
        dragDevices: PointerDeviceKind.values.toSet(),
      ),
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: builder == null
            ? SingleChildScrollView(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                padding: padding,
                child: widget.child,
              )
            : ListView.separated(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                padding: padding,
                itemCount: widget.itemCount,
                separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
                itemBuilder: builder,
              ),
      ),
    );
  }
}
