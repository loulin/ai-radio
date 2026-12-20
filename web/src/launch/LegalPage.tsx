import type { ReactNode } from 'react';
import { ArrowLeft } from 'lucide-react';
import type { BootstrapConfig } from './bootstrap';
import { legalHref } from './bootstrap';
import { LaunchFooter } from './Footer';
import { interpolateNodes, useI18n } from './i18n';

interface LegalPageProps {
  kind: 'privacy' | 'terms';
  config: BootstrapConfig;
}

interface SectionProps {
  id: string;
  heading: string;
  children: ReactNode;
}

function Section({ id, heading, children }: SectionProps) {
  return (
    <section className="launch-legal__section" aria-labelledby={id}>
      <h2 id={id}>{heading}</h2>
      {children}
    </section>
  );
}

function ContactLine({ config }: { config: BootstrapConfig }) {
  return (
    <p>
      Questions, requests about your data, or a concern about content? Email us at{' '}
      <a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a>.
    </p>
  );
}

function PrivacyContent({ config }: { config: BootstrapConfig }) {
  return (
    <>
      <p className="launch-legal__lede">
        Midnight FM is an AI-made late-night radio station. This policy explains what we collect when you listen,
        request a song, report content, or simply open this website. It is written to be short and plain.
      </p>

      <div className="launch-legal__glance" aria-label="Privacy at a glance">
        <p className="launch-legal__glance-title">At a glance</p>
        <ul>
          <li>No account needed · No name or email required. Listening does not require a sign-in.</li>
          <li>We store the song-request prompt or library track identifier you choose to send.</li>
          <li>A guest pass kept in a cookie, and a keyed hash of your IP address, are used to enforce daily limits.</li>
          <li>Voice call-in is not offered in this release. The app does not request microphone access.</li>
          <li>Music, any vocals and lyrics on Midnight FM are made with AI, and the station tells you so. All vocals are synthetic; there are no live human hosts or live callers.</li>
        </ul>
      </div>

      <Section id="privacy-collect" heading="1. What we collect">
        <h3>Song requests</h3>
        <p>
          When you send a text request we store the prompt text. When you request a track from the library we store its track identifier
          instead. We also store the request outcome (a library pick, a new song in the studio, or no match), its status and timestamps.
          Please do not put personal information into a prompt: song requests may become a track that is broadcast publicly.
        </p>
        <h3>Guest pass cookie</h3>
        <p>
          To request a song or send a report, we give your browser a signed guest pass in an HttpOnly cookie named <code>ai_radio_guest</code>.
          It contains a random identifier, an issue time and an expiry (30 days). It carries no name, email or other personal details. We never
          write the pass to local storage, and you can clear the cookie in your browser at any time.
        </p>
        <h3>Rate limiting</h3>
        <p>
          We store a keyed hash (HMAC) of your IP address together with the date to enforce daily limits for sessions, requests and reports.
          We do not store your raw IP address for this purpose. The hash cannot be reversed into your address.
        </p>
        <h3>Logs</h3>
        <p>
          Like most websites, our servers keep ordinary technical logs — request path, timestamp, IP address, browser user agent and error
          details — for a short period for security, debugging and abuse prevention.
        </p>
        <h3>Content reports</h3>
        <p>
          If you report a track, we store the reason you chose, any details you write, the track or request you reported, and a short reference id.
        </p>
        <h3>Local storage in your browser</h3>
        <p>
          This site keeps a small cache in your browser so it can start quickly and keep playing when the network is slow: the station&apos;s
          basic settings, its current switches and a backup playlist. It also keeps the tracks you like and your recently played songs (up to 20)
          in local storage on this device only, so the Library can show them; these lists are not sent to us and are not tied to an account.
          Those caches contain no token and no personal profile. You can remove them by clearing site storage in your browser. We do not use
          advertising trackers and we do not sell personal data.
        </p>
      </Section>

      <Section id="privacy-use" heading="2. How we use information">
        <ul>
          <li>To play the station and keep every listener on the same schedule.</li>
          <li>To schedule, match or generate your song request and show its status.</li>
          <li>To enforce daily limits and prevent abuse of the guest pass.</li>
          <li>To review content reports and take tracks down when needed.</li>
          <li>To keep the service secure, diagnose errors and comply with the law.</li>
        </ul>
      </Section>

      <Section id="privacy-voice" heading="3. Voice call-in and microphones">
        <p>
          Voice call-in is not offered in this release. The app does not request microphone access and does not record audio from your
          microphone.
        </p>
      </Section>

      <Section id="privacy-ai" heading="4. AI-generated content">
        <p>
          Every track on Midnight FM is made with AI, and the station tells you so. Music and lyrics are synthetic and may be inaccurate or
          unexpected. All vocals are synthetic; there are no live human hosts or live callers. Requests you submit may become a publicly broadcast track, either a library
          pick or a new song made for you.
          You can report content you believe is unlawful or harmful from the player or the library at any time.
        </p>
      </Section>

      <Section id="privacy-storage" heading="5. Cookies, local storage and retention">
        <ul>
          <li><code>ai_radio_guest</code> cookie: your guest pass, kept for 30 days.</li>
          <li>Local storage: cached station settings and backup playlist, plus your liked tracks and recently played list (last 20) on this device — no token, no personal profile.</li>
          <li>Daily rate-limit counters: kept only for the day they apply to.</li>
          <li>Reports: kept for as long as needed to review and act on them.</li>
          <li>Server logs: kept for a short operational period.</li>
        </ul>
      </Section>

      <Section id="privacy-rights" heading="6. Your choices and rights">
        <p>
          You can clear cookies and site storage from your browser at any time. To ask for access to, correction of, or deletion of information
          you sent us, or to object to processing, email <a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a>.
          We may need to confirm details of your request only to the extent needed to protect others. Depending on where you live, you may also
          have the right to complain to your local data protection authority.
        </p>
      </Section>

      <Section id="privacy-age" heading="7. Age requirement">
        <p>
          Midnight FM is for adults aged 18 and over. It is not directed to children, and we do not knowingly collect information from anyone
          under 18. If you believe a minor has used the service, contact us and we will delete the relevant information.
        </p>
      </Section>

      <Section id="privacy-changes" heading="8. Changes and contact">
        <p>
          We may update this policy as the station changes; the date at the top always shows the current version. If a change is material we
          will say so on this page. Questions or data requests: {' '}
          <a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a>.
        </p>
        <ContactLine config={config} />
      </Section>
    </>
  );
}

