import 'package:flutter/foundation.dart';
// material.dart keeps the SDK working on Flutter versions before material_ui.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'errors.dart';
import 'models.dart';
import 'paywall.dart';
import 'subfay.dart';

/// The paywall designed in the Subfay dashboard.
///
/// It loads the current offering, shows the price the store reports, buys
/// through `Subfay.instance.purchase` and always shows the Terms and Privacy
/// links set in the dashboard. A plan whose price the store did not return
/// cannot be bought. When the dashboard has no paywall (or a newer version
/// than this SDK knows), [fallback] is shown.
class SubfayPaywall extends StatefulWidget {
  const SubfayPaywall({
    super.key,
    this.state,
    this.fallback,
    this.onPurchase,
    this.onRestore,
    this.onClose,
    this.onOpenUrl,
  });

  /// A ready state, e.g. from `Subfay.instance.getPaywall()`. Loaded when null.
  final PaywallState? state;
  final Widget? fallback;
  final void Function(PurchaseResult result)? onPurchase;
  final void Function(RestoreResult result)? onRestore;
  final VoidCallback? onClose;

  /// Opens the Terms and Privacy links. The default uses url_launcher.
  final Future<void> Function(Uri url)? onOpenUrl;

  @override
  State<SubfayPaywall> createState() => _SubfayPaywallState();
}

