import 'dart:convert';

import 'models.dart';

class PaywallTemplate {
  /// One highlighted plan, then features.
  static const single = 'single';

  /// All plans as selectable cards.
  static const comparison = 'comparison';

  /// Feature list, then all plans.
  static const features = 'features';
}

class PaywallTheme {
  const PaywallTheme({
    this.primaryColor = '#6366F1',
    this.backgroundColor = '#FFFFFF',
    this.textColor = '#0F172A',
    this.mutedTextColor = '#64748B',
    this.cornerRadius = 12,
    this.font = 'system',
  });

  final String primaryColor;
  final String backgroundColor;
  final String textColor;
  final String mutedTextColor;
  final double cornerRadius;

  /// "system" or "rounded".
  final String font;
}

class PaywallFeature {
  const PaywallFeature({this.icon = '', required this.text});
  final String icon;
  final String text;
}

class PaywallFooter {
  const PaywallFooter({this.termsUrl, this.privacyUrl, this.disclaimer});
  final String? termsUrl;
  final String? privacyUrl;
  final String? disclaimer;
}

class PaywallContent {
  const PaywallContent({
    this.title = '',
    this.subtitle = '',
    this.heroImageUrl,
    this.logoUrl,
    this.features = const [],
    this.ctaLabel = 'Continue',
    this.highlightPlanIdentifier,
    this.showRestore = true,
    this.showCloseButton = true,
    this.showFooter = true,
    this.showPlanStatus = true,
    this.footer = const PaywallFooter(),
  });

  final String title;
  final String subtitle;
  final String? heroImageUrl;
  final String? logoUrl;
  final List<PaywallFeature> features;
  final String ctaLabel;
  final String? highlightPlanIdentifier;
  final bool showRestore;
  final bool showCloseButton;

  /// Hides only the disclaimer. The legal links are always drawn.
  final bool showFooter;
  final bool showPlanStatus;
  final PaywallFooter footer;
}

class PaywallPlanOverride {
  const PaywallPlanOverride({this.badge, this.subtitle});
  final String? badge;
  final String? subtitle;
}

/// A paywall designed in the Subfay dashboard (paywall config v1).
class PaywallConfig {
  const PaywallConfig({
    this.version = 1,
    this.template = PaywallTemplate.comparison,
    this.theme = const PaywallTheme(),
    this.content = const PaywallContent(),
    this.planOverrides = const {},
  });

  final int version;
  final String template;
  final PaywallTheme theme;
  final PaywallContent content;
  final Map<String, PaywallPlanOverride> planOverrides;

  /// Parses the dashboard JSON. Null when empty, unreadable or a newer version
  /// this SDK does not know, so the app shows its own screen. Unknown fields
  /// and wrong types are ignored.
  static PaywallConfig? parse(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    Map<String, dynamic> o;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return null;
      o = decoded;
    } catch (_) {
      return null;
    }
    final version = o['version'] is num ? (o['version'] as num).toInt() : 1;
    if (version > 1) return null;

    String? s(Map<String, dynamic> m, String k) => m[k] is String ? m[k] as String : null;
    bool? b(Map<String, dynamic> m, String k) => m[k] is bool ? m[k] as bool : null;
    Map<String, dynamic>? obj(Map<String, dynamic> m, String k) =>
        m[k] is Map<String, dynamic> ? m[k] as Map<String, dynamic> : null;

    const d = PaywallTheme();
    final t = obj(o, 'theme');
    final theme = t == null
        ? d
        : PaywallTheme(
            primaryColor: s(t, 'primaryColor') ?? d.primaryColor,
            backgroundColor: s(t, 'backgroundColor') ?? d.backgroundColor,
            textColor: s(t, 'textColor') ?? d.textColor,
            mutedTextColor: s(t, 'mutedTextColor') ?? d.mutedTextColor,
            cornerRadius: t['cornerRadius'] is num ? (t['cornerRadius'] as num).toDouble() : d.cornerRadius,
            font: s(t, 'font') ?? d.font,
          );
    const dc = PaywallContent();
    final c = obj(o, 'content');
    PaywallContent content = dc;
    if (c != null) {
      final f = obj(c, 'footer');
      content = PaywallContent(
        title: s(c, 'title') ?? '',
        subtitle: s(c, 'subtitle') ?? '',
        heroImageUrl: s(c, 'heroImageUrl'),
        logoUrl: s(c, 'logoUrl'),
        features: c['features'] is List
            ? (c['features'] as List)
                .whereType<Map<String, dynamic>>()
                .map((x) => PaywallFeature(icon: s(x, 'icon') ?? '', text: s(x, 'text') ?? ''))
                .toList()
            : const [],
        ctaLabel: s(c, 'ctaLabel') ?? dc.ctaLabel,
        highlightPlanIdentifier: s(c, 'highlightPlanIdentifier'),
        showRestore: b(c, 'showRestore') ?? true,
        showCloseButton: b(c, 'showCloseButton') ?? true,
        showFooter: b(c, 'showFooter') ?? true,
        showPlanStatus: b(c, 'showPlanStatus') ?? true,
        footer: f == null
            ? const PaywallFooter()
            : PaywallFooter(termsUrl: s(f, 'termsUrl'), privacyUrl: s(f, 'privacyUrl'), disclaimer: s(f, 'disclaimer')),
      );
    }
    final overrides = <String, PaywallPlanOverride>{};
    final po = obj(o, 'planOverrides');
    po?.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        overrides[key] = PaywallPlanOverride(badge: s(value, 'badge'), subtitle: s(value, 'subtitle'));
      }
    });
    return PaywallConfig(
      version: version,
      template: s(o, 'template') ?? PaywallTemplate.comparison,
      theme: theme,
      content: content,
      planOverrides: overrides,
    );
  }
}

