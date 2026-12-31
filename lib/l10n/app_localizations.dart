import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_hi.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_tr.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('hi'),
    Locale('pt'),
    Locale('ru'),
    Locale('tr'),
    Locale('zh'),
  ];

  /// No description provided for @accent_color.
  ///
  /// In en, this message translates to:
  /// **'Accent colour'**
  String get accent_color;

  /// No description provided for @search_trending.
  ///
  /// In en, this message translates to:
  /// **'Trending'**
  String get search_trending;

  /// No description provided for @dvr_record.
  ///
  /// In en, this message translates to:
  /// **'Record'**
  String get dvr_record;

  /// No description provided for @dvr_stop.
  ///
  /// In en, this message translates to:
  /// **'Stop recording'**
  String get dvr_stop;

  /// No description provided for @dvr_recording.
  ///
  /// In en, this message translates to:
  /// **'Recording…'**
  String get dvr_recording;

  /// No description provided for @dvr_saved.
  ///
  /// In en, this message translates to:
  /// **'Recording saved'**
  String get dvr_saved;

  /// No description provided for @dvr_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t record this stream'**
  String get dvr_failed;

  /// No description provided for @dvr_experimental.
  ///
  /// In en, this message translates to:
  /// **'DVR (experimental)'**
  String get dvr_experimental;

  /// No description provided for @dvr_experimental_hint.
  ///
  /// In en, this message translates to:
  /// **'Record a live channel while watching. Reliability depends on the provider stream.'**
  String get dvr_experimental_hint;

  /// No description provided for @epg_catchup_play.
  ///
  /// In en, this message translates to:
  /// **'Play from start'**
  String get epg_catchup_play;

  /// No description provided for @epg_catchup_unavailable.
  ///
  /// In en, this message translates to:
  /// **'Catch-up isn\'t available for this programme'**
  String get epg_catchup_unavailable;

  /// No description provided for @epg_section.
  ///
  /// In en, this message translates to:
  /// **'TV Guide (EPG)'**
  String get epg_section;

  /// No description provided for @epg_xmltv_url.
  ///
  /// In en, this message translates to:
  /// **'XMLTV guide URL'**
  String get epg_xmltv_url;

  /// No description provided for @epg_xmltv_hint.
  ///
  /// In en, this message translates to:
  /// **'Optional. A full programme guide (XMLTV) for the now/next timeline.'**
  String get epg_xmltv_hint;

  /// No description provided for @epg_refresh.
  ///
  /// In en, this message translates to:
  /// **'Save & refresh guide'**
  String get epg_refresh;

  /// No description provided for @epg_refreshed.
  ///
  /// In en, this message translates to:
  /// **'Guide updated ({count} programmes)'**
  String epg_refreshed(Object count);

  /// No description provided for @epg_refresh_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the guide'**
  String get epg_refresh_failed;

  /// No description provided for @epg_guide.
  ///
  /// In en, this message translates to:
  /// **'Guide'**
  String get epg_guide;

  /// No description provided for @set_reminder.
  ///
  /// In en, this message translates to:
  /// **'Remind me'**
  String get set_reminder;

  /// No description provided for @reminder_set.
  ///
  /// In en, this message translates to:
  /// **'Reminder set'**
  String get reminder_set;

  /// No description provided for @reminder_removed.
  ///
  /// In en, this message translates to:
  /// **'Reminder removed'**
  String get reminder_removed;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @parental_control.
  ///
  /// In en, this message translates to:
  /// **'Parental control'**
  String get parental_control;

  /// No description provided for @parental_enter_pin.
  ///
  /// In en, this message translates to:
  /// **'Enter PIN'**
  String get parental_enter_pin;

  /// No description provided for @parental_wrong_pin.
  ///
  /// In en, this message translates to:
  /// **'Wrong PIN'**
  String get parental_wrong_pin;

  /// No description provided for @parental_set_pin.
  ///
  /// In en, this message translates to:
  /// **'Set PIN'**
  String get parental_set_pin;

  /// No description provided for @parental_remove_pin.
  ///
  /// In en, this message translates to:
  /// **'Remove PIN'**
  String get parental_remove_pin;

  /// No description provided for @parental_lock_category.
  ///
  /// In en, this message translates to:
  /// **'Lock (parental)'**
  String get parental_lock_category;

  /// No description provided for @parental_pin_hint.
  ///
  /// In en, this message translates to:
  /// **'4-digit PIN'**
  String get parental_pin_hint;

  /// No description provided for @parental_locked_note.
  ///
  /// In en, this message translates to:
  /// **'Locked categories ask for the PIN when opened. Set a PIN to enable.'**
  String get parental_locked_note;

  /// No description provided for @amoled_dark.
  ///
  /// In en, this message translates to:
  /// **'AMOLED (pure black)'**
  String get amoled_dark;

  /// No description provided for @open_external_player.
  ///
  /// In en, this message translates to:
  /// **'Open in external player'**
  String get open_external_player;

  /// No description provided for @external_player_failed.
  ///
  /// In en, this message translates to:
  /// **'No external player found'**
  String get external_player_failed;

  /// No description provided for @reorder.
  ///
  /// In en, this message translates to:
  /// **'Reorder'**
  String get reorder;

  /// No description provided for @reorder_done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get reorder_done;

  /// No description provided for @screen_fit.
  ///
  /// In en, this message translates to:
  /// **'Screen fit'**
  String get screen_fit;

  /// No description provided for @fit_contain.
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get fit_contain;

  /// No description provided for @fit_cover.
  ///
  /// In en, this message translates to:
  /// **'Zoom'**
  String get fit_cover;

  /// No description provided for @fit_fill.
  ///
  /// In en, this message translates to:
  /// **'Stretch'**
  String get fit_fill;

  /// No description provided for @tmdb_onboarding_title.
  ///
  /// In en, this message translates to:
  /// **'Get the best artwork'**
  String get tmdb_onboarding_title;

  /// No description provided for @tmdb_onboarding_body.
  ///
  /// In en, this message translates to:
  /// **'Rensi uses TMDb to show posters and backdrops for your catalogue. Add your free TMDb API key for the richest experience, or skip — you can always add it later in Settings.'**
  String get tmdb_onboarding_body;

  /// No description provided for @tmdb_onboarding_skip.
  ///
  /// In en, this message translates to:
  /// **'Skip for now'**
  String get tmdb_onboarding_skip;

  /// No description provided for @cast_audio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get cast_audio;

  /// No description provided for @cast_subtitles.
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get cast_subtitles;

  /// No description provided for @cast_subtitles_off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get cast_subtitles_off;

  /// No description provided for @paste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// No description provided for @show_password.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get show_password;

  /// No description provided for @hide_password.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get hide_password;

  /// No description provided for @prebuffer_too_slow.
  ///
  /// In en, this message translates to:
  /// **'Connection too slow for this quality'**
  String get prebuffer_too_slow;

  /// No description provided for @prebuffer_preparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing…'**
  String get prebuffer_preparing;

  /// No description provided for @prebuffer_ready.
  ///
  /// In en, this message translates to:
  /// **'Ready for smooth playback'**
  String get prebuffer_ready;

  /// No description provided for @prebuffer_slow.
  ///
  /// In en, this message translates to:
  /// **'Slow connection'**
  String get prebuffer_slow;

  /// No description provided for @prebuffer_stalled.
  ///
  /// In en, this message translates to:
  /// **'No data — check your connection'**
  String get prebuffer_stalled;

  /// No description provided for @prebuffer_play_now.
  ///
  /// In en, this message translates to:
  /// **'Play now'**
  String get prebuffer_play_now;

  /// No description provided for @cast_gate_prompt.
  ///
  /// In en, this message translates to:
  /// **'Send this to your TV?'**
  String get cast_gate_prompt;

  /// No description provided for @cast_gate_play_now.
  ///
  /// In en, this message translates to:
  /// **'Play here'**
  String get cast_gate_play_now;

  /// No description provided for @cast_to_tv.
  ///
  /// In en, this message translates to:
  /// **'Cast to TV'**
  String get cast_to_tv;

  /// No description provided for @cast_sent_to_tv.
  ///
  /// In en, this message translates to:
  /// **'Sent to TV'**
  String get cast_sent_to_tv;

  /// No description provided for @cast_send_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send to TV'**
  String get cast_send_failed;

  /// No description provided for @cast_searching.
  ///
  /// In en, this message translates to:
  /// **'Searching for TVs on your network…'**
  String get cast_searching;

  /// No description provided for @cast_no_devices.
  ///
  /// In en, this message translates to:
  /// **'No TVs found. Make sure your TV has the app open and is on the same Wi-Fi.'**
  String get cast_no_devices;

  /// No description provided for @cast_choose_device.
  ///
  /// In en, this message translates to:
  /// **'Choose a TV'**
  String get cast_choose_device;

  /// No description provided for @cast_connecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get cast_connecting;

  /// No description provided for @cast_enter_pin.
  ///
  /// In en, this message translates to:
  /// **'Enter the code shown on your TV'**
  String get cast_enter_pin;

  /// No description provided for @cast_pair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get cast_pair;

  /// No description provided for @cast_pairing.
  ///
  /// In en, this message translates to:
  /// **'Pairing…'**
  String get cast_pairing;

  /// No description provided for @cast_wrong_pin.
  ///
  /// In en, this message translates to:
  /// **'Incorrect code. Try again.'**
  String get cast_wrong_pin;

  /// No description provided for @cast_playing_on.
  ///
  /// In en, this message translates to:
  /// **'Playing on'**
  String get cast_playing_on;

  /// No description provided for @cast_remote_hint.
  ///
  /// In en, this message translates to:
  /// **'Your phone is the remote'**
  String get cast_remote_hint;

  /// No description provided for @cast_stop.
  ///
  /// In en, this message translates to:
  /// **'Stop casting'**
  String get cast_stop;

  /// No description provided for @play.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get play;

  /// No description provided for @pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// No description provided for @cast_active.
  ///
  /// In en, this message translates to:
  /// **'Casting to TV'**
  String get cast_active;

  /// No description provided for @cast_error.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t connect to the TV'**
  String get cast_error;

  /// No description provided for @cast_retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get cast_retry;

  /// No description provided for @cast_tv_volume.
  ///
  /// In en, this message translates to:
  /// **'TV volume  {value}%'**
  String cast_tv_volume(int value);

  /// No description provided for @tv_standalone_section.
  ///
  /// In en, this message translates to:
  /// **'TV / Casting'**
  String get tv_standalone_section;

  /// No description provided for @tv_standalone_master_title.
  ///
  /// In en, this message translates to:
  /// **'Keep playing on the TV without the phone'**
  String get tv_standalone_master_title;

  /// No description provided for @tv_standalone_master_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Lets a trusted TV store your provider credentials, encrypted, so it can keep playing after you close the app. Off by default.'**
  String get tv_standalone_master_subtitle;

  /// No description provided for @pause_cast_on_call_title.
  ///
  /// In en, this message translates to:
  /// **'Pause the TV during a call'**
  String get pause_cast_on_call_title;

  /// No description provided for @pause_cast_on_call_subtitle.
  ///
  /// In en, this message translates to:
  /// **'While casting, an incoming call pauses playback on the TV and resumes it when the call ends.'**
  String get pause_cast_on_call_subtitle;

  /// No description provided for @tv_standalone_consent_title.
  ///
  /// In en, this message translates to:
  /// **'Keep the session on {device}?'**
  String tv_standalone_consent_title(String device);

  /// No description provided for @tv_standalone_consent_body.
  ///
  /// In en, this message translates to:
  /// **'Your {provider} credentials will be stored ENCRYPTED on the TV so you can keep watching without your phone. Risk: on a rooted or compromised TV they could be extracted, and PIN pairing is not proof against an attacker who captures the pairing (a known vulnerability).'**
  String tv_standalone_consent_body(String provider);

  /// No description provided for @tv_standalone_consent_accept.
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get tv_standalone_consent_accept;

  /// No description provided for @tv_standalone_consent_decline.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get tv_standalone_consent_decline;

  /// No description provided for @tv_standalone_revoke_empty.
  ///
  /// In en, this message translates to:
  /// **'No TV has stored credentials.'**
  String get tv_standalone_revoke_empty;

  /// No description provided for @tv_standalone_revoke_action.
  ///
  /// In en, this message translates to:
  /// **'Forget credentials on this TV'**
  String get tv_standalone_revoke_action;

  /// No description provided for @slogan.
  ///
  /// In en, this message translates to:
  /// **'IPTV Player'**
  String get slogan;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @search_live_stream.
  ///
  /// In en, this message translates to:
  /// **'Search live stream'**
  String get search_live_stream;

  /// No description provided for @search_movie.
  ///
  /// In en, this message translates to:
  /// **'Search movie'**
  String get search_movie;

  /// No description provided for @search_series.
  ///
  /// In en, this message translates to:
  /// **'Search series'**
  String get search_series;

  /// No description provided for @not_found_in_category.
  ///
  /// In en, this message translates to:
  /// **'No content found in this category'**
  String get not_found_in_category;

  /// No description provided for @live_stream_not_found.
  ///
  /// In en, this message translates to:
  /// **'No live stream found'**
  String get live_stream_not_found;

  /// No description provided for @movie_not_found.
  ///
  /// In en, this message translates to:
  /// **'No movie found'**
  String get movie_not_found;

  /// No description provided for @see_all.
  ///
  /// In en, this message translates to:
  /// **'View All'**
  String get see_all;

  /// No description provided for @popular_section_title.
  ///
  /// In en, this message translates to:
  /// **'Popular'**
  String get popular_section_title;

  /// No description provided for @popular_window_month.
  ///
  /// In en, this message translates to:
  /// **'This month'**
  String get popular_window_month;

  /// No description provided for @popular_window_year.
  ///
  /// In en, this message translates to:
  /// **'This year'**
  String get popular_window_year;

  /// No description provided for @popular_window_all_time.
  ///
  /// In en, this message translates to:
  /// **'All time'**
  String get popular_window_all_time;

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @info.
  ///
  /// In en, this message translates to:
  /// **'Info'**
  String get info;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @clear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @clear_all.
  ///
  /// In en, this message translates to:
  /// **'Clear All'**
  String get clear_all;

  /// No description provided for @day.
  ///
  /// In en, this message translates to:
  /// **'Day'**
  String get day;

  /// No description provided for @clear_all_confirmation_message.
  ///
  /// In en, this message translates to:
  /// **'Are you sure want to delete all history?'**
  String get clear_all_confirmation_message;

  /// No description provided for @try_again.
  ///
  /// In en, this message translates to:
  /// **'Try Again'**
  String get try_again;

  /// No description provided for @player_exit_press_back_again.
  ///
  /// In en, this message translates to:
  /// **'Press back again to exit'**
  String get player_exit_press_back_again;

  /// No description provided for @history.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get history;

  /// No description provided for @history_empty_message.
  ///
  /// In en, this message translates to:
  /// **'Your watched videos will appear here'**
  String get history_empty_message;

  /// No description provided for @live.
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get live;

  /// No description provided for @live_streams.
  ///
  /// In en, this message translates to:
  /// **'Live Streams'**
  String get live_streams;

  /// No description provided for @on_live.
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get on_live;

  /// No description provided for @other_channels.
  ///
  /// In en, this message translates to:
  /// **'Other Channels'**
  String get other_channels;

  /// No description provided for @movies.
  ///
  /// In en, this message translates to:
  /// **'Movies'**
  String get movies;

  /// No description provided for @movie.
  ///
  /// In en, this message translates to:
  /// **'Movie'**
  String get movie;

  /// No description provided for @series_singular.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get series_singular;

  /// No description provided for @series_plural.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get series_plural;

  /// No description provided for @category_id.
  ///
  /// In en, this message translates to:
  /// **'Category ID'**
  String get category_id;

  /// No description provided for @channel_information.
  ///
  /// In en, this message translates to:
  /// **'Channel Information'**
  String get channel_information;

  /// No description provided for @channel_id.
  ///
  /// In en, this message translates to:
  /// **'Channel ID'**
  String get channel_id;

  /// No description provided for @series_id.
  ///
  /// In en, this message translates to:
  /// **'Series ID'**
  String get series_id;

  /// No description provided for @quality.
  ///
  /// In en, this message translates to:
  /// **'Quality'**
  String get quality;

  /// No description provided for @stream_type.
  ///
  /// In en, this message translates to:
  /// **'Stream Type'**
  String get stream_type;

  /// No description provided for @format.
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get format;

  /// No description provided for @season.
  ///
  /// In en, this message translates to:
  /// **'Seasons'**
  String get season;

  /// No description provided for @episode_count.
  ///
  /// In en, this message translates to:
  /// **'{count} Episodes'**
  String episode_count(Object count);

  /// No description provided for @duration.
  ///
  /// In en, this message translates to:
  /// **'Duration: {duration}'**
  String duration(Object duration);

  /// No description provided for @episode_duration.
  ///
  /// In en, this message translates to:
  /// **'Episode Duration'**
  String get episode_duration;

  /// No description provided for @episode_duration_minutes.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String episode_duration_minutes(String minutes);

  /// No description provided for @creation_date.
  ///
  /// In en, this message translates to:
  /// **'Added Date'**
  String get creation_date;

  /// No description provided for @release_date.
  ///
  /// In en, this message translates to:
  /// **'Release Date'**
  String get release_date;

  /// No description provided for @genre.
  ///
  /// In en, this message translates to:
  /// **'Genre'**
  String get genre;

  /// No description provided for @cast.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get cast;

  /// No description provided for @director.
  ///
  /// In en, this message translates to:
  /// **'Director'**
  String get director;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @video_track.
  ///
  /// In en, this message translates to:
  /// **'Video Track'**
  String get video_track;

  /// No description provided for @audio_track.
  ///
  /// In en, this message translates to:
  /// **'Audio Track'**
  String get audio_track;

  /// No description provided for @speed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speed;

  /// No description provided for @load.
  ///
  /// In en, this message translates to:
  /// **'Load'**
  String get load;

  /// No description provided for @external_subtitle.
  ///
  /// In en, this message translates to:
  /// **'External subtitle'**
  String get external_subtitle;

  /// No description provided for @external_subtitle_url.
  ///
  /// In en, this message translates to:
  /// **'External subtitle (URL)'**
  String get external_subtitle_url;

  /// No description provided for @subtitle_track.
  ///
  /// In en, this message translates to:
  /// **'Subtitle Track'**
  String get subtitle_track;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @hold_ok_for_options.
  ///
  /// In en, this message translates to:
  /// **'Hold OK for audio & subtitles'**
  String get hold_ok_for_options;

  /// No description provided for @general_settings.
  ///
  /// In en, this message translates to:
  /// **'General Settings'**
  String get general_settings;

  /// No description provided for @app_language.
  ///
  /// In en, this message translates to:
  /// **'App Language'**
  String get app_language;

  /// No description provided for @continue_on_background.
  ///
  /// In en, this message translates to:
  /// **'Continue Playing in Background'**
  String get continue_on_background;

  /// No description provided for @continue_on_background_description.
  ///
  /// In en, this message translates to:
  /// **'Keep playing even when app is in the background'**
  String get continue_on_background_description;

  /// No description provided for @auto_pip_on_home.
  ///
  /// In en, this message translates to:
  /// **'Picture-in-Picture on home'**
  String get auto_pip_on_home;

  /// No description provided for @auto_pip_on_home_description.
  ///
  /// In en, this message translates to:
  /// **'Shrink the player to a floating window when you leave the app'**
  String get auto_pip_on_home_description;

  /// No description provided for @sleep_timer.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer'**
  String get sleep_timer;

  /// No description provided for @sleep_timer_off.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get sleep_timer_off;

  /// No description provided for @sleep_timer_minutes_suffix.
  ///
  /// In en, this message translates to:
  /// **'min'**
  String get sleep_timer_minutes_suffix;

  /// No description provided for @sleep_timer_hours_suffix.
  ///
  /// In en, this message translates to:
  /// **'h'**
  String get sleep_timer_hours_suffix;

  /// No description provided for @refresh_contents.
  ///
  /// In en, this message translates to:
  /// **'Refresh Content'**
  String get refresh_contents;

  /// No description provided for @subtitle_settings.
  ///
  /// In en, this message translates to:
  /// **'Subtitle Settings'**
  String get subtitle_settings;

  /// No description provided for @subtitle_settings_description.
  ///
  /// In en, this message translates to:
  /// **'Customize subtitle appearance'**
  String get subtitle_settings_description;

  /// No description provided for @sample_text.
  ///
  /// In en, this message translates to:
  /// **'Sample subtitle text\nIt will look like this'**
  String get sample_text;

  /// No description provided for @font_settings.
  ///
  /// In en, this message translates to:
  /// **'Font Settings'**
  String get font_settings;

  /// No description provided for @font_size.
  ///
  /// In en, this message translates to:
  /// **'Font Size'**
  String get font_size;

  /// No description provided for @font_height.
  ///
  /// In en, this message translates to:
  /// **'Line Height'**
  String get font_height;

  /// No description provided for @letter_spacing.
  ///
  /// In en, this message translates to:
  /// **'Letter Spacing'**
  String get letter_spacing;

  /// No description provided for @word_spacing.
  ///
  /// In en, this message translates to:
  /// **'Word Spacing'**
  String get word_spacing;

  /// No description provided for @padding.
  ///
  /// In en, this message translates to:
  /// **'Padding'**
  String get padding;

  /// No description provided for @color_settings.
  ///
  /// In en, this message translates to:
  /// **'Color Settings'**
  String get color_settings;

  /// No description provided for @text_color.
  ///
  /// In en, this message translates to:
  /// **'Text Color'**
  String get text_color;

  /// No description provided for @background_color.
  ///
  /// In en, this message translates to:
  /// **'Background Color'**
  String get background_color;

  /// No description provided for @style_settings.
  ///
  /// In en, this message translates to:
  /// **'Style Settings'**
  String get style_settings;

  /// No description provided for @font_weight.
  ///
  /// In en, this message translates to:
  /// **'Font Weight'**
  String get font_weight;

  /// No description provided for @thin.
  ///
  /// In en, this message translates to:
  /// **'Thin'**
  String get thin;

  /// No description provided for @normal.
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get normal;

  /// No description provided for @medium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get medium;

  /// No description provided for @bold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get bold;

  /// No description provided for @extreme_bold.
  ///
  /// In en, this message translates to:
  /// **'Extra Bold'**
  String get extreme_bold;

  /// No description provided for @text_align.
  ///
  /// In en, this message translates to:
  /// **'Text Alignment'**
  String get text_align;

  /// No description provided for @left.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get left;

  /// No description provided for @center.
  ///
  /// In en, this message translates to:
  /// **'Center'**
  String get center;

  /// No description provided for @right.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get right;

  /// No description provided for @justify.
  ///
  /// In en, this message translates to:
  /// **'Justify'**
  String get justify;

  /// No description provided for @pick_color.
  ///
  /// In en, this message translates to:
  /// **'Pick Color'**
  String get pick_color;

  /// No description provided for @my_playlists.
  ///
  /// In en, this message translates to:
  /// **'My Playlists'**
  String get my_playlists;

  /// No description provided for @create_new_playlist.
  ///
  /// In en, this message translates to:
  /// **'Create New Playlist'**
  String get create_new_playlist;

  /// No description provided for @loading_playlists.
  ///
  /// In en, this message translates to:
  /// **'Loading Playlists...'**
  String get loading_playlists;

  /// No description provided for @playlist_list.
  ///
  /// In en, this message translates to:
  /// **'Playlist List'**
  String get playlist_list;

  /// No description provided for @playlist_information.
  ///
  /// In en, this message translates to:
  /// **'Playlist Information'**
  String get playlist_information;

  /// No description provided for @playlist_name.
  ///
  /// In en, this message translates to:
  /// **'Playlist Name'**
  String get playlist_name;

  /// No description provided for @playlist_name_placeholder.
  ///
  /// In en, this message translates to:
  /// **'Name for your playlist'**
  String get playlist_name_placeholder;

  /// No description provided for @playlist_name_required.
  ///
  /// In en, this message translates to:
  /// **'Playlist name is required'**
  String get playlist_name_required;

  /// No description provided for @playlist_name_min_2.
  ///
  /// In en, this message translates to:
  /// **'Playlist should at least 2 character'**
  String get playlist_name_min_2;

  /// No description provided for @playlist_deleted.
  ///
  /// In en, this message translates to:
  /// **'{name} deleted'**
  String playlist_deleted(Object name);

  /// No description provided for @playlist_delete_confirmation_title.
  ///
  /// In en, this message translates to:
  /// **'Delete Playlist'**
  String get playlist_delete_confirmation_title;

  /// No description provided for @playlist_delete_confirmation_message.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete the playlist \'{name}\'?\nThis action cannot be undone.'**
  String playlist_delete_confirmation_message(Object name);

  /// No description provided for @empty_playlist_title.
  ///
  /// In en, this message translates to:
  /// **'No Playlist Yet'**
  String get empty_playlist_title;

  /// No description provided for @empty_playlist_message.
  ///
  /// In en, this message translates to:
  /// **'Start by creating your first playlist.\nYou can add playlists in Xtream Code or M3U format.'**
  String get empty_playlist_message;

  /// No description provided for @empty_playlist_button.
  ///
  /// In en, this message translates to:
  /// **'Create My First Playlist'**
  String get empty_playlist_button;

  /// No description provided for @favorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get favorites;

  /// No description provided for @see_all_favorites.
  ///
  /// In en, this message translates to:
  /// **'See All'**
  String get see_all_favorites;

  /// No description provided for @added_to_favorites.
  ///
  /// In en, this message translates to:
  /// **'Added to favorites'**
  String get added_to_favorites;

  /// No description provided for @removed_from_favorites.
  ///
  /// In en, this message translates to:
  /// **'Removed from favorites'**
  String get removed_from_favorites;

  /// No description provided for @action_save_to_list.
  ///
  /// In en, this message translates to:
  /// **'My List'**
  String get action_save_to_list;

  /// No description provided for @action_saved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get action_saved;

  /// No description provided for @remove_from_favorites.
  ///
  /// In en, this message translates to:
  /// **'Remove from Favorites'**
  String get remove_from_favorites;

  /// No description provided for @select_playlist_type.
  ///
  /// In en, this message translates to:
  /// **'Select Playlist Type'**
  String get select_playlist_type;

  /// No description provided for @select_playlist_message.
  ///
  /// In en, this message translates to:
  /// **'Choose the type of playlist you want to create'**
  String get select_playlist_message;

  /// No description provided for @xtream_code_title.
  ///
  /// In en, this message translates to:
  /// **'Connect with API URL, Username, and Password'**
  String get xtream_code_title;

  /// No description provided for @xtream_code_description.
  ///
  /// In en, this message translates to:
  /// **'Easily connect with information from your IPTV provider'**
  String get xtream_code_description;

  /// No description provided for @select_playlist_type_footer.
  ///
  /// In en, this message translates to:
  /// **'Your playlist information is securely stored on your device.'**
  String get select_playlist_type_footer;

  /// No description provided for @api_url.
  ///
  /// In en, this message translates to:
  /// **'API URL'**
  String get api_url;

  /// No description provided for @api_url_required.
  ///
  /// In en, this message translates to:
  /// **'API URL required'**
  String get api_url_required;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @username_placeholder.
  ///
  /// In en, this message translates to:
  /// **'Enter your username'**
  String get username_placeholder;

  /// No description provided for @username_required.
  ///
  /// In en, this message translates to:
  /// **'Username is required'**
  String get username_required;

  /// No description provided for @username_min_3.
  ///
  /// In en, this message translates to:
  /// **'Username should at least 3 character'**
  String get username_min_3;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @password_placeholder.
  ///
  /// In en, this message translates to:
  /// **'Enter your password'**
  String get password_placeholder;

  /// No description provided for @password_required.
  ///
  /// In en, this message translates to:
  /// **'Password is required'**
  String get password_required;

  /// No description provided for @password_min_3.
  ///
  /// In en, this message translates to:
  /// **'Password should at least 3 character'**
  String get password_min_3;

  /// No description provided for @server_url.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get server_url;

  /// No description provided for @submitting.
  ///
  /// In en, this message translates to:
  /// **'Saving...'**
  String get submitting;

  /// No description provided for @submit_create_playlist.
  ///
  /// In en, this message translates to:
  /// **'Save Playlist'**
  String get submit_create_playlist;

  /// No description provided for @subscription_details.
  ///
  /// In en, this message translates to:
  /// **'Subscription Details'**
  String get subscription_details;

  /// No description provided for @subscription_remaining_day.
  ///
  /// In en, this message translates to:
  /// **'Subscription: {days}'**
  String subscription_remaining_day(Object days);

  /// No description provided for @remaining_day_title.
  ///
  /// In en, this message translates to:
  /// **'Time Remaining'**
  String get remaining_day_title;

  /// No description provided for @remaining_day.
  ///
  /// In en, this message translates to:
  /// **'{days} Days'**
  String remaining_day(Object days);

  /// No description provided for @connected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// No description provided for @no_connection.
  ///
  /// In en, this message translates to:
  /// **'No Connection'**
  String get no_connection;

  /// No description provided for @expired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get expired;

  /// No description provided for @active_connection.
  ///
  /// In en, this message translates to:
  /// **'Active Connection'**
  String get active_connection;

  /// No description provided for @maximum_connection.
  ///
  /// In en, this message translates to:
  /// **'Maximum Connection'**
  String get maximum_connection;

  /// No description provided for @server_information.
  ///
  /// In en, this message translates to:
  /// **'Server Information'**
  String get server_information;

  /// No description provided for @timezone.
  ///
  /// In en, this message translates to:
  /// **'Time Zone'**
  String get timezone;

  /// No description provided for @server_message.
  ///
  /// In en, this message translates to:
  /// **'Server Message'**
  String get server_message;

  /// No description provided for @all_datas_are_stored_in_device.
  ///
  /// In en, this message translates to:
  /// **'All data is securely stored on your device'**
  String get all_datas_are_stored_in_device;

  /// No description provided for @url_format_validate_message.
  ///
  /// In en, this message translates to:
  /// **'URL format should be like http://server:port'**
  String get url_format_validate_message;

  /// No description provided for @url_format_validate_error.
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid URL (must start with http:// or https://)'**
  String get url_format_validate_error;

  /// No description provided for @playlist_name_already_exists.
  ///
  /// In en, this message translates to:
  /// **'A playlist with this name already exists'**
  String get playlist_name_already_exists;

  /// No description provided for @invalid_credentials.
  ///
  /// In en, this message translates to:
  /// **'Could not get a response from your IPTV provider, please check your information'**
  String get invalid_credentials;

  /// No description provided for @error_occurred.
  ///
  /// In en, this message translates to:
  /// **'An error occurred'**
  String get error_occurred;

  /// No description provided for @playback_failed.
  ///
  /// In en, this message translates to:
  /// **'This content couldn\'t be played'**
  String get playback_failed;

  /// No description provided for @connecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get connecting;

  /// No description provided for @preparing_categories.
  ///
  /// In en, this message translates to:
  /// **'Preparing categories'**
  String get preparing_categories;

  /// No description provided for @preparing_categories_exception.
  ///
  /// In en, this message translates to:
  /// **'Could not load categories: {error}'**
  String preparing_categories_exception(Object error);

  /// No description provided for @preparing_live_streams.
  ///
  /// In en, this message translates to:
  /// **'Loading live channels'**
  String get preparing_live_streams;

  /// No description provided for @preparing_live_streams_exception_1.
  ///
  /// In en, this message translates to:
  /// **'Could not get live channels'**
  String get preparing_live_streams_exception_1;

  /// No description provided for @preparing_live_streams_exception_2.
  ///
  /// In en, this message translates to:
  /// **'Error loading live channels: {error}'**
  String preparing_live_streams_exception_2(Object error);

  /// No description provided for @preparing_movies.
  ///
  /// In en, this message translates to:
  /// **'Opening movie library'**
  String get preparing_movies;

  /// No description provided for @preparing_movies_exception_1.
  ///
  /// In en, this message translates to:
  /// **'Could not get movies'**
  String get preparing_movies_exception_1;

  /// No description provided for @preparing_movies_exception_2.
  ///
  /// In en, this message translates to:
  /// **'Error loading movies: {error}'**
  String preparing_movies_exception_2(Object error);

  /// No description provided for @preparing_series.
  ///
  /// In en, this message translates to:
  /// **'Preparing series library'**
  String get preparing_series;

  /// No description provided for @preparing_series_exception_1.
  ///
  /// In en, this message translates to:
  /// **'Could not get series'**
  String get preparing_series_exception_1;

  /// No description provided for @preparing_series_exception_2.
  ///
  /// In en, this message translates to:
  /// **'Error loading series: {error}'**
  String preparing_series_exception_2(Object error);

  /// No description provided for @preparing_user_info_exception_1.
  ///
  /// In en, this message translates to:
  /// **'Could not get user information'**
  String get preparing_user_info_exception_1;

  /// No description provided for @preparing_user_info_exception_2.
  ///
  /// In en, this message translates to:
  /// **'Error loading user information: {error}'**
  String preparing_user_info_exception_2(Object error);

  /// No description provided for @m3u_playlist_title.
  ///
  /// In en, this message translates to:
  /// **'Add playlist with M3U file or URL'**
  String get m3u_playlist_title;

  /// No description provided for @m3u_playlist_description.
  ///
  /// In en, this message translates to:
  /// **'Supports traditional M3U format files'**
  String get m3u_playlist_description;

  /// No description provided for @m3u_playlist.
  ///
  /// In en, this message translates to:
  /// **'M3U Playlist'**
  String get m3u_playlist;

  /// No description provided for @m3u_playlist_load_description.
  ///
  /// In en, this message translates to:
  /// **'Load IPTV channels with M3U playlist file or URL'**
  String get m3u_playlist_load_description;

  /// No description provided for @playlist_name_hint.
  ///
  /// In en, this message translates to:
  /// **'Enter playlist name'**
  String get playlist_name_hint;

  /// No description provided for @playlist_name_min_length.
  ///
  /// In en, this message translates to:
  /// **'Playlist name must be at least 2 characters'**
  String get playlist_name_min_length;

  /// No description provided for @source_type.
  ///
  /// In en, this message translates to:
  /// **'Source Type'**
  String get source_type;

  /// No description provided for @url.
  ///
  /// In en, this message translates to:
  /// **'URL'**
  String get url;

  /// No description provided for @file.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get file;

  /// No description provided for @m3u_url.
  ///
  /// In en, this message translates to:
  /// **'M3U URL'**
  String get m3u_url;

  /// No description provided for @m3u_url_hint.
  ///
  /// In en, this message translates to:
  /// **'http://example.com/playlist.m3u'**
  String get m3u_url_hint;

  /// No description provided for @m3u_url_required.
  ///
  /// In en, this message translates to:
  /// **'M3U URL is required'**
  String get m3u_url_required;

  /// No description provided for @url_format_error.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid URL format'**
  String get url_format_error;

  /// No description provided for @url_scheme_error.
  ///
  /// In en, this message translates to:
  /// **'URL must start with http:// or https://'**
  String get url_scheme_error;

  /// No description provided for @m3u_file.
  ///
  /// In en, this message translates to:
  /// **'M3U File'**
  String get m3u_file;

  /// No description provided for @file_selected.
  ///
  /// In en, this message translates to:
  /// **'File selected'**
  String get file_selected;

  /// No description provided for @select_m3u_file.
  ///
  /// In en, this message translates to:
  /// **'Select M3U file (.m3u, .m3u8)'**
  String get select_m3u_file;

  /// No description provided for @please_select_m3u_file.
  ///
  /// In en, this message translates to:
  /// **'Please select an M3U file'**
  String get please_select_m3u_file;

  /// No description provided for @file_selection_error.
  ///
  /// In en, this message translates to:
  /// **'Error occurred while selecting file'**
  String get file_selection_error;

  /// No description provided for @processing.
  ///
  /// In en, this message translates to:
  /// **'Processing...'**
  String get processing;

  /// No description provided for @create_playlist.
  ///
  /// In en, this message translates to:
  /// **'Create Playlist'**
  String get create_playlist;

  /// No description provided for @error_occurred_title.
  ///
  /// In en, this message translates to:
  /// **'Error Occurred'**
  String get error_occurred_title;

  /// No description provided for @m3u_info_message.
  ///
  /// In en, this message translates to:
  /// **'All data is securely stored on your device.\nSupported formats: .m3u, .m3u8\nURL format: Must start with http:// or https://'**
  String get m3u_info_message;

  /// No description provided for @m3u_parse_error.
  ///
  /// In en, this message translates to:
  /// **'M3U parsing error'**
  String get m3u_parse_error;

  /// No description provided for @loading_m3u.
  ///
  /// In en, this message translates to:
  /// **'Loading M3U'**
  String get loading_m3u;

  /// No description provided for @preparing_m3u_exception_no_source.
  ///
  /// In en, this message translates to:
  /// **'No M3U source found'**
  String get preparing_m3u_exception_no_source;

  /// No description provided for @preparing_m3u_exception_empty.
  ///
  /// In en, this message translates to:
  /// **'M3U file is empty'**
  String get preparing_m3u_exception_empty;

  /// No description provided for @preparing_m3u_exception_parse.
  ///
  /// In en, this message translates to:
  /// **'M3U parsing error: {error}'**
  String preparing_m3u_exception_parse(Object error);

  /// No description provided for @not_categorized.
  ///
  /// In en, this message translates to:
  /// **'Uncategorized'**
  String get not_categorized;

  /// No description provided for @loading_lists.
  ///
  /// In en, this message translates to:
  /// **'Loading Lists...'**
  String get loading_lists;

  /// No description provided for @all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @iptv_channels_count.
  ///
  /// In en, this message translates to:
  /// **'IPTV Channels ({count})'**
  String iptv_channels_count(Object count);

  /// No description provided for @unknown_channel.
  ///
  /// In en, this message translates to:
  /// **'Unknown Channel'**
  String get unknown_channel;

  /// No description provided for @live_content.
  ///
  /// In en, this message translates to:
  /// **'LIVE'**
  String get live_content;

  /// No description provided for @movie_content.
  ///
  /// In en, this message translates to:
  /// **'MOVIE'**
  String get movie_content;

  /// No description provided for @series_content.
  ///
  /// In en, this message translates to:
  /// **'SERIES'**
  String get series_content;

  /// No description provided for @media_content.
  ///
  /// In en, this message translates to:
  /// **'MEDIA'**
  String get media_content;

  /// No description provided for @m3u_error.
  ///
  /// In en, this message translates to:
  /// **'M3U Error'**
  String get m3u_error;

  /// No description provided for @episode_short.
  ///
  /// In en, this message translates to:
  /// **'Ep'**
  String get episode_short;

  /// No description provided for @season_number.
  ///
  /// In en, this message translates to:
  /// **'{number}. Season'**
  String season_number(Object number);

  /// No description provided for @image_loading.
  ///
  /// In en, this message translates to:
  /// **'Loading image...'**
  String get image_loading;

  /// No description provided for @image_not_found.
  ///
  /// In en, this message translates to:
  /// **'Image Not Found'**
  String get image_not_found;

  /// No description provided for @select_all.
  ///
  /// In en, this message translates to:
  /// **'Select All'**
  String get select_all;

  /// No description provided for @deselect_all.
  ///
  /// In en, this message translates to:
  /// **'Deselect All'**
  String get deselect_all;

  /// No description provided for @hide_category.
  ///
  /// In en, this message translates to:
  /// **'Hide categories'**
  String get hide_category;

  /// No description provided for @rating.
  ///
  /// In en, this message translates to:
  /// **'Rating'**
  String get rating;

  /// No description provided for @remove_from_history.
  ///
  /// In en, this message translates to:
  /// **'Remove from History'**
  String get remove_from_history;

  /// No description provided for @remove_from_history_confirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to remove this item from watch history?'**
  String get remove_from_history_confirmation;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @clear_old_records.
  ///
  /// In en, this message translates to:
  /// **'Clear Old Records'**
  String get clear_old_records;

  /// No description provided for @clear_old_records_confirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete watch records older than 30 days?'**
  String get clear_old_records_confirmation;

  /// No description provided for @clear_old.
  ///
  /// In en, this message translates to:
  /// **'Clear Old'**
  String get clear_old;

  /// No description provided for @clear_all_history.
  ///
  /// In en, this message translates to:
  /// **'Clear All History'**
  String get clear_all_history;

  /// No description provided for @clear_all_history_confirmation.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete all watch history?'**
  String get clear_all_history_confirmation;

  /// No description provided for @resume_failed.
  ///
  /// In en, this message translates to:
  /// **'This title is no longer available in this playlist'**
  String get resume_failed;

  /// No description provided for @search_in_your_library.
  ///
  /// In en, this message translates to:
  /// **'In your library'**
  String get search_in_your_library;

  /// No description provided for @search_discover_tmdb.
  ///
  /// In en, this message translates to:
  /// **'Discover on TMDb'**
  String get search_discover_tmdb;

  /// No description provided for @search_not_in_lists.
  ///
  /// In en, this message translates to:
  /// **'Not in your lists'**
  String get search_not_in_lists;

  /// No description provided for @search_global_disabled.
  ///
  /// In en, this message translates to:
  /// **'Add your TMDb key to discover titles beyond your lists.'**
  String get search_global_disabled;

  /// No description provided for @search_enable_global.
  ///
  /// In en, this message translates to:
  /// **'Enable global search'**
  String get search_enable_global;

  /// No description provided for @search_key_rejected.
  ///
  /// In en, this message translates to:
  /// **'Your TMDb key was rejected. Check it in Settings.'**
  String get search_key_rejected;

  /// No description provided for @search_tmdb_rate_limited.
  ///
  /// In en, this message translates to:
  /// **'Too many searches. Try again in a moment.'**
  String get search_tmdb_rate_limited;

  /// No description provided for @search_tmdb_error.
  ///
  /// In en, this message translates to:
  /// **'Could not reach TMDb.'**
  String get search_tmdb_error;

  /// No description provided for @search_add_to_wishlist.
  ///
  /// In en, this message translates to:
  /// **'Add to wishlist'**
  String get search_add_to_wishlist;

  /// No description provided for @search_play_from.
  ///
  /// In en, this message translates to:
  /// **'Play from'**
  String get search_play_from;

  /// No description provided for @search_not_available_body.
  ///
  /// In en, this message translates to:
  /// **'Not in your lists. Save it and we\'ll check when it shows up.'**
  String get search_not_available_body;

  /// No description provided for @search_keep_typing_global.
  ///
  /// In en, this message translates to:
  /// **'Keep typing to search TMDb'**
  String get search_keep_typing_global;

  /// No description provided for @search_saved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get search_saved;

  /// No description provided for @search_saved_confirm.
  ///
  /// In en, this message translates to:
  /// **'Saved to your wishlist'**
  String get search_saved_confirm;

  /// No description provided for @search_removed_confirm.
  ///
  /// In en, this message translates to:
  /// **'Removed from your wishlist'**
  String get search_removed_confirm;

  /// No description provided for @search_in_wishlist_body.
  ///
  /// In en, this message translates to:
  /// **'In your wishlist. We\'ll let you know when it\'s available to play.'**
  String get search_in_wishlist_body;

  /// No description provided for @key_space.
  ///
  /// In en, this message translates to:
  /// **'Space'**
  String get key_space;

  /// No description provided for @key_backspace.
  ///
  /// In en, this message translates to:
  /// **'Backspace'**
  String get key_backspace;

  /// No description provided for @home_empty_title.
  ///
  /// In en, this message translates to:
  /// **'No films or series in this playlist yet.'**
  String get home_empty_title;

  /// No description provided for @home_empty_hint.
  ///
  /// In en, this message translates to:
  /// **'Use “Live” in the menu to watch channels, or search for content.'**
  String get home_empty_hint;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading...'**
  String get loading;

  /// No description provided for @greeting_morning.
  ///
  /// In en, this message translates to:
  /// **'Good morning'**
  String get greeting_morning;

  /// No description provided for @greeting_afternoon.
  ///
  /// In en, this message translates to:
  /// **'Good afternoon'**
  String get greeting_afternoon;

  /// No description provided for @greeting_evening.
  ///
  /// In en, this message translates to:
  /// **'Good evening'**
  String get greeting_evening;

  /// No description provided for @featured_today.
  ///
  /// In en, this message translates to:
  /// **'FEATURED TODAY'**
  String get featured_today;

  /// No description provided for @search_catalog_hint.
  ///
  /// In en, this message translates to:
  /// **'Search your whole catalogue'**
  String get search_catalog_hint;

  /// No description provided for @search_placeholder.
  ///
  /// In en, this message translates to:
  /// **'Search films, series, channels…'**
  String get search_placeholder;

  /// No description provided for @search_recent.
  ///
  /// In en, this message translates to:
  /// **'Recent searches'**
  String get search_recent;

  /// No description provided for @search_recent_remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get search_recent_remove;

  /// No description provided for @no_channels.
  ///
  /// In en, this message translates to:
  /// **'No channels'**
  String get no_channels;

  /// No description provided for @no_results_filter.
  ///
  /// In en, this message translates to:
  /// **'No results for this filter'**
  String get no_results_filter;

  /// No description provided for @preferred_audio.
  ///
  /// In en, this message translates to:
  /// **'Preferred audio'**
  String get preferred_audio;

  /// No description provided for @preferred_subtitles.
  ///
  /// In en, this message translates to:
  /// **'Preferred subtitles'**
  String get preferred_subtitles;

  /// No description provided for @decoder_applies_next_video.
  ///
  /// In en, this message translates to:
  /// **'Applies the next time you open a video'**
  String get decoder_applies_next_video;

  /// No description provided for @no_results_for.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String no_results_for(String query);

  /// No description provided for @saved_titles_count.
  ///
  /// In en, this message translates to:
  /// **'{count} saved titles'**
  String saved_titles_count(int count);

  /// No description provided for @history_cleared.
  ///
  /// In en, this message translates to:
  /// **'Watch history cleared'**
  String get history_cleared;

  /// No description provided for @history_clear_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not clear watch history'**
  String get history_clear_failed;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @standard.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get standard;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @trailer.
  ///
  /// In en, this message translates to:
  /// **'Trailer'**
  String get trailer;

  /// No description provided for @new_ep.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get new_ep;

  /// Primary action button label when resuming playback
  ///
  /// In en, this message translates to:
  /// **'Continue Watching'**
  String get continue_watching;

  /// Primary action button label when starting playback
  ///
  /// In en, this message translates to:
  /// **'Start Watching'**
  String get start_watching;

  /// No description provided for @continue_watching_label.
  ///
  /// In en, this message translates to:
  /// **'Continue: S {season} Episode {episode}'**
  String continue_watching_label(String season, String episode);

  /// No description provided for @player_settings.
  ///
  /// In en, this message translates to:
  /// **'Player Settings'**
  String get player_settings;

  /// No description provided for @brightness_gesture.
  ///
  /// In en, this message translates to:
  /// **'Brightness Gesture'**
  String get brightness_gesture;

  /// No description provided for @brightness_gesture_description.
  ///
  /// In en, this message translates to:
  /// **'Control brightness by swiping vertically on the left side'**
  String get brightness_gesture_description;

  /// No description provided for @volume_gesture.
  ///
  /// In en, this message translates to:
  /// **'Volume Gesture'**
  String get volume_gesture;

  /// No description provided for @volume_gesture_description.
  ///
  /// In en, this message translates to:
  /// **'Control volume by swiping vertically on the right side'**
  String get volume_gesture_description;

  /// No description provided for @seek_gesture.
  ///
  /// In en, this message translates to:
  /// **'Seek Gesture'**
  String get seek_gesture;

  /// No description provided for @seek_gesture_description.
  ///
  /// In en, this message translates to:
  /// **'Seek by swiping horizontally'**
  String get seek_gesture_description;

  /// No description provided for @speed_up_on_long_press.
  ///
  /// In en, this message translates to:
  /// **'Speed Up on Long Press'**
  String get speed_up_on_long_press;

  /// No description provided for @speed_up_on_long_press_description.
  ///
  /// In en, this message translates to:
  /// **'Speed up playback when long pressing'**
  String get speed_up_on_long_press_description;

  /// No description provided for @seek_on_double_tap.
  ///
  /// In en, this message translates to:
  /// **'Seek on Double Tap'**
  String get seek_on_double_tap;

  /// No description provided for @seek_on_double_tap_description.
  ///
  /// In en, this message translates to:
  /// **'Seek forward/backward by double tapping'**
  String get seek_on_double_tap_description;

  /// No description provided for @copied_to_clipboard.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copied_to_clipboard;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @app_version.
  ///
  /// In en, this message translates to:
  /// **'App Version'**
  String get app_version;

  /// No description provided for @support_on_github.
  ///
  /// In en, this message translates to:
  /// **'Support on GitHub'**
  String get support_on_github;

  /// No description provided for @support_on_github_description.
  ///
  /// In en, this message translates to:
  /// **'Contribute to the project on GitHub'**
  String get support_on_github_description;

  /// No description provided for @last_channel.
  ///
  /// In en, this message translates to:
  /// **'Last channel'**
  String get last_channel;

  /// No description provided for @select_channel.
  ///
  /// In en, this message translates to:
  /// **'Select Channel'**
  String get select_channel;

  /// No description provided for @episodes.
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get episodes;

  /// No description provided for @next_episode.
  ///
  /// In en, this message translates to:
  /// **'Next episode'**
  String get next_episode;

  /// No description provided for @categories.
  ///
  /// In en, this message translates to:
  /// **'Categories'**
  String get categories;

  /// No description provided for @seasons.
  ///
  /// In en, this message translates to:
  /// **'Seasons'**
  String get seasons;

  /// No description provided for @season_number_format.
  ///
  /// In en, this message translates to:
  /// **'Season {number}'**
  String season_number_format(int number);

  /// No description provided for @episode_count_format.
  ///
  /// In en, this message translates to:
  /// **'{count} episodes'**
  String episode_count_format(int count);

  /// No description provided for @channel_count_format.
  ///
  /// In en, this message translates to:
  /// **'{count} channels'**
  String channel_count_format(int count);

  /// No description provided for @video_info.
  ///
  /// In en, this message translates to:
  /// **'Video Information'**
  String get video_info;

  /// No description provided for @video_info_not_found.
  ///
  /// In en, this message translates to:
  /// **'Video information not found'**
  String get video_info_not_found;

  /// No description provided for @name.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get name;

  /// No description provided for @content_type.
  ///
  /// In en, this message translates to:
  /// **'Content Type'**
  String get content_type;

  /// No description provided for @plot.
  ///
  /// In en, this message translates to:
  /// **'Plot'**
  String get plot;

  /// No description provided for @duration_unknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get duration_unknown;

  /// No description provided for @url_copied_to_clipboard.
  ///
  /// In en, this message translates to:
  /// **'URL copied to clipboard'**
  String get url_copied_to_clipboard;

  /// No description provided for @stream_id.
  ///
  /// In en, this message translates to:
  /// **'Stream ID'**
  String get stream_id;

  /// No description provided for @epg_channel_id.
  ///
  /// In en, this message translates to:
  /// **'EPG Channel ID'**
  String get epg_channel_id;

  /// No description provided for @category.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get category;

  /// No description provided for @add_to_favorites.
  ///
  /// In en, this message translates to:
  /// **'Add to Favorites'**
  String get add_to_favorites;

  /// No description provided for @no_tracks_available.
  ///
  /// In en, this message translates to:
  /// **'No tracks available'**
  String get no_tracks_available;

  /// No description provided for @live_stream_content_type.
  ///
  /// In en, this message translates to:
  /// **'Live Stream'**
  String get live_stream_content_type;

  /// No description provided for @movie_content_type.
  ///
  /// In en, this message translates to:
  /// **'Movie'**
  String get movie_content_type;

  /// No description provided for @series_content_type.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get series_content_type;

  /// No description provided for @last_update.
  ///
  /// In en, this message translates to:
  /// **'Last Update'**
  String get last_update;

  /// No description provided for @minutes.
  ///
  /// In en, this message translates to:
  /// **'min'**
  String get minutes;

  /// No description provided for @duration_label.
  ///
  /// In en, this message translates to:
  /// **'Duration'**
  String get duration_label;

  /// No description provided for @tmdb_global_search.
  ///
  /// In en, this message translates to:
  /// **'TMDb Global Search'**
  String get tmdb_global_search;

  /// No description provided for @tmdb_credential_configured.
  ///
  /// In en, this message translates to:
  /// **'TMDb credential stored securely'**
  String get tmdb_credential_configured;

  /// No description provided for @tmdb_credential_missing.
  ///
  /// In en, this message translates to:
  /// **'Add your TMDb API key or read access token to enable global search'**
  String get tmdb_credential_missing;

  /// No description provided for @tmdb_credential_label.
  ///
  /// In en, this message translates to:
  /// **'TMDb API token'**
  String get tmdb_credential_label;

  /// No description provided for @tmdb_credential_field_label.
  ///
  /// In en, this message translates to:
  /// **'API key or read access token'**
  String get tmdb_credential_field_label;

  /// No description provided for @tmdb_credential_save.
  ///
  /// In en, this message translates to:
  /// **'Save credential'**
  String get tmdb_credential_save;

  /// No description provided for @tmdb_credential_saved.
  ///
  /// In en, this message translates to:
  /// **'TMDb credential saved'**
  String get tmdb_credential_saved;

  /// No description provided for @tmdb_search_hint.
  ///
  /// In en, this message translates to:
  /// **'Search movies and series on TMDb'**
  String get tmdb_search_hint;

  /// No description provided for @tmdb_search_button.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get tmdb_search_button;

  /// No description provided for @tmdb_search_description.
  ///
  /// In en, this message translates to:
  /// **'Type at least 3 characters and press Search. Results are cached for 24 hours to reduce API usage.'**
  String get tmdb_search_description;

  /// No description provided for @tmdb_exact_match.
  ///
  /// In en, this message translates to:
  /// **'Exact match'**
  String get tmdb_exact_match;

  /// No description provided for @tmdb_not_found_in_playlists.
  ///
  /// In en, this message translates to:
  /// **'Not found in your playlists'**
  String get tmdb_not_found_in_playlists;

  /// No description provided for @tmdb_available_in.
  ///
  /// In en, this message translates to:
  /// **'Available in {count} playlist item(s)'**
  String tmdb_available_in(Object count);

  /// No description provided for @tmdb_wishlist.
  ///
  /// In en, this message translates to:
  /// **'Wishlist'**
  String get tmdb_wishlist;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @export_playlists_and_settings.
  ///
  /// In en, this message translates to:
  /// **'Export playlists and settings'**
  String get export_playlists_and_settings;

  /// No description provided for @export_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Save all playlists, credentials, and app settings'**
  String get export_subtitle;

  /// No description provided for @import_playlists_and_settings.
  ///
  /// In en, this message translates to:
  /// **'Import playlists and settings'**
  String get import_playlists_and_settings;

  /// No description provided for @import_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Restore playlists and overwrite matching settings'**
  String get import_subtitle;

  /// No description provided for @backup_section.
  ///
  /// In en, this message translates to:
  /// **'Backup'**
  String get backup_section;

  /// No description provided for @tmdb_credential_section.
  ///
  /// In en, this message translates to:
  /// **'TMDb API token'**
  String get tmdb_credential_section;

  /// No description provided for @export_success.
  ///
  /// In en, this message translates to:
  /// **'Backup exported successfully'**
  String get export_success;

  /// No description provided for @export_cancelled.
  ///
  /// In en, this message translates to:
  /// **'Backup export cancelled'**
  String get export_cancelled;

  /// No description provided for @export_failed.
  ///
  /// In en, this message translates to:
  /// **'Backup export failed'**
  String get export_failed;

  /// No description provided for @import_success.
  ///
  /// In en, this message translates to:
  /// **'Backup imported: {count} playlists restored'**
  String import_success(Object count);

  /// No description provided for @import_cancelled.
  ///
  /// In en, this message translates to:
  /// **'Backup import cancelled'**
  String get import_cancelled;

  /// No description provided for @import_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t import the file'**
  String get import_failed;

  /// No description provided for @import_summary.
  ///
  /// In en, this message translates to:
  /// **'Imported: {created} new, {updated} updated, {skipped} skipped'**
  String import_summary(int created, int updated, int skipped);

  /// No description provided for @backup_passphrase_title.
  ///
  /// In en, this message translates to:
  /// **'Protect this backup'**
  String get backup_passphrase_title;

  /// No description provided for @backup_passphrase_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Pick a passphrase to encrypt the backup. Leave blank for a plain JSON export (credentials will be readable).'**
  String get backup_passphrase_subtitle;

  /// No description provided for @backup_passphrase_field.
  ///
  /// In en, this message translates to:
  /// **'Passphrase'**
  String get backup_passphrase_field;

  /// No description provided for @backup_passphrase_confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm passphrase'**
  String get backup_passphrase_confirm;

  /// No description provided for @backup_passphrase_mismatch.
  ///
  /// In en, this message translates to:
  /// **'Passphrases do not match'**
  String get backup_passphrase_mismatch;

  /// No description provided for @backup_passphrase_required.
  ///
  /// In en, this message translates to:
  /// **'This backup is encrypted. Enter the passphrase used to create it.'**
  String get backup_passphrase_required;

  /// No description provided for @backup_passphrase_invalid.
  ///
  /// In en, this message translates to:
  /// **'Wrong passphrase or corrupted backup'**
  String get backup_passphrase_invalid;

  /// No description provided for @backup_invalid_format.
  ///
  /// In en, this message translates to:
  /// **'Invalid backup file'**
  String get backup_invalid_format;

  /// No description provided for @backup_schema_unsupported.
  ///
  /// In en, this message translates to:
  /// **'Unsupported backup version: {version}'**
  String backup_schema_unsupported(String version);

  /// No description provided for @backup_plain_warning.
  ///
  /// In en, this message translates to:
  /// **'Plain export keeps URLs, usernames and passwords readable in the file.'**
  String get backup_plain_warning;

  /// No description provided for @backup_strategy_title.
  ///
  /// In en, this message translates to:
  /// **'An import will replace playlists with the same id.'**
  String get backup_strategy_title;

  /// No description provided for @backup_strategy_overwrite.
  ///
  /// In en, this message translates to:
  /// **'Overwrite existing'**
  String get backup_strategy_overwrite;

  /// No description provided for @backup_strategy_keep_local.
  ///
  /// In en, this message translates to:
  /// **'Keep local versions'**
  String get backup_strategy_keep_local;

  /// No description provided for @backup_encrypt.
  ///
  /// In en, this message translates to:
  /// **'Encrypt'**
  String get backup_encrypt;

  /// No description provided for @backup_skip_encryption.
  ///
  /// In en, this message translates to:
  /// **'Skip encryption'**
  String get backup_skip_encryption;

  /// No description provided for @search_no_results.
  ///
  /// In en, this message translates to:
  /// **'No results found'**
  String get search_no_results;

  /// No description provided for @search_in_your_lists.
  ///
  /// In en, this message translates to:
  /// **'In your lists'**
  String get search_in_your_lists;

  /// No description provided for @search_from_your_iptv.
  ///
  /// In en, this message translates to:
  /// **'From your IPTV'**
  String get search_from_your_iptv;

  /// No description provided for @search_tmdb_section.
  ///
  /// In en, this message translates to:
  /// **'TMDb'**
  String get search_tmdb_section;

  /// No description provided for @search_watch_action.
  ///
  /// In en, this message translates to:
  /// **'Watch'**
  String get search_watch_action;

  /// No description provided for @playlist_load_failed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load playlists: {error}'**
  String playlist_load_failed(String error);

  /// No description provided for @playlist_save_failed.
  ///
  /// In en, this message translates to:
  /// **'Failed to save playlist: {error}'**
  String playlist_save_failed(String error);

  /// No description provided for @playlist_update_failed.
  ///
  /// In en, this message translates to:
  /// **'Failed to update playlist: {error}'**
  String playlist_update_failed(String error);

  /// No description provided for @playlist_delete_failed.
  ///
  /// In en, this message translates to:
  /// **'Failed to delete playlist: {error}'**
  String playlist_delete_failed(String error);

  /// No description provided for @m3u_file_read_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not read M3U file: {error}'**
  String m3u_file_read_failed(String error);

  /// No description provided for @m3u_url_invalid_scheme.
  ///
  /// In en, this message translates to:
  /// **'URL must start with http:// or https://'**
  String get m3u_url_invalid_scheme;

  /// No description provided for @m3u_url_http_status.
  ///
  /// In en, this message translates to:
  /// **'M3U URL returned HTTP {status}'**
  String m3u_url_http_status(String status);

  /// No description provided for @m3u_url_response_too_large.
  ///
  /// In en, this message translates to:
  /// **'M3U playlist is larger than 50 MB'**
  String get m3u_url_response_too_large;

  /// No description provided for @m3u_url_fetch_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not download M3U URL: {error}'**
  String m3u_url_fetch_failed(String error);

  /// No description provided for @search_filter_all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get search_filter_all;

  /// No description provided for @search_filter_movies.
  ///
  /// In en, this message translates to:
  /// **'Movies'**
  String get search_filter_movies;

  /// No description provided for @search_filter_tv.
  ///
  /// In en, this message translates to:
  /// **'TV'**
  String get search_filter_tv;

  /// No description provided for @search_filter_wishlist.
  ///
  /// In en, this message translates to:
  /// **'Wishlist'**
  String get search_filter_wishlist;

  /// No description provided for @search_filter_people.
  ///
  /// In en, this message translates to:
  /// **'Actors'**
  String get search_filter_people;

  /// No description provided for @search_person_hint.
  ///
  /// In en, this message translates to:
  /// **'Search for an actor to see their filmography'**
  String get search_person_hint;

  /// No description provided for @search_person_no_results.
  ///
  /// In en, this message translates to:
  /// **'No results for this actor'**
  String get search_person_no_results;

  /// No description provided for @search_back_to_actors.
  ///
  /// In en, this message translates to:
  /// **'Back to actors'**
  String get search_back_to_actors;

  /// No description provided for @search_filter_studios.
  ///
  /// In en, this message translates to:
  /// **'Studios'**
  String get search_filter_studios;

  /// No description provided for @search_studio_hint.
  ///
  /// In en, this message translates to:
  /// **'Search for a studio to see its titles'**
  String get search_studio_hint;

  /// No description provided for @search_studio_no_results.
  ///
  /// In en, this message translates to:
  /// **'No results for this studio'**
  String get search_studio_no_results;

  /// No description provided for @search_back_to_studios.
  ///
  /// In en, this message translates to:
  /// **'Back to studios'**
  String get search_back_to_studios;

  /// No description provided for @search_filter_genre.
  ///
  /// In en, this message translates to:
  /// **'Genres'**
  String get search_filter_genre;

  /// No description provided for @search_genre_hint.
  ///
  /// In en, this message translates to:
  /// **'Pick a genre to see your titles'**
  String get search_genre_hint;

  /// No description provided for @search_genre_no_results.
  ///
  /// In en, this message translates to:
  /// **'You don\'t own any titles in this genre'**
  String get search_genre_no_results;

  /// No description provided for @search_back_to_genres.
  ///
  /// In en, this message translates to:
  /// **'Back to genres'**
  String get search_back_to_genres;

  /// No description provided for @search_voice.
  ///
  /// In en, this message translates to:
  /// **'Voice search'**
  String get search_voice;

  /// No description provided for @search_clear_history.
  ///
  /// In en, this message translates to:
  /// **'Clear history'**
  String get search_clear_history;

  /// No description provided for @search_clear_history_confirm.
  ///
  /// In en, this message translates to:
  /// **'Remove all recent searches?'**
  String get search_clear_history_confirm;

  /// No description provided for @search_remove_from_wishlist.
  ///
  /// In en, this message translates to:
  /// **'Remove from wishlist'**
  String get search_remove_from_wishlist;

  /// No description provided for @search_wishlist_empty.
  ///
  /// In en, this message translates to:
  /// **'Your wishlist is empty. Tap the bookmark on any TMDb result to save it here.'**
  String get search_wishlist_empty;

  /// No description provided for @search_detail_overview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get search_detail_overview;

  /// No description provided for @search_detail_genres.
  ///
  /// In en, this message translates to:
  /// **'Genres'**
  String get search_detail_genres;

  /// No description provided for @search_detail_runtime.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String search_detail_runtime(int minutes);

  /// No description provided for @search_detail_open_in_playlist.
  ///
  /// In en, this message translates to:
  /// **'Open in {playlist}'**
  String search_detail_open_in_playlist(String playlist);

  /// No description provided for @search_detail_not_in_playlists.
  ///
  /// In en, this message translates to:
  /// **'Not in any of your playlists'**
  String get search_detail_not_in_playlists;

  /// No description provided for @stream_info.
  ///
  /// In en, this message translates to:
  /// **'Stream info'**
  String get stream_info;

  /// No description provided for @resolution.
  ///
  /// In en, this message translates to:
  /// **'Resolution'**
  String get resolution;

  /// No description provided for @frames_per_second.
  ///
  /// In en, this message translates to:
  /// **'Frames per second'**
  String get frames_per_second;

  /// No description provided for @video_codec.
  ///
  /// In en, this message translates to:
  /// **'Video codec'**
  String get video_codec;

  /// No description provided for @audio_codec.
  ///
  /// In en, this message translates to:
  /// **'Audio codec'**
  String get audio_codec;

  /// No description provided for @audio_channels.
  ///
  /// In en, this message translates to:
  /// **'Audio channels'**
  String get audio_channels;

  /// No description provided for @bitrate.
  ///
  /// In en, this message translates to:
  /// **'Bitrate'**
  String get bitrate;

  /// No description provided for @sort_recently_added.
  ///
  /// In en, this message translates to:
  /// **'Recently added'**
  String get sort_recently_added;

  /// No description provided for @view_all_movies.
  ///
  /// In en, this message translates to:
  /// **'All Movies'**
  String get view_all_movies;

  /// No description provided for @view_all_series.
  ///
  /// In en, this message translates to:
  /// **'All Series'**
  String get view_all_series;

  /// No description provided for @view_all_live.
  ///
  /// In en, this message translates to:
  /// **'All Channels'**
  String get view_all_live;

  /// No description provided for @import_from_url.
  ///
  /// In en, this message translates to:
  /// **'Import from URL'**
  String get import_from_url;

  /// No description provided for @import_url_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Download a backup file over HTTP — useful on TV boxes without a file picker'**
  String get import_url_subtitle;

  /// No description provided for @import_url_hint.
  ///
  /// In en, this message translates to:
  /// **'https://example.com/backup.aipbak'**
  String get import_url_hint;

  /// No description provided for @import_url_invalid.
  ///
  /// In en, this message translates to:
  /// **'Invalid URL'**
  String get import_url_invalid;

  /// No description provided for @import_url_failed.
  ///
  /// In en, this message translates to:
  /// **'Could not download the backup file'**
  String get import_url_failed;

  /// No description provided for @import_from_device.
  ///
  /// In en, this message translates to:
  /// **'Browse device storage'**
  String get import_from_device;

  /// No description provided for @import_from_device_subtitle.
  ///
  /// In en, this message translates to:
  /// **'In-app file browser — works on TV boxes without a system file picker'**
  String get import_from_device_subtitle;

  /// No description provided for @file_browser_root_picker.
  ///
  /// In en, this message translates to:
  /// **'Change starting folder'**
  String get file_browser_root_picker;

  /// No description provided for @file_browser_parent_directory.
  ///
  /// In en, this message translates to:
  /// **'Parent folder'**
  String get file_browser_parent_directory;

  /// No description provided for @file_browser_permission_denied.
  ///
  /// In en, this message translates to:
  /// **'Storage permission was denied. Grant it from system settings to browse files.'**
  String get file_browser_permission_denied;

  /// No description provided for @file_browser_unreadable.
  ///
  /// In en, this message translates to:
  /// **'This folder is not readable.'**
  String get file_browser_unreadable;

  /// No description provided for @file_browser_no_roots.
  ///
  /// In en, this message translates to:
  /// **'No accessible storage was found on this device.'**
  String get file_browser_no_roots;

  /// No description provided for @file_browser_empty.
  ///
  /// In en, this message translates to:
  /// **'No matching files in this folder.'**
  String get file_browser_empty;

  /// No description provided for @exit_confirm_title.
  ///
  /// In en, this message translates to:
  /// **'Exit the app?'**
  String get exit_confirm_title;

  /// No description provided for @exit_confirm_message.
  ///
  /// In en, this message translates to:
  /// **'You are about to leave Rensi IPTV.'**
  String get exit_confirm_message;

  /// No description provided for @exit_confirm_action.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exit_confirm_action;

  /// No description provided for @nav_home.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get nav_home;

  /// No description provided for @nav_browse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get nav_browse;

  /// No description provided for @nav_live.
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get nav_live;

  /// No description provided for @nav_my_list.
  ///
  /// In en, this message translates to:
  /// **'My List'**
  String get nav_my_list;

  /// No description provided for @onboarding_requirements_hint.
  ///
  /// In en, this message translates to:
  /// **'You\'ll need the URL or sign-in details from your IPTV provider'**
  String get onboarding_requirements_hint;

  /// No description provided for @nav_settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get nav_settings;

  /// No description provided for @empty_list_title.
  ///
  /// In en, this message translates to:
  /// **'Your list is empty'**
  String get empty_list_title;

  /// No description provided for @empty_list_body.
  ///
  /// In en, this message translates to:
  /// **'Add titles to your list and find them here.'**
  String get empty_list_body;

  /// No description provided for @action_browse_catalogue.
  ///
  /// In en, this message translates to:
  /// **'Browse catalogue'**
  String get action_browse_catalogue;

  /// No description provided for @video_decoding_label.
  ///
  /// In en, this message translates to:
  /// **'Video decoding'**
  String get video_decoding_label;

  /// No description provided for @video_decoding_description.
  ///
  /// In en, this message translates to:
  /// **'Automatic works on almost every device. Change it only if a channel will not play.'**
  String get video_decoding_description;

  /// No description provided for @video_decoding_auto.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get video_decoding_auto;

  /// No description provided for @video_decoding_hw.
  ///
  /// In en, this message translates to:
  /// **'Direct hardware'**
  String get video_decoding_hw;

  /// No description provided for @video_decoding_software.
  ///
  /// In en, this message translates to:
  /// **'Software'**
  String get video_decoding_software;

  /// No description provided for @downloads_title.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get downloads_title;

  /// No description provided for @downloads_empty.
  ///
  /// In en, this message translates to:
  /// **'No downloads yet'**
  String get downloads_empty;

  /// No description provided for @downloads_storage_used.
  ///
  /// In en, this message translates to:
  /// **'Storage used'**
  String get downloads_storage_used;

  /// No description provided for @download_status_queued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get download_status_queued;

  /// No description provided for @download_status_downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get download_status_downloading;

  /// No description provided for @download_status_paused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get download_status_paused;

  /// No description provided for @download_status_complete.
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get download_status_complete;

  /// No description provided for @download_status_failed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get download_status_failed;

  /// No description provided for @download_pause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get download_pause;

  /// No description provided for @download_resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get download_resume;

  /// No description provided for @download_cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get download_cancel;

  /// No description provided for @download_delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get download_delete;

  /// No description provided for @download_send_to_tv.
  ///
  /// In en, this message translates to:
  /// **'Send to TV'**
  String get download_send_to_tv;

  /// No description provided for @download_for_offline.
  ///
  /// In en, this message translates to:
  /// **'Download for offline'**
  String get download_for_offline;

  /// No description provided for @download_available_offline.
  ///
  /// In en, this message translates to:
  /// **'Available offline'**
  String get download_available_offline;

  /// No description provided for @import_file.
  ///
  /// In en, this message translates to:
  /// **'Import file'**
  String get import_file;

  /// No description provided for @importing.
  ///
  /// In en, this message translates to:
  /// **'Importing…'**
  String get importing;

  /// No description provided for @download_failed_retry.
  ///
  /// In en, this message translates to:
  /// **'Download failed — tap to retry'**
  String get download_failed_retry;

  /// No description provided for @download_on_cellular_title.
  ///
  /// In en, this message translates to:
  /// **'Download on mobile data?'**
  String get download_on_cellular_title;

  /// No description provided for @download_on_cellular_body.
  ///
  /// In en, this message translates to:
  /// **'You\'re on mobile data and this download may use a lot of it. Continue?'**
  String get download_on_cellular_body;

  /// No description provided for @download_anyway.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download_anyway;

  /// No description provided for @reminder_needs_notifications.
  ///
  /// In en, this message translates to:
  /// **'Turn on notifications to get reminders.'**
  String get reminder_needs_notifications;

  /// No description provided for @tv_ready_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Ready to receive content from your phone'**
  String get tv_ready_subtitle;

  /// No description provided for @tv_playback_settings.
  ///
  /// In en, this message translates to:
  /// **'Playback settings'**
  String get tv_playback_settings;

  /// No description provided for @tv_replay_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t retrieve this content to play it.'**
  String get tv_replay_failed;

  /// No description provided for @cast_need_wifi.
  ///
  /// In en, this message translates to:
  /// **'Connect to the same Wi‑Fi network as your TV to cast.'**
  String get cast_need_wifi;

  /// No description provided for @download_err_http.
  ///
  /// In en, this message translates to:
  /// **'HTTP error'**
  String get download_err_http;

  /// No description provided for @download_err_start_failed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start the download'**
  String get download_err_start_failed;

  /// No description provided for @download_err_file_missing.
  ///
  /// In en, this message translates to:
  /// **'The downloaded file is no longer available'**
  String get download_err_file_missing;

  /// No description provided for @download_err_canceled.
  ///
  /// In en, this message translates to:
  /// **'Download canceled or not found'**
  String get download_err_canceled;

  /// No description provided for @download_err_server_page.
  ///
  /// In en, this message translates to:
  /// **'The server returned an error page (expired session or invalid id)'**
  String get download_err_server_page;

  /// No description provided for @download_err_generic.
  ///
  /// In en, this message translates to:
  /// **'The download failed'**
  String get download_err_generic;

  /// No description provided for @download_retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get download_retry;

  /// No description provided for @tv_cast_replay_hint.
  ///
  /// In en, this message translates to:
  /// **'Watched by casting from your phone. Send it again from your phone to play it here.'**
  String get tv_cast_replay_hint;

  /// No description provided for @tv_status_discoverable.
  ///
  /// In en, this message translates to:
  /// **'Discoverable as {deviceName}'**
  String tv_status_discoverable(String deviceName);

  /// No description provided for @tv_status_error.
  ///
  /// In en, this message translates to:
  /// **'Can\'t be found on this network'**
  String get tv_status_error;

  /// No description provided for @tv_empty_step_wifi.
  ///
  /// In en, this message translates to:
  /// **'Same Wi-Fi as your TV'**
  String get tv_empty_step_wifi;

  /// No description provided for @tv_empty_step_phone.
  ///
  /// In en, this message translates to:
  /// **'Open Rensi on your phone'**
  String get tv_empty_step_phone;

  /// No description provided for @tv_empty_step_cast.
  ///
  /// In en, this message translates to:
  /// **'Tap Cast and pick this TV'**
  String get tv_empty_step_cast;

  /// No description provided for @tv_history_hint.
  ///
  /// In en, this message translates to:
  /// **'Resume where you left off'**
  String get tv_history_hint;

  /// No description provided for @tv_preparing_series.
  ///
  /// In en, this message translates to:
  /// **'Preparing…'**
  String get tv_preparing_series;

  /// No description provided for @developer.
  ///
  /// In en, this message translates to:
  /// **'Developer'**
  String get developer;

  /// No description provided for @dev_account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get dev_account;

  /// No description provided for @dev_server.
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get dev_server;

  /// No description provided for @dev_application.
  ///
  /// In en, this message translates to:
  /// **'Application'**
  String get dev_application;

  /// No description provided for @dev_catalogue.
  ///
  /// In en, this message translates to:
  /// **'Catalogue'**
  String get dev_catalogue;

  /// No description provided for @dev_playlist.
  ///
  /// In en, this message translates to:
  /// **'Playlist'**
  String get dev_playlist;

  /// No description provided for @dev_expires.
  ///
  /// In en, this message translates to:
  /// **'Expiration'**
  String get dev_expires;

  /// No description provided for @dev_trial.
  ///
  /// In en, this message translates to:
  /// **'Trial account'**
  String get dev_trial;

  /// No description provided for @dev_active_connections.
  ///
  /// In en, this message translates to:
  /// **'Active connections'**
  String get dev_active_connections;

  /// No description provided for @dev_max_connections.
  ///
  /// In en, this message translates to:
  /// **'Max connections'**
  String get dev_max_connections;

  /// No description provided for @dev_created.
  ///
  /// In en, this message translates to:
  /// **'Created'**
  String get dev_created;

  /// No description provided for @dev_output_formats.
  ///
  /// In en, this message translates to:
  /// **'Allowed formats'**
  String get dev_output_formats;

  /// No description provided for @dev_server_url.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get dev_server_url;

  /// No description provided for @dev_port.
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get dev_port;

  /// No description provided for @dev_https_port.
  ///
  /// In en, this message translates to:
  /// **'HTTPS port'**
  String get dev_https_port;

  /// No description provided for @dev_protocol.
  ///
  /// In en, this message translates to:
  /// **'Protocol'**
  String get dev_protocol;

  /// No description provided for @dev_rtmp_port.
  ///
  /// In en, this message translates to:
  /// **'RTMP port'**
  String get dev_rtmp_port;

  /// No description provided for @dev_server_time.
  ///
  /// In en, this message translates to:
  /// **'Server time'**
  String get dev_server_time;

  /// No description provided for @dev_build_number.
  ///
  /// In en, this message translates to:
  /// **'Build number'**
  String get dev_build_number;

  /// No description provided for @dev_schema_version.
  ///
  /// In en, this message translates to:
  /// **'Database schema'**
  String get dev_schema_version;

  /// No description provided for @dev_last_sync.
  ///
  /// In en, this message translates to:
  /// **'Last sync'**
  String get dev_last_sync;

  /// No description provided for @dev_never.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get dev_never;

  /// No description provided for @dev_source_url.
  ///
  /// In en, this message translates to:
  /// **'Source URL'**
  String get dev_source_url;

  /// No description provided for @dev_series.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get dev_series;

  /// No description provided for @dev_items.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get dev_items;

  /// No description provided for @dev_yes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get dev_yes;

  /// No description provided for @dev_no.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get dev_no;

  /// No description provided for @dev_no_data.
  ///
  /// In en, this message translates to:
  /// **'No data available'**
  String get dev_no_data;

  /// No description provided for @dev_status.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get dev_status;

  /// No description provided for @tv_home_section.
  ///
  /// In en, this message translates to:
  /// **'Google TV home screen'**
  String get tv_home_section;

  /// No description provided for @tv_home_section_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose what Rensi publishes on your TV\'s home screen'**
  String get tv_home_section_subtitle;

  /// No description provided for @tv_home_movies.
  ///
  /// In en, this message translates to:
  /// **'Movies row'**
  String get tv_home_movies;

  /// No description provided for @tv_home_series.
  ///
  /// In en, this message translates to:
  /// **'Series row'**
  String get tv_home_series;

  /// No description provided for @tv_home_live.
  ///
  /// In en, this message translates to:
  /// **'Live TV row'**
  String get tv_home_live;

  /// No description provided for @tv_home_watch_next.
  ///
  /// In en, this message translates to:
  /// **'Continue watching'**
  String get tv_home_watch_next;

  /// No description provided for @tv_home_watch_next_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Titles you left unfinished appear in the TV\'s \"Continue watching\" row'**
  String get tv_home_watch_next_subtitle;

  /// No description provided for @tv_home_row_movies.
  ///
  /// In en, this message translates to:
  /// **'Rensi · Movies'**
  String get tv_home_row_movies;

  /// No description provided for @tv_home_row_series.
  ///
  /// In en, this message translates to:
  /// **'Rensi · Series'**
  String get tv_home_row_series;

  /// No description provided for @tv_home_row_live.
  ///
  /// In en, this message translates to:
  /// **'Rensi · Live TV'**
  String get tv_home_row_live;

  /// No description provided for @tv_home_published.
  ///
  /// In en, this message translates to:
  /// **'Published: {count} cards'**
  String tv_home_published(int count);

  /// No description provided for @tv_home_not_published.
  ///
  /// In en, this message translates to:
  /// **'Not published'**
  String get tv_home_not_published;

  /// No description provided for @tv_home_published_hidden.
  ///
  /// In en, this message translates to:
  /// **'{count} cards · not on the home screen yet'**
  String tv_home_published_hidden(int count);

  /// No description provided for @tv_home_add_row.
  ///
  /// In en, this message translates to:
  /// **'Show this row on the home screen'**
  String get tv_home_add_row;

  /// No description provided for @tv_home_add_row_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Your TV will ask you to confirm'**
  String get tv_home_add_row_subtitle;

  /// No description provided for @tv_home_single_row_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Rensi\'s cards appear in a single row; choose what it includes'**
  String get tv_home_single_row_subtitle;

  /// No description provided for @tv_home_include_movies.
  ///
  /// In en, this message translates to:
  /// **'Include movies'**
  String get tv_home_include_movies;

  /// No description provided for @tv_home_include_series.
  ///
  /// In en, this message translates to:
  /// **'Include series'**
  String get tv_home_include_series;

  /// No description provided for @tv_home_include_live.
  ///
  /// In en, this message translates to:
  /// **'Include live TV'**
  String get tv_home_include_live;

  /// No description provided for @tv_home_in_row.
  ///
  /// In en, this message translates to:
  /// **'{count} cards in Rensi\'s row'**
  String tv_home_in_row(int count);

  /// No description provided for @tv_home_sent_unknown.
  ///
  /// In en, this message translates to:
  /// **'{count} cards sent · this home screen doesn\'t say whether it shows them'**
  String tv_home_sent_unknown(int count);

  /// No description provided for @tv_home_watch_next_google.
  ///
  /// In en, this message translates to:
  /// **'Rensi sends the titles you left unfinished, but Google TV decides whether to show them and may leave out apps Google hasn\'t approved'**
  String get tv_home_watch_next_google;

  /// No description provided for @tv_home_diagnostics.
  ///
  /// In en, this message translates to:
  /// **'Home screen diagnostics'**
  String get tv_home_diagnostics;

  /// No description provided for @tv_home_diagnostics_subtitle.
  ///
  /// In en, this message translates to:
  /// **'What was sent to the TV and what it accepted'**
  String get tv_home_diagnostics_subtitle;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ar',
    'de',
    'en',
    'es',
    'fr',
    'hi',
    'pt',
    'ru',
    'tr',
    'zh',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'hi':
      return AppLocalizationsHi();
    case 'pt':
      return AppLocalizationsPt();
    case 'ru':
      return AppLocalizationsRu();
    case 'tr':
      return AppLocalizationsTr();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