class _SubfayPaywallState extends State<SubfayPaywall> {
  PaywallState? _state;
  bool _loading = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _state = widget.state;
    if (_state == null) _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final s = await Subfay.instance.getPaywall();
      if (mounted) setState(() => _state = s);
    } on SubfayException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _buy() async {
    final s = _state;
    final plan = s?.selectedPlan;
    if (s == null || plan == null || !s.canPurchase || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await Subfay.instance.purchase(plan);
      if (!mounted) return;
      setState(() {
        _message = switch (result) {
          PurchasePending() => 'Your purchase is waiting for approval.',
          PurchaseRejected(result: final r) => r.errorMessage ?? 'The purchase could not be confirmed.',
          _ => null,
        };
      });
      widget.onPurchase?.call(result);
    } on SubfayException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final result = await Subfay.instance.restorePurchases();
      if (!mounted) return;
      setState(() => _message = result.validCount == 0 ? 'No purchases to restore.' : 'Purchases restored.');
      widget.onRestore?.call(result);
    } on SubfayException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String url) async {
    final uri = Uri.parse(url);
    final opener = widget.onOpenUrl;
    if (opener != null) {
      await opener(uri);
    } else {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (_loading && s == null) return const Center(child: CircularProgressIndicator());
    final config = s?.config;
    if (s == null || config == null) {
      return widget.fallback ?? Center(child: Text(_message ?? ''));
    }
    if (kDebugMode && s.isMissingLegalLinks) {
      debugPrint('[Subfay] This paywall sells a subscription without Terms and Privacy links. '
          'Add them in the dashboard paywall footer; the App Store and Google Play require them.');
    }
    final style = _Style(config.theme);
    final content = config.content;
    final plans = switch (s.template) {
      PaywallTemplate.single => [if (s.highlightPlan != null) s.highlightPlan!],
      _ => s.plans,
    };
    final featuresFirst = s.template == PaywallTemplate.features;

    return Material(
      color: style.background,
      child: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              children: [
                if (content.logoUrl != null && PaywallState.httpUrl(content.logoUrl) != null)
                  Center(
                      child:
                          Image.network(content.logoUrl!, height: 48, errorBuilder: (_, __, ___) => const SizedBox())),
                if (content.heroImageUrl != null && PaywallState.httpUrl(content.heroImageUrl) != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(style.radius),
                      child: Image.network(content.heroImageUrl!,
                          height: 160, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                    ),
                  ),
                if (content.title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(content.title,
                        textAlign: TextAlign.center, style: style.text(26, FontWeight.bold, style.textColor)),
                  ),
                if (content.subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(content.subtitle,
                        textAlign: TextAlign.center, style: style.text(15, FontWeight.normal, style.muted)),
                  ),
                const SizedBox(height: 20),
                if (featuresFirst || s.template == PaywallTemplate.single) _features(content, style),
                for (final plan in plans) _planCard(s, plan, style),
                if (!featuresFirst && s.template != PaywallTemplate.single) _features(content, style),
                const SizedBox(height: 8),
                SizedBox(
                  height: 52,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: style.primary,
                      disabledBackgroundColor: style.primary.withValues(alpha: 0.4),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(style.radius)),
                    ),
                    onPressed: s.canPurchase && !_busy ? _buy : null,
                    child: _busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(s.ctaLabel, style: style.text(16, FontWeight.w600, Colors.white)),
                  ),
                ),
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(_message!,
                        textAlign: TextAlign.center, style: style.text(13, FontWeight.normal, style.muted)),
                  ),
                if (content.showRestore)
                  TextButton(
                    onPressed: _busy ? null : _restore,
                    child: Text('Restore purchases', style: style.text(14, FontWeight.normal, style.primary)),
                  ),
                _legal(s, content, style),
              ],
            ),
            if (content.showCloseButton && widget.onClose != null)
              Positioned(
                top: 4,
                right: 4,
                child: IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, color: style.muted),
                  onPressed: widget.onClose,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _features(PaywallContent content, _Style style) {
    if (content.features.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          for (final f in content.features)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.icon.isEmpty ? '\u2713' : f.icon, style: style.text(16, FontWeight.w600, style.primary)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(f.text, style: style.text(15, FontWeight.normal, style.textColor))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _planCard(PaywallState s, OfferingPlan plan, _Style style) {
    final selected = s.isSelected(plan);
    final status = s.status(plan);
    final badge = s.badge(plan);
    final subtitle = s.subtitle(plan);
    final price = s.price(plan);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(style.radius),
          onTap: s.canSelect(plan) && !_busy ? () => setState(() => _state = s.selecting(plan)) : null,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(style.radius),
              border: Border.all(
                  color: selected ? style.primary : style.muted.withValues(alpha: 0.3), width: selected ? 2 : 1),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                            child: Text(plan.displayName, style: style.text(16, FontWeight.w600, style.textColor))),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: style.primary, borderRadius: BorderRadius.circular(8)),
                            child: Text(badge, style: style.text(11, FontWeight.w600, Colors.white)),
                          ),
                        ],
                      ]),
                      if (subtitle != null) Text(subtitle, style: style.text(13, FontWeight.normal, style.muted)),
                      if (status != PlanStatus.none)
                        Text(status.label, style: style.text(12, FontWeight.w600, style.primary)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (plan.originalDisplayPrice != null && price != null)
                      Text(plan.originalDisplayPrice!,
                          style: style
                              .text(12, FontWeight.normal, style.muted)
                              .copyWith(decoration: TextDecoration.lineThrough)),
                    Text(price ?? '\u2014', style: style.text(16, FontWeight.w600, style.textColor)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _legal(PaywallState s, PaywallContent content, _Style style) {
    final terms = s.termsUrl;
    final privacy = s.privacyUrl;
    final disclaimer = content.footer.disclaimer;
    return Column(
      children: [
        if (content.showFooter && disclaimer != null && disclaimer.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(disclaimer, textAlign: TextAlign.center, style: style.text(11, FontWeight.normal, style.muted)),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (terms != null)
              TextButton(
                onPressed: () => _open(terms),
                child: Text('Terms of Use', style: style.text(12, FontWeight.normal, style.muted)),
              ),
            if (privacy != null)
              TextButton(
                onPressed: () => _open(privacy),
                child: Text('Privacy Policy', style: style.text(12, FontWeight.normal, style.muted)),
              ),
          ],
        ),
      ],
    );
  }
}

class _Style {
  _Style(PaywallTheme theme)
      : primary = hexColor(theme.primaryColor, const Color(0xFF6366F1)),
        background = hexColor(theme.backgroundColor, Colors.white),
        textColor = hexColor(theme.textColor, const Color(0xFF0F172A)),
        muted = hexColor(theme.mutedTextColor, const Color(0xFF64748B)),
        radius = theme.cornerRadius,
        rounded = theme.font == 'rounded';

  final Color primary;
  final Color background;
  final Color textColor;
  final Color muted;
  final double radius;
  final bool rounded;

  TextStyle text(double size, FontWeight weight, Color color) =>
      TextStyle(fontSize: size, fontWeight: weight, color: color, fontFamily: rounded ? 'SF Pro Rounded' : null);
}

/// "#RGB", "#RRGGBB" or "#AARRGGBB"; [fallback] for anything else.
Color hexColor(String? value, Color fallback) {
  var h = (value ?? '').trim();
  if (h.startsWith('#')) h = h.substring(1);
  if (h.length == 3) h = h.split('').map((c) => '$c$c').join();
  if (h.length == 6) h = 'FF$h';
  if (h.length != 8) return fallback;
  final v = int.tryParse(h, radix: 16);
  return v == null ? fallback : Color(v);
}
