import 'package:flutter/material.dart';

/// Approved launcher-blue concept. Dark surfaces and semantic warnings stay
/// readable; no data, credentials or transaction logic in these widgets.
const nexaBlue = Color(0xff01579b);
const nexaSky = Color(0xff54c5f8);
const nexaBright = Color(0xff29b6f6);
const nexaHero = Color(0xff014574);

enum WorkspaceSection { home, sales, inventory, finance, more }

const workspaceLabels = <WorkspaceSection, (String, IconData, String)>{
  WorkspaceSection.home: (
    'Home',
    Icons.home_outlined,
    'Overview and quick actions'
  ),
  WorkspaceSection.sales: (
    'Sales',
    Icons.point_of_sale_outlined,
    'POS and sales history'
  ),
  WorkspaceSection.inventory: (
    'Inventory',
    Icons.inventory_2_outlined,
    'Products and stock'
  ),
  WorkspaceSection.finance: (
    'Finance',
    Icons.account_balance_wallet_outlined,
    'Accounts and reports'
  ),
  WorkspaceSection.more: (
    'More',
    Icons.grid_view_rounded,
    'Purchases, contacts, settings'
  ),
};

class NexaWorkspaceScope extends InheritedWidget {
  const NexaWorkspaceScope(
      {super.key,
      required this.navigate,
      required this.toggleTheme,
      required this.canNavigate,
      required super.child});
  final Future<void> Function(WorkspaceSection) navigate;
  final VoidCallback toggleTheme;
  final bool Function() canNavigate;
  static NexaWorkspaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NexaWorkspaceScope>();
  @override
  bool updateShouldNotify(NexaWorkspaceScope oldWidget) => true;
}

EdgeInsets nexaPagePadding(BuildContext context, {double base = 16}) =>
    EdgeInsets.fromLTRB(base, base, base,
        NexaWorkspaceScope.maybeOf(context) == null ? base : 96);

Widget nexaBrandMark({double size = 38}) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
          color: nexaBlue, borderRadius: BorderRadius.circular(size * .26)),
      alignment: Alignment.center,
      child: Text('N.',
          style: TextStyle(
              color: Colors.white,
              fontFamily: 'Roboto',
              fontSize: size * .50,
              fontWeight: FontWeight.w900,
              letterSpacing: -1.7)),
    );

class NexaPageIntro extends StatelessWidget {
  const NexaPageIntro(
      {super.key,
      required this.kicker,
      required this.title,
      required this.subtitle});
  final String kicker, title, subtitle;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(kicker.toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text(title,
              style: theme.textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -.8)),
          const SizedBox(height: 4),
          Text(subtitle,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant))
        ]));
  }
}

class NexaSectionCard extends StatelessWidget {
  const NexaSectionCard(
      {super.key, required this.title, required this.children, this.icon});
  final String title;
  final List<Widget> children;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    if (icon != null) ...[
                      Icon(icon,
                          size: 19,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8)
                    ],
                    Expanded(
                        child: Text(title,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700)))
                  ]),
                  const SizedBox(height: 12),
                  ...children,
                ])),
      );
}

Widget? nexaWorkspaceMenu(BuildContext context, WorkspaceSection selected,
    {bool enabled = true,
    bool atSectionRoot = false,
    bool aboveActions = false}) {
  final scope = NexaWorkspaceScope.maybeOf(context);
  if (scope == null || !scope.canNavigate()) return null;
  return _WorkspaceMenuButton(
      scope: scope,
      selected: selected,
      enabled: enabled,
      atSectionRoot: atSectionRoot,
      aboveActions: aboveActions);
}

class _WorkspaceMenuButton extends StatefulWidget {
  const _WorkspaceMenuButton(
      {required this.scope,
      required this.selected,
      required this.enabled,
      required this.atSectionRoot,
      required this.aboveActions});
  final NexaWorkspaceScope scope;
  final WorkspaceSection selected;
  final bool enabled, atSectionRoot, aboveActions;
  @override
  State<_WorkspaceMenuButton> createState() => _WorkspaceMenuButtonState();
}

