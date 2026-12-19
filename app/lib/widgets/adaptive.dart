import 'package:material_ui/material_ui.dart';

/// Material 3 window size classes.
enum WindowSize {
  compact,
  medium,
  expanded,
  large,
  extraLarge;

  static WindowSize fromWidth(double w) => w < 600
      ? compact
      : w < 840
      ? medium
      : w < 1200
      ? expanded
      : w < 1600
      ? large
      : extraLarge;

  static WindowSize of(BuildContext context) =>
      fromWidth(MediaQuery.sizeOf(context).width);

  bool get isCompact => this == compact;

  /// Two panes side by side (list-detail, supporting pane).
  bool get twoPane => index >= expanded.index;

  /// Margin between the window edge or navigation and the content.
  double get margin => isCompact ? 16 : 24;

  /// Width of a detail or supporting pane next to the main pane.
  double get paneWidth => index >= large.index ? 420 : 360;
}

/// Canonical list-detail layout: with room for two panes, [detail] sits beside
/// [list]; otherwise only [list] is shown and the caller opens details full-screen
/// with [showDetailPage].
class ListDetail extends StatelessWidget {
  final Widget list;
  final Widget? detail;

  /// Shown in the detail pane when nothing is selected.
  final String emptyHint;

  const ListDetail({
    super.key,
    required this.list,
    required this.detail,
    this.emptyHint = 'Select an item to see its details',
  });

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final cs = Theme.of(context).colorScheme;
    // The list keeps its place in the tree in both layouts, so its state survives resizing.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        if (size.twoPane)
          Padding(
            padding: EdgeInsets.fromLTRB(0, 8, size.margin, size.margin),
            child: SizedBox(
              width: size.paneWidth,
              child: Material(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child:
                    detail ??
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          emptyHint,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Header of a detail pane or page: title plus a close button in the pane.
class DetailHeader extends StatelessWidget {
  final Widget title;
  final VoidCallback? onClose;
  const DetailHeader({super.key, required this.title, this.onClose});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: DefaultTextStyle.merge(
            style: Theme.of(context).textTheme.titleMedium,
            child: title,
          ),
        ),
        if (onClose != null)
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: onClose,
          ),
      ],
    ),
  );
}

/// Opens [body] as a full-screen page, used for details on compact and medium windows.
Future<T?> showDetailPage<T>(
  BuildContext context, {
  required String title,
  required Widget Function(BuildContext) body,
}) => Navigator.of(context).push<T>(
  MaterialPageRoute(
    builder: (ctx) => Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(top: false, child: body(ctx)),
    ),
  ),
);