function TermsContent({ config }: { config: BootstrapConfig }) {
  return (
    <>
      <p className="launch-legal__lede">
        These Terms of Use govern your access to Midnight FM, an AI-made late-night radio station. By entering the station or using
        this website you agree to them. If you do not agree, please do not use the service.
      </p>

      <Section id="terms-eligibility" heading="1. Eligibility and acceptance">
        <p>
          You must be at least 18 years old to use Midnight FM. Use of the station means you confirm that you are 18 or older and accept these
          Terms together with our {' '}<a href={legalHref(config, 'privacy')}>Privacy Policy</a>.
        </p>
      </Section>

      <Section id="terms-service" heading="2. The service">
        <p>
          Midnight FM is a 24-hour radio station playing on a shared virtual timeline. The current track, the upcoming track and the schedule
          are the same for every listener. The live progress bar is display-only: this is a live broadcast and you cannot move forward or back
          within a song. Pausing stops playback on your own device; when you press play again, your player fetches the live station anew and
          rejoins whatever is on air at that moment, which may be a different song. You can also mute your device, but you cannot skip the
          shared schedule for other listeners. No account is needed, and we do not ask for your name or email. Song requests use a signed guest
          pass and are subject to daily limits. Some features may be experimental or temporarily unavailable and may change or be withdrawn at any time.
        </p>
      </Section>

      <Section id="terms-use" heading="3. Acceptable use">
        <p>You agree not to use Midnight FM to:</p>
        <ul>
          <li>send prompts or content that is unlawful, hateful, harassing, sexually exploitative of minors, defamatory or incites violence;</li>
          <li>impersonate another person, infringe copyright or other intellectual property rights, or post personal data of others;</li>
          <li>bypass limits, use automated scripts against the API, scrape the library, probe the service or disrupt other listeners;</li>
          <li>submit misleading content about real people, health, finances or elections, or present AI output as professional advice;</li>
          <li>interfere with the station, its infrastructure or its security.</li>
        </ul>
        <p>We may filter, reject, remove or refuse any request or content, and may restrict access, at our discretion.</p>
      </Section>

      <Section id="terms-requests" heading="4. Song requests and generated content">
        <p>
          You are responsible for what you submit. By sending a request you give us permission to use its text to match, generate, schedule,
          broadcast and promote a track on the station. Please do not put personal details in a request. Requests may be matched to existing
          library tracks, and a new song may be made only when the studio is able to. A request is not a guarantee that a track will be
          made or played. We do not promise confidentiality for content that is broadcast publicly.
        </p>
      </Section>

      <Section id="terms-ai" heading="5. AI-generated content disclaimer">
        <p>
          Music, any vocals and lyrics on Midnight FM are generated by artificial intelligence, and the station tells you so. All vocals are
          synthetic; there are no live human hosts or live callers. They may be inaccurate, biased, incomplete or surprising. They are for entertainment and are not professional, medical,
          legal or financial advice.
          We do not warrant the accuracy of any AI output. If you see something unlawful or harmful, please use the Report button.
        </p>
      </Section>

      <Section id="terms-report" heading="6. Reporting and moderation">
        <p>
          Every track can be reported from the player or the library. We review reports and may take a track down, remove it from the schedule and
          library, or restrict a guest pass&apos;s ability to make requests. We may keep a record of the report for moderation and legal purposes
          as described in the Privacy Policy.
        </p>
      </Section>

      <Section id="terms-warranty" heading="7. Availability and no warranty">
        <p>
          The station is provided on an “as is” and “as available” basis. Playback depends on your browser, network and third-party infrastructure
          such as CDNs and AI model providers. We may pause, change or discontinue the station or any feature, and we may perform maintenance at
          any time. To the fullest extent permitted by law we disclaim all warranties, whether express or implied, including fitness for a
          particular purpose and non-infringement.
        </p>
      </Section>

      <Section id="terms-liability" heading="8. Limitation of liability">
        <p>
          To the fullest extent permitted by law, Midnight FM and the people who operate it are not liable for any indirect, incidental, special or
          consequential damages, or for any loss of data, profits or goodwill, arising from your use of the service. Nothing in these Terms limits
          liability that cannot be limited under applicable law.
        </p>
      </Section>

      <Section id="terms-changes" heading="9. Changes, termination and contact">
        <p>
          We may update these Terms; the date at the top shows the current version. We may suspend or terminate access where these Terms are
          breached. These Terms are governed by the laws that apply where the operator is established, without affecting any consumer rights you
          have. Contact us at {' '}
          <a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a>.
        </p>
        <ContactLine config={config} />
      </Section>
    </>
  );
}