class _WorkspaceMenuButtonState extends State<_WorkspaceMenuButton> {
  bool opening = false;
  Future<void> showMenu() async {
    if (opening || !widget.enabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => opening = true);
    try {
      final selected = await showGeneralDialog<WorkspaceSection>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close workspace menu',
        barrierColor: const Color(0x640a2547),
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        pageBuilder: (context, animation, secondaryAnimation) => SafeArea(
          child: Align(
              alignment: Alignment.bottomRight,
              child: Padding(
                padding: EdgeInsets.only(
                    right: 16, bottom: widget.aboveActions ? 80 : 16, left: 16),
                child: Material(
                    type: MaterialType.transparency,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: 294,
                          maxHeight: MediaQuery.sizeOf(context).height * .74),
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Flexible(
                                child: SingleChildScrollView(
                                    child: Card(
                                        elevation: 4,
                                        shadowColor: const Color(0x45012547),
                                        margin:
                                            const EdgeInsets.only(bottom: 10),
                                        child: Padding(
                                          padding: const EdgeInsets.all(10),
                                          child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Padding(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8,
                                                        vertical: 8),
                                                    child: Row(children: [
                                                      const Expanded(
                                                          child: Text(
                                                              'Workspace',
                                                              style: TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                  fontSize:
                                                                      17))),
                                                      Flexible(
                                                          child: Text(
                                                              'QUICK NAVIGATION',
                                                              style: Theme.of(
                                                                      context)
                                                                  .textTheme
                                                                  .labelSmall,
                                                              textAlign:
                                                                  TextAlign
                                                                      .end)),
                                                    ])),
                                                for (final section
                                                    in WorkspaceSection.values)
                                                  Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                              bottom: 2),
                                                      child: ListTile(
                                                        shape: RoundedRectangleBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        12)),
                                                        selected:
                                                            widget.selected ==
                                                                section,
                                                        selectedTileColor: Theme
                                                                .of(context)
                                                            .colorScheme
                                                            .primaryContainer,
                                                        leading: Icon(
                                                            workspaceLabels[
                                                                    section]!
                                                                .$2,
                                                            color: Theme.of(
                                                                    context)
                                                                .colorScheme
                                                                .primary),
                                                        title: Text(
                                                            workspaceLabels[
                                                                    section]!
                                                                .$1,
                                                            style: const TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                fontSize: 14)),
                                                        subtitle: Text(
                                                            workspaceLabels[
                                                                    section]!
                                                                .$3,
                                                            style: Theme.of(
                                                                    context)
                                                                .textTheme
                                                                .bodySmall),
                                                        trailing: Icon(
                                                            widget.selected ==
                                                                    section
                                                                ? Icons.check
                                                                : Icons
                                                                    .chevron_right,
                                                            size: 17),
                                                        onTap: () =>
                                                            Navigator.pop(
                                                                context,
                                                                section),
                                                      )),
                                              ]),
                                        )))),
                            FilledButton.icon(
                              key: const Key('workspace-menu-close'),
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close, size: 20),
                              label: const Text('Close'),
                            ),
                          ]),
                    )),
              )),
        ),
        transitionBuilder: (context, a, b, child) => FadeTransition(
            opacity: a,
            child: SlideTransition(
                position: Tween<Offset>(
                        begin: const Offset(0, .035), end: Offset.zero)
                    .animate(a),
                child: child)),
      );
      if (!mounted || selected == null || !widget.enabled) return;
      if (widget.atSectionRoot && selected == widget.selected) return;
      // A root switch may unwind several nested routes (e.g. the product
      // editor over inventory); never silently discard a user's draft.
      if (ModalRoute.of(context)?.isFirst != true) {
        final accept = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                  title: const Text('Leave this workspace?'),
                  content: const Text(
                      'Changing sections closes open screens. Any unsaved form or basket will be discarded. Posted records and saved data remain unchanged.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Stay here')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Leave section')),
                  ],
                ));
        if (!mounted || accept != true || !widget.enabled) return;
      }
      if (mounted) await widget.scope.navigate(selected);
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => FloatingActionButton.extended(
        key: const Key('workspace-floating-menu'),
        heroTag: null,
        elevation: 3,
        focusElevation: 3,
        hoverElevation: 4,
        highlightElevation: 3,
        disabledElevation: 0,
        tooltip: 'Open workspace menu',
        onPressed: !widget.enabled || opening ? null : showMenu,
        backgroundColor: nexaBlue,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(19)),
        icon: const Icon(Icons.grid_view_rounded, size: 21),
        label:
            const Text('Menu', style: TextStyle(fontWeight: FontWeight.w800)),
      );
}
