import 'package:flutter/material.dart';

import '../data/about_wepree_documents.dart';
import '../providers/theme_provider.dart';

class _AboutColors {
  _AboutColors(BuildContext context)
      : dark = Theme.of(context).brightness == Brightness.dark;

  final bool dark;
  Color get background => dark ? const Color(0xFF0D0D0D) : const Color(0xFFF8F6F2);
  Color get card => dark ? const Color(0xFF191919) : Colors.white;
  Color get primary => dark ? Colors.white : const Color(0xFF242424);
  Color get secondary => dark ? Colors.white70 : const Color(0xFF686868);
  Color get border => dark ? const Color(0xFF383838) : const Color(0xFFE8E2DC);
}

class AboutWepreeScreen extends StatelessWidget {
  const AboutWepreeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = _AboutColors(context);
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        gradient: colors.dark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text('About Wepree'),
          backgroundColor: Colors.transparent,
          foregroundColor: colors.primary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Wepree', style: theme.textTheme.headlineLarge?.copyWith(
                                color: colors.primary, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text('Beta 3', style: theme.textTheme.bodyMedium?.copyWith(color: colors.secondary)),
                            const SizedBox(height: 10),
                            Text('A social app for sharing images, loops, quotes, and stories.',
                                style: theme.textTheme.bodyLarge?.copyWith(color: colors.secondary, height: 1.45)),
                          ],
                        ),
                      ),
                      Material(
                        color: colors.card,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                          side: BorderSide(color: colors.border),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            _documentTile(
                              context: context, colors: colors,
                              icon: Icons.description_outlined,
                              title: 'Terms of Service',
                              screen: const TermsOfServiceScreen(),
                            ),
                            Divider(height: 1, indent: 70, endIndent: 16, color: colors.border),
                            _documentTile(
                              context: context, colors: colors,
                              icon: Icons.groups_outlined,
                              title: 'Community Guidelines',
                              screen: const CommunityGuidelinesScreen(),
                            ),
                            Divider(height: 1, indent: 70, endIndent: 16, color: colors.border),
                            _documentTile(
                              context: context, colors: colors,
                              icon: Icons.privacy_tip_outlined,
                              title: 'Privacy Policy',
                              screen: const PrivacyPolicyScreen(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _documentTile({
    required BuildContext context,
    required _AboutColors colors,
    required IconData icon,
    required String title,
    required Widget screen,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: ThemeProvider.peach.withOpacity(.16),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: colors.dark ? ThemeProvider.peach : const Color(0xFF9D5B42)),
      ),
      title: Text(title, style: TextStyle(color: colors.primary, fontWeight: FontWeight.w700)),
      trailing: Icon(Icons.chevron_right_rounded, color: colors.secondary),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen)),
    );
  }
}

// Each document has a distinct route. The shared reading layout keeps the
// typography, accessibility and dark mode consistent across all three screens.
class TermsOfServiceScreen extends StatelessWidget {
  const TermsOfServiceScreen({super.key});
  @override
  Widget build(BuildContext context) => const _PolicyDocumentScreen(
      title: 'Terms of Service', blocks: termsOfServiceDocument);
}

class CommunityGuidelinesScreen extends StatelessWidget {
  const CommunityGuidelinesScreen({super.key});
  @override
  Widget build(BuildContext context) => const _PolicyDocumentScreen(
      title: 'Community Guidelines', blocks: communityGuidelinesDocument);
}

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});
  @override
  Widget build(BuildContext context) => const _PolicyDocumentScreen(
      title: 'Privacy Policy', blocks: privacyPolicyDocument);
}

class _PolicyDocumentScreen extends StatefulWidget {
  final String title;
  final List<PolicyBlock> blocks;
  const _PolicyDocumentScreen({required this.title, required this.blocks});

  @override
  State<_PolicyDocumentScreen> createState() => _PolicyDocumentScreenState();
}

class _PolicyDocumentScreenState extends State<_PolicyDocumentScreen> {
  final _scrollController = ScrollController();
  final _sectionKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < widget.blocks.length; i++) {
      if (widget.blocks[i].kind == PolicyKind.section) {
        _sectionKeys[i] = GlobalKey(debugLabel: 'policy-section-$i');
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _showContents() async {
    final colors = _AboutColors(context);
    final sectionIndex = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: colors.card,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: .75,
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 8, 8),
                child: Row(children: [
                  Expanded(child: Text('Contents', style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                      color: colors.primary, fontWeight: FontWeight.bold))),
                  IconButton(
                    tooltip: 'Close contents',
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: Icon(Icons.close, color: colors.secondary),
                  ),
                ]),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final i in _sectionKeys.keys)
                      ListTile(
                        title: Text(widget.blocks[i].text, style: TextStyle(color: colors.primary)),
                        trailing: Icon(Icons.chevron_right, color: colors.secondary),
                        onTap: () => Navigator.of(sheetContext).pop(i),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || sectionIndex == null) return;
    final target = _sectionKeys[sectionIndex]?.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOut,
      alignment: .025,
    );
  }

  Text _rich(PolicyBlock block, TextStyle style) => Text.rich(
    TextSpan(
      style: style,
      children: [
        for (final span in block.spans)
          TextSpan(text: span.text, style: span.bold
              ? const TextStyle(fontWeight: FontWeight.w700) : null),
      ],
    ),
  );

  Widget _block(PolicyBlock block, _AboutColors colors) {
    final body = TextStyle(color: colors.primary, fontSize: 15.5, height: 1.55);
    switch (block.kind) {
      case PolicyKind.brand:
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _rich(block, TextStyle(color: colors.secondary, fontSize: 13,
              letterSpacing: 1.6, fontWeight: FontWeight.w800)),
        );
      case PolicyKind.title:
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Semantics(header: true, child: _rich(block, TextStyle(
              color: colors.primary, fontSize: 26, height: 1.2, fontWeight: FontWeight.w800))),
        );
      case PolicyKind.metadata:
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(10),
          ),
          child: _rich(block, body.copyWith(fontSize: 14)),
        );
      case PolicyKind.section:
        return Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          child: Semantics(header: true, child: _rich(block, body.copyWith(
              fontSize: 19, height: 1.3, fontWeight: FontWeight.w800))),
        );
      case PolicyKind.subsection:
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Semantics(header: true, child: _rich(block, body.copyWith(
              fontSize: 16, fontWeight: FontWeight.w700, height: 1.35))),
        );
      case PolicyKind.bullet:
        return Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(block.marker ?? '●', style: body.copyWith(color: colors.secondary)),
              const SizedBox(width: 10),
              Expanded(child: _rich(block, body)),
            ],
          ),
        );
      case PolicyKind.paragraph:
        return Padding(
          padding: const EdgeInsets.only(bottom: 11),
          child: _rich(block, body),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = _AboutColors(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.background,
        gradient: colors.dark ? null : ThemeProvider.lightGradient,
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(widget.title),
          foregroundColor: colors.primary,
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          actions: [
            IconButton(
              tooltip: 'Document contents',
              onPressed: _showContents,
              icon: const Icon(Icons.list_alt_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: Scrollbar(
            controller: _scrollController,
            child: SelectionArea(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 740),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(18, 25, 18, 18),
                      decoration: BoxDecoration(
                        color: colors.card,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (int i = 0; i < widget.blocks.length; i++)
                            KeyedSubtree(
                              key: _sectionKeys[i],
                              child: _block(widget.blocks[i], colors),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
