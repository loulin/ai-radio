import 'package:flutter/widgets.dart';

/// Stable widget keys shared by widget and integration tests.
abstract final class LaunchKeys {
  // Welcome / gates
  static const Key splash = Key('launch_splash');
  static const Key welcomeGate = Key('welcome_gate');
  static const Key welcomeStartButton = Key('welcome_start_button');
  static const Key welcomeAiDisclosure = Key('welcome_ai_disclosure');
  static const Key welcomeAgeNote = Key('welcome_age_note');
  static const Key welcomePrivacyLink = Key('welcome_privacy_link');
  static const Key welcomeTermsLink = Key('welcome_terms_link');
  static const Key maintenanceGate = Key('maintenance_gate');
  static const Key maintenanceMessage = Key('maintenance_message');
  static const Key maintenanceRetryButton = Key('maintenance_retry_button');
  static const Key updateGate = Key('update_gate');
  static const Key updateRetryButton = Key('update_retry_button');
  static const Key updateStoreButton = Key('update_store_button');

  // Shell chrome
  static const Key shell = Key('launch_shell');
  static const Key tabOnAir = Key('tab_on_air');
  static const Key tabRequest = Key('tab_request');
  static const Key tabLibrary = Key('tab_library');
  static const Key settingsButton = Key('settings_button');

  // On Air
  static const Key onAirView = Key('on_air_view');
  static const Key onAirStatusLabel = Key('on_air_status_label');
  static const Key onAirAiNote = Key('on_air_ai_note');
  static const Key onAirTrackTitle = Key('on_air_track_title');
  static const Key onAirTrackCaption = Key('on_air_track_caption');
  static const Key onAirProgressBar = Key('on_air_progress_bar');
  static const Key onAirProgressWave = Key('on_air_progress_wave');
  static const Key onAirPosition = Key('on_air_position');
  static const Key onAirDuration = Key('on_air_duration');
  static const Key onAirPlayPause = Key('on_air_play_pause');
  static const Key onAirMuteButton = Key('on_air_mute_button');
  static const Key onAirReportButton = Key('on_air_report_button');
  static const Key onAirMoreButton = Key('on_air_more_button');
  static const Key onAirMoreSheet = Key('on_air_more_sheet');
  static const Key onAirFavouriteButton = Key('on_air_favourite_button');
  static const Key onAirShareButton = Key('on_air_share_button');
  static const Key onAirPausedHint = Key('on_air_paused_hint');
  static const Key onAirSleepCountdown = Key('on_air_sleep_countdown');
  static const Key onAirSleepCancel = Key('on_air_sleep_cancel');
  static const Key onAirMenuShare = Key('on_air_menu_share');
  static const Key onAirMenuSleep = Key('on_air_menu_sleep');
  static const Key onAirNextTitle = Key('on_air_next_title');
  static const Key onAirNotice = Key('on_air_notice');
  static const Key onAirError = Key('on_air_error');
  static const Key onAirRetryButton = Key('on_air_retry_button');
  static const Key onAirFallbackNotice = Key('on_air_fallback_notice');
  static const Key onAirPrivacyLink = Key('on_air_privacy_link');
  static const Key onAirTermsLink = Key('on_air_terms_link');

  // Request
  static const Key requestView = Key('request_view');
  static const Key requestPromptInput = Key('request_prompt_input');
  static const Key requestSubmitButton = Key('request_submit_button');
  static const Key requestDisabledNotice = Key('request_disabled_notice');
  static const Key requestResultCard = Key('request_result_card');
  static const Key requestResultOutcome = Key('request_result_outcome');
  static const Key requestResultTitle = Key('request_result_title');
  static const Key requestResultEta = Key('request_result_eta');
  static const Key requestResultReason = Key('request_result_reason');
  static const Key requestResultStatus = Key('request_result_status');
  static const Key requestBroadcastNotice = Key('request_broadcast_notice');
  static const Key requestError = Key('request_error');
  static const Key requestRetryButton = Key('request_retry_button');
  static const Key requestPrivacyLink = Key('request_privacy_link');
  static const Key requestResultShareButton = Key(
    'request_result_share_button',
  );