export function LegalPage({ kind, config }: LegalPageProps) {
  const { t } = useI18n();
  const isPrivacy = kind === 'privacy';
  const title = t(isPrivacy ? 'Privacy Policy' : 'Terms of Use');
  return (
    <div className="launch-legal" data-testid={`legal-${kind}`}>
      <header className="launch-masthead launch-legal__masthead">
        <a className="wordmark launch-wordmark" href="/" aria-label={t('Midnight FM — home')}>
          <span className="wordmark__name">MIDNIGHT <span className="wordmark__fm">FM</span></span>
          <span className="wordmark__tagline">{t('A RADIO FOR THE HOURS BETWEEN')}</span>
        </a>
        <a className="launch-legal__back" href="/"><ArrowLeft size={13} strokeWidth={1.5} aria-hidden="true" /> {t('Back to the radio')}</a>
      </header>
      <main className="launch-legal__body">
        <span className="launch-rule" aria-hidden="true" />
        <h1>{title}</h1>
        <p className="launch-legal__meta">Effective 19 December 2026 · Version 1.0 · 18+</p>
        <p className="launch-legal__notice" data-testid="legal-language-notice">{t('This legal text is currently available in English only.')}</p>
        {/* The binding legal text stays authoritative English, marked as such for assistive tech. */}
        <div className="launch-legal__document" lang="en" dir="ltr">
          {isPrivacy ? <PrivacyContent config={config} /> : <TermsContent config={config} />}
        </div>
        <div className="launch-legal__crosslink">
          <p>
            {interpolateNodes(t('See also our {link}.'), {
              link: (
                <a href={legalHref(config, isPrivacy ? 'terms' : 'privacy')}>
                  {t(isPrivacy ? 'Terms of Use' : 'Privacy Policy')}
                </a>
              ),
            })}
          </p>
        </div>
      </main>
      <LaunchFooter config={config} />
    </div>
  );
}
