import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/launch/launch_bootstrap.dart';
import '../../design_system/design_system.dart';
import '../../i18n/app_localizations.dart';
import 'launch_keys.dart';

enum LaunchLegalDocument { privacy, terms }

const String launchSupportEmailFallback = launchDefaultSupportEmail;

class LaunchLegalSection {
  const LaunchLegalSection(this.heading, this.body);
  final String heading;
  final String body;
}

class LaunchLegalContent {
  const LaunchLegalContent({
    required this.title,
    required this.updated,
    required this.intro,
    required this.sections,
  });
  final String title;
  final String updated;
  final String intro;
  final List<LaunchLegalSection> sections;
}

LaunchLegalContent launchLegalContent(
  LaunchLegalDocument document, {
  String supportEmail = launchSupportEmailFallback,
}) {
  final String email = supportEmail.trim().isEmpty
      ? launchSupportEmailFallback
      : supportEmail.trim();
  switch (document) {
    case LaunchLegalDocument.privacy:
      return LaunchLegalContent(
        title: 'Privacy Policy',
        updated: 'Last updated: December 2026',
        intro:
            'Midnight FM is an AI-generated radio station ("Midnight FM", "we", "us"). This policy explains what we handle when you listen, send a song idea, or report something. We keep data collection to what the station needs to operate.',
        sections: <LaunchLegalSection>[
          const LaunchLegalSection(
            '18+ only',
            'Midnight FM is for adults aged 18 and older. We do not knowingly collect personal information from anyone under 18. If you believe a minor has sent us information, contact us and we will delete it.',
          ),
          const LaunchLegalSection(
            'Listening to the station',
            'No account needed · No name or email required. To play the station, the app fetches public station settings, the current song timeline and audio files from our content delivery network. Our servers process standard technical logs such as IP address, device type, user agent and timestamps to deliver the service, prevent abuse and keep the station reliable. Your liked songs and recently played list are stored on your device only, not on our servers.',
          ),
          const LaunchLegalSection(
            'Song ideas and your guest pass',
            'When you send a song idea, we store the words you submit (up to 300 characters) so we can match them to the songbook, add them to the show, or tell you when we cannot use them. Please do not include sensitive personal information. To apply fair daily limits, the app keeps a guest pass in your device\'s secure storage (Keychain on iOS, Android Keystore on Android). It is not an account and does not contain your name or email address.',
          ),
          const LaunchLegalSection(
            'Reports and moderation',
            'When you report a song or a request, we store the reason you choose, any optional details you provide (up to 1,000 characters) and the identifier of the content so our team can review it. Reports help us remove content that breaks our rules.',
          ),
          const LaunchLegalSection(
            'Rate limits and hashed identifiers',
            'To prevent abuse, daily counts for song ideas and reports use a one-way keyed hash derived from your IP address. We do not use the raw IP address as the limit key. Server logs and counters are kept only as long as needed to operate the station, prevent abuse and meet legal obligations.',
          ),
          const LaunchLegalSection(
            'Voice call-in and your microphone',
            'Voice call-in and microphone recording are not offered in this version of the app. The app does not request access to your microphone and does not record, send or keep microphone audio.',
          ),
          const LaunchLegalSection(
            'AI-generated content',
            'All music, any vocals and captions on Midnight FM are made with artificial intelligence. All vocals are synthetic; there are no live human hosts or live callers. We identify AI-generated content in the app. AI can be inaccurate, incomplete or surprising. It is for entertainment and is not professional advice.',
          ),
          const LaunchLegalSection(
            'Sharing and service providers',
            'We use infrastructure providers for hosting, databases, media delivery and monitoring. They process data on our behalf to run the service. We do not sell personal information, and we do not share it for cross-context behavioural advertising. We may disclose information if required by law or to protect the rights and safety of our users.',
          ),
          LaunchLegalSection(
            'Your choices and contact',
            'You can ask us to access, correct or delete the song ideas and reports linked to your guest pass, or ask a privacy question, by emailing $email. Deleting the app removes Liked and Recent from this device. The guest pass expires after 30 days; on iOS a copy may remain in the Keychain after the app is deleted, and you can email us to ask for data linked to it to be deleted sooner. We may update this policy; material changes will appear here and in the app.',
          ),
        ],
      );
    case LaunchLegalDocument.terms:
      return LaunchLegalContent(
        title: 'Terms of Use',
        updated: 'Last updated: December 2026',
        intro:
            'These Terms of Use govern your use of the Midnight FM app and station. By entering the station or using any feature, you agree to these terms. If you do not agree, please do not use the service.',
        sections: <LaunchLegalSection>[
          const LaunchLegalSection(
            'Eligibility',
            'You must be at least 18 years old to use Midnight FM. By using the service you confirm that you meet this requirement.',
          ),
          const LaunchLegalSection(
            'The service',
            'Midnight FM is a radio station. Music, any vocals and captions are made with AI. All vocals are synthetic; there are no live human hosts or live callers. We play songs from the station songbook and may offer song ideas, reporting and other features. Features can change, be limited by daily limits, or pause for maintenance. No account is needed to listen. The station is a live broadcast: the progress display is read-only, you cannot seek or skip ahead, and pressing play after a pause rejoins the live station at its current point.',
          ),
          const LaunchLegalSection(
            'AI-generated content and licence to listen',
            'All music, any vocals and captions are made with AI. All vocals are synthetic; there are no live human hosts or live callers. We grant you a limited, personal, non-exclusive, non-transferable, revocable licence to listen to the station for personal, non-commercial use. You may not download, copy, redistribute, resell or publicly perform the audio or station content except as expressly permitted by law.',
          ),
          const LaunchLegalSection(
            'Your requests',
            'You keep ownership of the words you send as a song idea. You give us a non-exclusive licence to use, store, match, schedule, create and moderate that text as needed to run the service. Please do not submit content that is unlawful, hateful, harassing, sexually explicit, violent, misleading, infringing, or that contains another person\'s private information. We may filter, refuse, shorten or remove ideas, and daily limits apply per listener and per station.',
          ),
          const LaunchLegalSection(
            'Reporting and moderation',
            'You can report songs or requests that you believe break these terms. We review reports and may remove or restore content at our discretion, including through automated takedown tools. Abuse of the reporting system is not allowed.',
          ),
          const LaunchLegalSection(
            'Acceptable use',
            'You agree not to scrape or bulk-download the service, reverse engineer protected parts of it, bypass limits, passes or security controls, interfere with other listeners, or use the station for unlawful purposes.',
          ),
          const LaunchLegalSection(
            'Disclaimers',
            'The service is provided "as is" and "as available". AI-generated content may be inaccurate, surprising or unsuitable for your purpose. To the maximum extent permitted by law, we disclaim all warranties, express or implied, including merchantability, fitness for a particular purpose and non-infringement.',
          ),
          const LaunchLegalSection(
            'Limitation of liability',
            'To the maximum extent permitted by law, Midnight FM is not liable for indirect, incidental, special, consequential or punitive damages, or for lost data or profits, arising from your use of the service. Nothing in these terms limits rights that cannot be limited by law.',
          ),
          const LaunchLegalSection(
            'Changes and termination',
            'We may modify, suspend or discontinue all or part of the service, and may update these terms. Material changes will be reflected here. Continued use after an update means you accept the revised terms.',
          ),
          LaunchLegalSection(
            'Contact',
            'Questions about these terms can be sent to $email.',
          ),
        ],
      );
  }
}