enum PlanStatus {
  none(''),
  current('Current plan'),
  upgrade('Upgrade \u2191'),
  downgrade('Downgrade \u2193');

  const PlanStatus(this.label);
  final String label;
}

/// The paywall's behaviour without any UI: the starting selection, which
/// plans can be chosen, Current/Upgrade/Downgrade labels, badges, the button
/// text, and whether the button may be pressed. `SubfayPaywall` draws from
/// this; use it directly for your own screen that behaves the same way.
class PaywallState {
  PaywallState({this.offering, this.prices = const {}, String? selected})
      : config = offering?.paywall?.parsedConfig,
        plans = offering?.plans ?? const [] {
    selectedPlanIdentifier = selected ?? _initialSelection();
  }

  final CurrentOffering? offering;

  /// Store prices by product id.
  final Map<String, StoreProduct> prices;
  final PaywallConfig? config;
  final List<OfferingPlan> plans;
  late final String? selectedPlanIdentifier;

  String? get currentPlanIdentifier => offering?.currentPlan?.identifier;
  bool get hasPaywall => config != null;
  String get template => config?.template ?? PaywallTemplate.comparison;

  OfferingPlan? get selectedPlan {
    for (final p in plans) {
      if (p.identifier == selectedPlanIdentifier) return p;
    }
    for (final p in plans) {
      if (p.identifier != currentPlanIdentifier) return p;
    }
    return plans.isEmpty ? null : plans.first;
  }

  /// The plan the "single" template shows: the highlighted one, else the first.
  OfferingPlan? get highlightPlan {
    final id = config?.content.highlightPlanIdentifier;
    for (final p in plans) {
      if (p.identifier == id) return p;
    }
    return plans.isEmpty ? null : plans.first;
  }

  bool get _statusEnabled =>
      config?.content.showPlanStatus != false &&
      (currentPlanIdentifier ?? '').isNotEmpty &&
      offering?.currentPlan != null;

  PlanStatus status(OfferingPlan plan) {
    final current = offering?.currentPlan;
    if (!_statusEnabled || current == null) return PlanStatus.none;
    if (plan.identifier == currentPlanIdentifier) return PlanStatus.current;
    if (plan.grade > current.grade) return PlanStatus.upgrade;
    if (plan.grade < current.grade) return PlanStatus.downgrade;
    return PlanStatus.none;
  }

  /// The user's current plan cannot be bought again.
  bool canSelect(OfferingPlan plan) => status(plan) != PlanStatus.current;

  bool isSelected(OfferingPlan plan) => selectedPlanIdentifier == plan.identifier && status(plan) != PlanStatus.current;

  /// A copy with [plan] selected. The current plan is not selectable; then this state is returned.
  PaywallState selecting(OfferingPlan plan) {
    if (!canSelect(plan) || !plans.any((p) => p.identifier == plan.identifier)) return this;
    return PaywallState(offering: offering, prices: prices, selected: plan.identifier);
  }

  PaywallState withPrices(Map<String, StoreProduct> prices) =>
      PaywallState(offering: offering, prices: prices, selected: selectedPlanIdentifier);

  String? badge(OfferingPlan plan) =>
      _nonEmpty(config?.planOverrides[plan.identifier]?.badge) ?? _nonEmpty(plan.promoBadge);

  String? subtitle(OfferingPlan plan) =>
      _nonEmpty(config?.planOverrides[plan.identifier]?.subtitle) ?? _nonEmpty(plan.promoDescription);

  /// The store's localized price for the plan's first product, or null while
  /// unknown. The server never sends a price.
  String? price(OfferingPlan plan) {
    final id = plan.storeProductId;
    return id == null ? null : prices[id]?.displayPrice;
  }

  /// "Upgrade", "Downgrade", or the designed call to action (default "Continue").
  String get ctaLabel {
    final plan = selectedPlan;
    final s = plan == null ? null : status(plan);
    if (s == PlanStatus.upgrade) return 'Upgrade';
    if (s == PlanStatus.downgrade) return 'Downgrade';
    return _nonEmpty(config?.content.ctaLabel) ?? 'Continue';
  }

  /// The purchase button works only when a plan is chosen, it is not the
  /// current plan, and the store gave its price: nobody should be charged an
  /// amount they could not see.
  bool get canPurchase {
    final plan = selectedPlan;
    return plan != null && canSelect(plan) && price(plan) != null;
  }

  String? get termsUrl => httpUrl(config?.content.footer.termsUrl);
  String? get privacyUrl => httpUrl(config?.content.footer.privacyUrl);

  /// A subscription is on sale without both legal links. The paywall warns in debug builds.
  bool get isMissingLegalLinks {
    final sellsSubscription = plans.any((p) => p.products.any((x) => x.type.toLowerCase() == 'subscription'));
    return sellsSubscription && (termsUrl == null || privacyUrl == null);
  }

  String? _initialSelection() {
    final selectable = plans.where((p) => p.identifier != currentPlanIdentifier).toList();
    final highlight = config?.content.highlightPlanIdentifier;
    if (highlight != null && highlight.isNotEmpty && selectable.any((p) => p.identifier == highlight)) {
      return highlight;
    }
    if (selectable.isNotEmpty) return selectable.first.identifier;
    return plans.isEmpty ? null : plans.first.identifier;
  }

  /// Only http and https links with a host; anything else is dropped.
  static String? httpUrl(String? raw) {
    final value = raw?.trim();
    if (value == null || value.isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty) return value;
    return null;
  }

  static String? _nonEmpty(String? s) => s == null || s.trim().isEmpty ? null : s;
}