  static Key requestExample(int index) => Key('request_example_$index');
  static Key requestSimilarTrack(String id) => Key('request_similar_track_$id');
  static Key requestSimilarButton(String id) =>
      Key('request_similar_button_$id');

  // Library
  static const Key libraryView = Key('library_view');
  static const Key librarySearchInput = Key('library_search_input');
  static const Key librarySearchClear = Key('library_search_clear');
  static const Key libraryCount = Key('library_count');
  static const Key libraryLoading = Key('library_loading');
  static const Key libraryError = Key('library_error');
  static const Key libraryRetryButton = Key('library_retry_button');
  static const Key libraryEmpty = Key('library_empty');
  static const Key libraryList = Key('library_list');
  static const Key libraryLoadMore = Key('library_load_more');

  static const Key libraryTabSongbook = Key('library_tab_songbook');
  static const Key libraryTabLiked = Key('library_tab_liked');
  static const Key libraryTabRecent = Key('library_tab_recent');
  static const Key libraryLocalNote = Key('library_local_note');
  static const Key libraryLocalEmpty = Key('library_local_empty');

  static Key libraryTrack(String id) => Key('library_track_$id');
  static Key libraryReport(String id) => Key('library_report_$id');
  static Key libraryRequest(String id) => Key('library_request_$id');
  static Key libraryRowMore(String id) => Key('library_row_more_$id');
  static Key libraryFavourite(String id) => Key('library_favourite_$id');
  static Key libraryRequestMessage(String id) =>
      Key('library_request_message_$id');
  static Key libraryRequestError(String id) => Key('library_request_error_$id');

  // Sleep timer sheet
  static const Key sleepTimerSheet = Key('sleep_timer_sheet');
  static const Key sleepTimerCountdown = Key('sleep_timer_countdown');
  static const Key sleepTimerCancel = Key('sleep_timer_cancel');
  static const Key sleepTimerClose = Key('sleep_timer_close');

  static Key sleepTimerOption(int minutes) => Key('sleep_timer_$minutes');
  static const Key sleepTimerDebug45Seconds = Key(
    'sleep_timer_debug_45_seconds',
  );

  // Report sheet
  static const Key reportSheet = Key('report_sheet');
  static const Key reportDetailsInput = Key('report_details_input');
  static const Key reportSubmitButton = Key('report_submit_button');
  static const Key reportError = Key('report_error');
  static const Key reportSuccess = Key('report_success');
  static const Key reportDoneButton = Key('report_done_button');
  static const Key reportCloseButton = Key('report_close_button');

  static Key reportReason(String code) => Key('report_reason_$code');

  // Settings sheet
  static const Key settingsSheet = Key('settings_sheet');
  static const Key settingsCloseButton = Key('settings_close_button');
  static const Key settingsAiDisclosure = Key('settings_ai_disclosure');
  static const Key settingsPrivacyLink = Key('settings_privacy_link');
  static const Key settingsTermsLink = Key('settings_terms_link');
  static const Key settingsSupportEmail = Key('settings_support_email');
  static const Key settingsAppVersion = Key('settings_app_version');
  static const Key settingsDiagnostics = Key('settings_diagnostics');
  static const Key settingsLanguageRow = Key('settings_language_row');

  // Language picker sheet
  static const Key languageSheet = Key('language_sheet');
  static const Key languageSheetClose = Key('language_sheet_close');
  static const Key languageSheetCancel = Key('language_sheet_cancel');
  static Key languageOption(String tag) => Key('language_option_$tag');

  // Legal page
  static const Key legalBackButton = Key('legal_back_button');
  static const Key legalPageTitle = Key('legal_page_title');
  static const Key legalBody = Key('legal_body');
  static const Key legalLanguageNotice = Key('legal_language_notice');
}