/// Full-screen in-app legal reader (Privacy Policy / Terms of Use). The
/// binding legal body stays English; its surrounding chrome is localized and
/// the page says so.
class LaunchLegalPage extends StatelessWidget {
  const LaunchLegalPage({
    super.key,
    required this.document,
    this.supportEmail = launchSupportEmailFallback,
  });

  final LaunchLegalDocument document;
  final String supportEmail;

  @override
  Widget build(BuildContext context) {
    final content = launchLegalContent(document, supportEmail: supportEmail);
    final RadioPalette palette = RadioPalette.paper;
    final AppLocalizations l10n = AppLocalizations.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _paperOverlayStyle,
      child: RadioSurfaceScope(
        surface: RadioSurface.paper,
        child: Scaffold(
          backgroundColor: palette.base,
          body: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              AtmosphereBackdrop.request(
                imageAsset: 'assets/images/atmosphere_paper.jpg',
                scrimOpacity: 0.48,
              ),
              SafeArea(
                child: Column(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 24, 4),
                      child: Row(
                        children: <Widget>[
                          LineIconButton(
                            key: LaunchKeys.legalBackButton,
                            icon: RadioGlyph.arrowLeft,
                            label: l10n.t('Back'),
                            onPressed: () => Navigator.of(context).maybePop(),
                            surface: RadioSurface.paper,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: RadioEyebrow(
                              l10n.t('Midnight FM · Legal'),
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: RadioSpacing.maxContentWidth,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  l10n.t(content.title),
                                  key: LaunchKeys.legalPageTitle,
                                  style: RadioTypography.displayL.copyWith(
                                    color: palette.text,
                                    fontSize: 36,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  l10n.t(content.updated),
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  l10n.t(
                                    'This legal document is currently available in English only.',
                                  ),
                                  key: LaunchKeys.legalLanguageNotice,
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Container(height: 1, color: palette.line),
                                const SizedBox(height: 18),
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        content.intro,
                                        style: RadioTypography.body.copyWith(
                                          color: palette.text.withValues(
                                            alpha: 0.9,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                      for (
                                        int i = 0;
                                        i < content.sections.length;
                                        i++
                                      ) ...<Widget>[
                                        Text(
                                          content.sections[i].heading,
                                          style: RadioTypography.titleS
                                              .copyWith(
                                                color: palette.text,
                                                fontSize: 19,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          content.sections[i].body,
                                          key: i == 0
                                              ? LaunchKeys.legalBody
                                              : null,
                                          style: RadioTypography.bodySmall
                                              .copyWith(
                                                color: palette.text.withValues(
                                                  alpha: 0.84,
                                                ),
                                                height: 1.65,
                                              ),
                                        ),
                                        const SizedBox(height: 22),
                                      ],
                                    ],
                                  ),
                                ),
                                Container(height: 1, color: palette.line),
                                const SizedBox(height: 16),
                                Text(
                                  l10n.t(
                                    'Midnight FM · AI-generated music · 18+ only',
                                  ),
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  l10n.t('Contact: {email}', <String, Object?>{
                                    'email': supportEmail,
                                  }),
                                  style: RadioTypography.caption.copyWith(
                                    color: palette.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const SystemUiOverlayStyle _paperOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.dark,
  statusBarBrightness: Brightness.light,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.dark,
  systemNavigationBarDividerColor: Colors.transparent,
);
