// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get accent_color => 'لون التمييز';

  @override
  String get search_trending => 'الأكثر رواجًا';

  @override
  String get dvr_record => 'تسجيل';

  @override
  String get dvr_stop => 'إيقاف التسجيل';

  @override
  String get dvr_recording => 'جارٍ التسجيل…';

  @override
  String get dvr_saved => 'تم حفظ التسجيل';

  @override
  String get dvr_failed => 'تعذّر تسجيل هذا البث';

  @override
  String get dvr_experimental => 'DVR (تجريبي)';

  @override
  String get dvr_experimental_hint =>
      'سجّل قناة مباشرة أثناء المشاهدة. تعتمد الموثوقية على بث المزوّد.';

  @override
  String get epg_catchup_play => 'المشاهدة من البداية';

  @override
  String get epg_catchup_unavailable =>
      'إعادة المشاهدة غير متاحة لهذا البرنامج';

  @override
  String get epg_section => 'دليل التلفزيون (EPG)';

  @override
  String get epg_xmltv_url => 'رابط دليل XMLTV';

  @override
  String get epg_xmltv_hint =>
      'اختياري. دليل برامج كامل (XMLTV) لعرض الآن/التالي.';

  @override
  String get epg_refresh => 'حفظ وتحديث الدليل';

  @override
  String epg_refreshed(Object count) {
    return 'تم تحديث الدليل ($count برنامج)';
  }

  @override
  String get epg_refresh_failed => 'تعذّر تحميل الدليل';

  @override
  String get epg_guide => 'الدليل';

  @override
  String get set_reminder => 'ذكّرني';

  @override
  String get reminder_set => 'تم ضبط التذكير';

  @override
  String get reminder_removed => 'تمت إزالة التذكير';

  @override
  String get confirm => 'تأكيد';

  @override
  String get parental_control => 'الرقابة الأبوية';

  @override
  String get parental_enter_pin => 'أدخل الرمز';

  @override
  String get parental_wrong_pin => 'رمز غير صحيح';

  @override
  String get parental_set_pin => 'تعيين رمز';

  @override
  String get parental_remove_pin => 'إزالة الرمز';

  @override
  String get parental_lock_category => 'قفل (أبوي)';

  @override
  String get parental_pin_hint => 'رمز من 4 أرقام';

  @override
  String get parental_locked_note =>
      'الفئات المقفلة تطلب الرمز عند فتحها. عيّن رمزًا للتفعيل.';

  @override
  String get amoled_dark => 'AMOLED (أسود نقي)';

  @override
  String get open_external_player => 'فتح في مشغل خارجي';

  @override
  String get external_player_failed => 'لم يتم العثور على مشغل خارجي';

  @override
  String get reorder => 'إعادة الترتيب';

  @override
  String get reorder_done => 'تم';

  @override
  String get screen_fit => 'ملاءمة الشاشة';

  @override
  String get fit_contain => 'ملاءمة';

  @override
  String get fit_cover => 'تكبير';

  @override
  String get fit_fill => 'تمديد';

  @override
  String get tmdb_onboarding_title => 'احصل على أفضل الصور';

  @override
  String get tmdb_onboarding_body =>
      'يستخدم Rensi خدمة TMDb لعرض ملصقات وخلفيات مكتبتك. أضِف مفتاح TMDb API المجاني للحصول على أفضل تجربة، أو تخطَّ — يمكنك إضافته لاحقًا من الإعدادات.';

  @override
  String get tmdb_onboarding_skip => 'تخطٍّ الآن';

  @override
  String get cast_audio => 'الصوت';

  @override
  String get cast_subtitles => 'الترجمة';

  @override
  String get cast_subtitles_off => 'إيقاف';

  @override
  String get paste => 'لصق';

  @override
  String get show_password => 'إظهار كلمة المرور';

  @override
  String get hide_password => 'إخفاء كلمة المرور';

  @override
  String get prebuffer_too_slow => 'الاتصال بطيء جدًا لهذه الجودة';

  @override
  String get prebuffer_preparing => 'جارٍ التحضير…';

  @override
  String get prebuffer_ready => 'جاهز للتشغيل السلس';

  @override
  String get prebuffer_slow => 'اتصال بطيء';

  @override
  String get prebuffer_stalled => 'لا توجد بيانات — تحقق من اتصالك';

  @override
  String get prebuffer_play_now => 'التشغيل الآن';

  @override
  String get cast_gate_prompt => 'إرسال هذا إلى التلفزيون؟';

  @override
  String get cast_gate_play_now => 'التشغيل هنا';

  @override
  String get cast_to_tv => 'البث إلى التلفزيون';

  @override
  String get cast_sent_to_tv => 'تم الإرسال إلى التلفزيون';

  @override
  String get cast_send_failed => 'تعذّر الإرسال إلى التلفزيون';

  @override
  String get cast_searching => 'جارٍ البحث عن أجهزة تلفزيون على شبكتك…';

  @override
  String get cast_no_devices =>
      'لم يتم العثور على أي تلفزيون. تأكد من فتح التطبيق على تلفزيونك واتصالك بنفس شبكة Wi-Fi.';

  @override
  String get cast_choose_device => 'اختر تلفزيونًا';

  @override
  String get cast_connecting => 'جارٍ الاتصال…';

  @override
  String get cast_enter_pin => 'أدخِل الرمز الظاهر على تلفزيونك';

  @override
  String get cast_pair => 'إقران';

  @override
  String get cast_pairing => 'جارٍ الإقران…';

  @override
  String get cast_wrong_pin => 'رمز غير صحيح. حاول مرة أخرى.';

  @override
  String get cast_playing_on => 'قيد التشغيل على';

  @override
  String get cast_remote_hint => 'هاتفك هو جهاز التحكم';

  @override
  String get cast_stop => 'إيقاف البث';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get cast_active => 'Casting to TV';

  @override
  String get cast_error => 'تعذّر الاتصال بالتلفزيون';

  @override
  String get cast_retry => 'إعادة المحاولة';

  @override
  String cast_tv_volume(int value) {
    return 'مستوى صوت التلفاز  $value%';
  }

  @override
  String get tv_standalone_section => 'التلفزيون / البث';

  @override
  String get tv_standalone_master_title =>
      'متابعة المشاهدة على التلفزيون بدون الهاتف';

  @override
  String get tv_standalone_master_subtitle =>
      'يسمح لتلفزيون موثوق بتخزين بيانات اعتماد مزوّدك مشفّرة لمواصلة التشغيل بعد إغلاق التطبيق. معطّل افتراضيًا.';

  @override
  String get pause_cast_on_call_title => 'إيقاف التلفزيون مؤقتًا عند المكالمة';

  @override
  String get pause_cast_on_call_subtitle =>
      'أثناء البث، تؤدي المكالمة الواردة إلى إيقاف التشغيل مؤقتًا على التلفزيون واستئنافه عند انتهاء المكالمة.';

  @override
  String tv_standalone_consent_title(String device) {
    return 'الإبقاء على الجلسة على $device؟';
  }

  @override
  String tv_standalone_consent_body(String provider) {
    return 'سيتم تخزين بيانات اعتماد $provider مشفّرة على التلفزيون لتتمكن من متابعة المشاهدة بدون هاتفك. الخطر: على تلفزيون مُروّت أو مخترق يمكن استخراجها؛ والاقتران عبر رمز PIN ليس محصّنًا ضد مهاجم يلتقط عملية الاقتران (ثغرة معروفة).';
  }

  @override
  String get tv_standalone_consent_accept => 'تفعيل';

  @override
  String get tv_standalone_consent_decline => 'ليس الآن';

  @override
  String get tv_standalone_revoke_empty =>
      'لا يوجد تلفزيون يخزّن بيانات اعتماد.';

  @override
  String get tv_standalone_revoke_action =>
      'نسيان بيانات الاعتماد على هذا التلفزيون';

  @override
  String get slogan => 'مشغل IPTV';

  @override
  String get search => 'بحث';

  @override
  String get search_live_stream => 'البحث في البث المباشر';

  @override
  String get search_movie => 'البحث في الأفلام';

  @override
  String get search_series => 'البحث في المسلسلات';

  @override
  String get not_found_in_category => 'لم يتم العثور على محتوى في هذه الفئة';

  @override
  String get live_stream_not_found => 'لم يتم العثور على بث مباشر';

  @override
  String get movie_not_found => 'لم يتم العثور على فيلم';

  @override
  String get see_all => 'عرض الكل';

  @override
  String get popular_section_title => 'الأكثر رواجًا';

  @override
  String get popular_window_month => 'هذا الشهر';

  @override
  String get popular_window_year => 'هذا العام';

  @override
  String get popular_window_all_time => 'كل الأوقات';

  @override
  String get preview => 'معاينة';

  @override
  String get info => 'معلومات';

  @override
  String get close => 'إغلاق';

  @override
  String get reset => 'إعادة تعيين';

  @override
  String get delete => 'حذف';

  @override
  String get cancel => 'إلغاء';

  @override
  String get refresh => 'تحديث';

  @override
  String get back => 'رجوع';

  @override
  String get clear => 'مسح';

  @override
  String get clear_all => 'مسح الكل';

  @override
  String get day => 'يوم';

  @override
  String get clear_all_confirmation_message =>
      'هل أنت متأكد من رغبتك في حذف كل السجل؟';

  @override
  String get try_again => 'حاول مرة أخرى';

  @override
  String get player_exit_press_back_again => 'اضغط رجوع مرة أخرى للخروج';

  @override
  String get history => 'السجل';

  @override
  String get history_empty_message => 'ستظهر مقاطع الفيديو التي شاهدتها هنا';

  @override
  String get live => 'مباشر';

  @override
  String get live_streams => 'البث المباشر';

  @override
  String get on_live => 'مباشر';

  @override
  String get other_channels => 'قنوات أخرى';

  @override
  String get movies => 'أفلام';

  @override
  String get movie => 'فيلم';

  @override
  String get series_singular => 'مسلسل';

  @override
  String get series_plural => 'مسلسلات';

  @override
  String get category_id => 'معرف الفئة';

  @override
  String get channel_information => 'معلومات القناة';

  @override
  String get channel_id => 'معرف القناة';

  @override
  String get series_id => 'معرف المسلسل';

  @override
  String get quality => 'الجودة';

  @override
  String get stream_type => 'نوع البث';

  @override
  String get format => 'التنسيق';

  @override
  String get season => 'المواسم';

  @override
  String episode_count(Object count) {
    return '$count حلقة';
  }

  @override
  String duration(Object duration) {
    return 'المدة: $duration';
  }

  @override
  String get episode_duration => 'مدة الحلقة';

  @override
  String episode_duration_minutes(String minutes) {
    return '$minutes دقيقة';
  }

  @override
  String get creation_date => 'تاريخ الإضافة';

  @override
  String get release_date => 'تاريخ الإصدار';

  @override
  String get genre => 'النوع';

  @override
  String get cast => 'فريق التمثيل';

  @override
  String get director => 'المخرج';

  @override
  String get description => 'الوصف';

  @override
  String get video_track => 'مسار الفيديو';

  @override
  String get audio_track => 'مسار الصوت';

  @override
  String get speed => 'السرعة';

  @override
  String get load => 'تحميل';

  @override
  String get external_subtitle => 'ترجمة خارجية';

  @override
  String get external_subtitle_url => 'ترجمة خارجية (رابط)';

  @override
  String get subtitle_track => 'مسار الترجمة';

  @override
  String get settings => 'الإعدادات';

  @override
  String get hold_ok_for_options => 'اضغط مطولاً على OK للصوت والترجمة';

  @override
  String get general_settings => 'الإعدادات العامة';

  @override
  String get app_language => 'لغة التطبيق';

  @override
  String get continue_on_background => 'متابعة التشغيل في الخلفية';

  @override
  String get continue_on_background_description =>
      'متابعة التشغيل حتى عندما يكون التطبيق في الخلفية';

  @override
  String get auto_pip_on_home => 'نافذة عائمة عند الخروج';

  @override
  String get auto_pip_on_home_description =>
      'يقلص المشغل إلى نافذة عائمة عند مغادرة التطبيق';

  @override
  String get sleep_timer => 'مؤقت النوم';

  @override
  String get sleep_timer_off => 'متوقف';

  @override
  String get sleep_timer_minutes_suffix => 'د';

  @override
  String get sleep_timer_hours_suffix => 'س';

  @override
  String get refresh_contents => 'تحديث المحتوى';

  @override
  String get subtitle_settings => 'إعدادات الترجمة';

  @override
  String get subtitle_settings_description => 'تخصيص مظهر الترجمة';

  @override
  String get sample_text => 'نص ترجمة تجريبي\nسيبدو هكذا';

  @override
  String get font_settings => 'إعدادات الخط';

  @override
  String get font_size => 'حجم الخط';

  @override
  String get font_height => 'ارتفاع السطر';

  @override
  String get letter_spacing => 'تباعد الأحرف';

  @override
  String get word_spacing => 'تباعد الكلمات';

  @override
  String get padding => 'الحشو';

  @override
  String get color_settings => 'إعدادات الألوان';

  @override
  String get text_color => 'لون النص';

  @override
  String get background_color => 'لون الخلفية';

  @override
  String get style_settings => 'إعدادات النمط';

  @override
  String get font_weight => 'سُمك الخط';

  @override
  String get thin => 'رفيع';

  @override
  String get normal => 'عادي';

  @override
  String get medium => 'متوسط';

  @override
  String get bold => 'عريض';

  @override
  String get extreme_bold => 'عريض جداً';

  @override
  String get text_align => 'محاذاة النص';

  @override
  String get left => 'يسار';

  @override
  String get center => 'وسط';

  @override
  String get right => 'يمين';

  @override
  String get justify => 'ضبط';

  @override
  String get pick_color => 'اختر لوناً';

  @override
  String get my_playlists => 'قوائم التشغيل الخاصة بي';

  @override
  String get create_new_playlist => 'إنشاء قائمة تشغيل جديدة';

  @override
  String get loading_playlists => 'جارٍ تحميل قوائم التشغيل...';

  @override
  String get playlist_list => 'قائمة التشغيل';

  @override
  String get playlist_information => 'معلومات قائمة التشغيل';

  @override
  String get playlist_name => 'اسم قائمة التشغيل';

  @override
  String get playlist_name_placeholder => 'أدخل اسماً لقائمة التشغيل';

  @override
  String get playlist_name_required => 'اسم قائمة التشغيل مطلوب';

  @override
  String get playlist_name_min_2 => 'يجب أن يحتوي الاسم على حرفين على الأقل';

  @override
  String playlist_deleted(Object name) {
    return 'تم حذف $name';
  }

  @override
  String get playlist_delete_confirmation_title => 'حذف قائمة التشغيل';

  @override
  String playlist_delete_confirmation_message(Object name) {
    return 'هل أنت متأكد من رغبتك في حذف قائمة التشغيل \'$name\'؟\nلا يمكن التراجع عن هذا الإجراء.';
  }

  @override
  String get empty_playlist_title => 'لا توجد قوائم تشغيل بعد';

  @override
  String get empty_playlist_message =>
      'ابدأ بإنشاء قائمة التشغيل الأولى.\nيمكنك إضافة قوائم تشغيل بتنسيق Xtream Code أو M3U.';

  @override
  String get empty_playlist_button => 'إنشاء قائمة التشغيل الأولى';

  @override
  String get favorites => 'المفضلة';

  @override
  String get see_all_favorites => 'عرض الكل';

  @override
  String get added_to_favorites => 'تمت الإضافة إلى المفضلة';

  @override
  String get removed_from_favorites => 'تمت الإزالة من المفضلة';

  @override
  String get action_save_to_list => 'قائمتي';

  @override
  String get action_saved => 'تم الحفظ';

  @override
  String get remove_from_favorites => 'إزالة من المفضلة';

  @override
  String get select_playlist_type => 'اختر نوع قائمة التشغيل';

  @override
  String get select_playlist_message =>
      'اختر نوع قائمة التشغيل التي تريد إنشاءها';

  @override
  String get xtream_code_title =>
      'الاتصال باستخدام API URL واسم المستخدم وكلمة المرور';

  @override
  String get xtream_code_description =>
      'اتصل بسهولة باستخدام معلومات مزود IPTV الخاص بك';

  @override
  String get select_playlist_type_footer =>
      'يتم تخزين معلومات قائمة التشغيل بأمان على جهازك.';

  @override
  String get api_url => 'رابط API';

  @override
  String get api_url_required => 'رابط API مطلوب';

  @override
  String get username => 'اسم المستخدم';

  @override
  String get username_placeholder => 'أدخل اسم المستخدم';

  @override
  String get username_required => 'اسم المستخدم مطلوب';

  @override
  String get username_min_3 => 'يجب أن يحتوي اسم المستخدم على 3 أحرف على الأقل';

  @override
  String get password => 'كلمة المرور';

  @override
  String get password_placeholder => 'أدخل كلمة المرور';

  @override
  String get password_required => 'كلمة المرور مطلوبة';

  @override
  String get password_min_3 => 'يجب أن تحتوي كلمة المرور على 3 أحرف على الأقل';

  @override
  String get server_url => 'رابط الخادم';

  @override
  String get submitting => 'جارٍ الحفظ...';

  @override
  String get submit_create_playlist => 'حفظ قائمة التشغيل';

  @override
  String get subscription_details => 'تفاصيل الاشتراك';

  @override
  String subscription_remaining_day(Object days) {
    return 'الاشتراك: $days';
  }

  @override
  String get remaining_day_title => 'الوقت المتبقي';

  @override
  String remaining_day(Object days) {
    return '$days يوم';
  }

  @override
  String get connected => 'متصل';

  @override
  String get no_connection => 'لا يوجد اتصال';

  @override
  String get expired => 'منتهي الصلاحية';

  @override
  String get active_connection => 'اتصال نشط';

  @override
  String get maximum_connection => 'الحد الأقصى للاتصال';

  @override
  String get server_information => 'معلومات الخادم';

  @override
  String get timezone => 'المنطقة الزمنية';

  @override
  String get server_message => 'رسالة الخادم';

  @override
  String get all_datas_are_stored_in_device =>
      'يتم تخزين جميع البيانات بأمان على جهازك';

  @override
  String get url_format_validate_message =>
      'يجب أن يكون تنسيق الرابط مثل http://server:port';

  @override
  String get url_format_validate_error =>
      'يرجى إدخال رابط صحيح (يجب أن يبدأ بـ http:// أو https://)';

  @override
  String get playlist_name_already_exists =>
      'توجد قائمة تشغيل بهذا الاسم بالفعل';

  @override
  String get invalid_credentials =>
      'تعذر الحصول على استجابة من مزود IPTV، يرجى التحقق من معلوماتك';

  @override
  String get error_occurred => 'حدث خطأ';

  @override
  String get playback_failed => 'تعذّر تشغيل هذا المحتوى';

  @override
  String get connecting => 'جارٍ الاتصال';

  @override
  String get preparing_categories => 'جارٍ تحضير الفئات';

  @override
  String preparing_categories_exception(Object error) {
    return 'تعذر تحميل الفئات: $error';
  }

  @override
  String get preparing_live_streams => 'جارٍ تحميل القنوات المباشرة';

  @override
  String get preparing_live_streams_exception_1 =>
      'تعذر الحصول على القنوات المباشرة';

  @override
  String preparing_live_streams_exception_2(Object error) {
    return 'خطأ في تحميل القنوات المباشرة: $error';
  }

  @override
  String get preparing_movies => 'جارٍ فتح مكتبة الأفلام';

  @override
  String get preparing_movies_exception_1 => 'تعذر الحصول على الأفلام';

  @override
  String preparing_movies_exception_2(Object error) {
    return 'خطأ في تحميل الأفلام: $error';
  }

  @override
  String get preparing_series => 'جارٍ تحضير مكتبة المسلسلات';

  @override
  String get preparing_series_exception_1 => 'تعذر الحصول على المسلسلات';

  @override
  String preparing_series_exception_2(Object error) {
    return 'خطأ في تحميل المسلسلات: $error';
  }

  @override
  String get preparing_user_info_exception_1 =>
      'تعذر الحصول على معلومات المستخدم';

  @override
  String preparing_user_info_exception_2(Object error) {
    return 'خطأ في تحميل معلومات المستخدم: $error';
  }

  @override
  String get m3u_playlist_title => 'إضافة قائمة تشغيل بملف M3U أو رابط';

  @override
  String get m3u_playlist_description => 'يدعم ملفات تنسيق M3U التقليدية';

  @override
  String get m3u_playlist => 'قائمة تشغيل M3U';

  @override
  String get m3u_playlist_load_description =>
      'تحميل قنوات IPTV بملف قائمة تشغيل M3U أو رابط';

  @override
  String get playlist_name_hint => 'أدخل اسم قائمة التشغيل';

  @override
  String get playlist_name_min_length =>
      'يجب أن يكون اسم قائمة التشغيل على الأقل حرفين';

  @override
  String get source_type => 'نوع المصدر';

  @override
  String get url => 'رابط';

  @override
  String get file => 'ملف';

  @override
  String get m3u_url => 'رابط M3U';

  @override
  String get m3u_url_hint => 'http://example.com/playlist.m3u';

  @override
  String get m3u_url_required => 'رابط M3U مطلوب';

  @override
  String get url_format_error => 'أدخل تنسيق رابط صحيح';

  @override
  String get url_scheme_error => 'يجب أن يبدأ الرابط بـ http:// أو https://';

  @override
  String get m3u_file => 'ملف M3U';

  @override
  String get file_selected => 'تم اختيار الملف';

  @override
  String get select_m3u_file => 'اختر ملف M3U (.m3u, .m3u8)';

  @override
  String get please_select_m3u_file => 'يرجى اختيار ملف M3U';

  @override
  String get file_selection_error => 'حدث خطأ أثناء اختيار الملف';

  @override
  String get processing => 'جارٍ المعالجة...';

  @override
  String get create_playlist => 'إنشاء قائمة التشغيل';

  @override
  String get error_occurred_title => 'حدث خطأ';

  @override
  String get m3u_info_message =>
      'جميع البيانات محفوظة بأمان على جهازك.\nالتنسيقات المدعومة: .m3u, .m3u8\nتنسيق الرابط: يجب أن يبدأ بـ http:// أو https://';

  @override
  String get m3u_parse_error => 'خطأ في تحليل M3U';

  @override
  String get loading_m3u => 'تحميل M3U';

  @override
  String get preparing_m3u_exception_no_source => 'لم يتم العثور على مصدر M3U';

  @override
  String get preparing_m3u_exception_empty => 'ملف M3U فارغ';

  @override
  String preparing_m3u_exception_parse(Object error) {
    return 'خطأ في تحليل M3U: $error';
  }

  @override
  String get not_categorized => 'غير مصنف';

  @override
  String get loading_lists => 'تحميل القوائم...';

  @override
  String get all => 'الكل';

  @override
  String iptv_channels_count(Object count) {
    return 'قنوات IPTV ($count)';
  }

  @override
  String get unknown_channel => 'قناة غير معروفة';

  @override
  String get live_content => 'مباشر';

  @override
  String get movie_content => 'فيلم';

  @override
  String get series_content => 'مسلسل';

  @override
  String get media_content => 'وسائط';

  @override
  String get m3u_error => 'خطأ M3U';

  @override
  String get episode_short => 'حلقة';

  @override
  String season_number(Object number) {
    return 'الموسم $number';
  }

  @override
  String get image_loading => 'تحميل الصورة...';

  @override
  String get image_not_found => 'الصورة غير موجودة';

  @override
  String get select_all => 'حدد الكل';

  @override
  String get deselect_all => 'إلغاء تحديد الكل';

  @override
  String get hide_category => 'إخفاء الفئة';

  @override
  String get rating => 'تصنيف';

  @override
  String get remove_from_history => 'إزالة من السجل';

  @override
  String get remove_from_history_confirmation =>
      'هل أنت متأكد من أنك تريد إزالة هذا العنصر من سجل المشاهدة؟';

  @override
  String get remove => 'إزالة';

  @override
  String get clear_old_records => 'مسح السجلات القديمة';

  @override
  String get clear_old_records_confirmation =>
      'هل أنت متأكد من أنك تريد حذف سجلات المشاهدة الأقدم من 30 يومًا؟';

  @override
  String get clear_old => 'مسح القديم';

  @override
  String get clear_all_history => 'مسح كل السجل';

  @override
  String get clear_all_history_confirmation =>
      'هل أنت متأكد من أنك تريد حذف كل سجل المشاهدة؟';

  @override
  String get resume_failed => 'لم يعد هذا العنوان متاحًا في هذه القائمة';

  @override
  String get search_in_your_library => 'في مكتبتك';

  @override
  String get search_discover_tmdb => 'اكتشف على TMDb';

  @override
  String get search_not_in_lists => 'ليس في قوائمك';

  @override
  String get search_global_disabled =>
      'أضف مفتاح TMDb لاكتشاف عناوين خارج قوائمك.';

  @override
  String get search_enable_global => 'تفعيل البحث الشامل';

  @override
  String get search_key_rejected => 'تم رفض مفتاح TMDb. تحقق منه في الإعدادات.';

  @override
  String get search_tmdb_rate_limited =>
      'عمليات بحث كثيرة جدًا. أعد المحاولة بعد لحظة.';

  @override
  String get search_tmdb_error => 'تعذّر الوصول إلى TMDb.';

  @override
  String get search_add_to_wishlist => 'أضف إلى قائمة الرغبات';

  @override
  String get search_play_from => 'التشغيل من';

  @override
  String get search_not_available_body =>
      'ليس في قوائمك. احفظه وسنتحقق عند توفّره.';

  @override
  String get search_keep_typing_global => 'واصل الكتابة للبحث في TMDb';

  @override
  String get search_saved => 'تم الحفظ';

  @override
  String get search_saved_confirm => 'تمت الإضافة إلى قائمة رغباتك';

  @override
  String get search_removed_confirm => 'تمت الإزالة من قائمة رغباتك';

  @override
  String get search_in_wishlist_body =>
      'في قائمة رغباتك. سنُعلمك عندما يصبح متاحًا للمشاهدة.';

  @override
  String get key_space => 'مسافة';

  @override
  String get key_backspace => 'حذف';

  @override
  String get home_empty_title => 'لا توجد أفلام أو مسلسلات في هذه القائمة بعد.';

  @override
  String get home_empty_hint =>
      'استخدم “مباشر” من القائمة لمشاهدة القنوات، أو ابحث عن محتوى.';

  @override
  String get loading => 'جارٍ التحميل...';

  @override
  String get greeting_morning => 'صباح الخير';

  @override
  String get greeting_afternoon => 'مساء الخير';

  @override
  String get greeting_evening => 'مساء الخير';

  @override
  String get featured_today => 'المميز اليوم';

  @override
  String get search_catalog_hint => 'ابحث في كامل الكتالوج';

  @override
  String get search_placeholder => 'ابحث عن أفلام ومسلسلات وقنوات…';

  @override
  String get search_recent => 'عمليات البحث الأخيرة';

  @override
  String get search_recent_remove => 'إزالة';

  @override
  String get no_channels => 'لا توجد قنوات';

  @override
  String get no_results_filter => 'لا نتائج لهذا المرشّح';

  @override
  String get preferred_audio => 'الصوت المفضّل';

  @override
  String get preferred_subtitles => 'الترجمات المفضّلة';

  @override
  String get decoder_applies_next_video => 'يُطبَّق عند فتح الفيديو التالي';

  @override
  String no_results_for(String query) {
    return 'لا نتائج لـ \"$query\"';
  }

  @override
  String saved_titles_count(int count) {
    return '$count عنوانًا محفوظًا';
  }

  @override
  String get history_cleared => 'تم مسح سجل المشاهدة';

  @override
  String get history_clear_failed => 'تعذّر مسح سجل المشاهدة';

  @override
  String get appearance => 'المظهر';

  @override
  String get theme => 'سمة';

  @override
  String get standard => 'قياسي';

  @override
  String get light => 'فاتح';

  @override
  String get dark => 'داكن';

  @override
  String get trailer => 'الإعلان';

  @override
  String get new_ep => 'جديد';

  @override
  String get continue_watching => 'متابعة المشاهدة';

  @override
  String get start_watching => 'ابدأ المشاهدة';

  @override
  String continue_watching_label(String season, String episode) {
    return 'متابعة: الموسم $season الحلقة $episode';
  }

  @override
  String get player_settings => 'إعدادات المشغل';

  @override
  String get brightness_gesture => 'إيماءة السطوع';

  @override
  String get brightness_gesture_description =>
      'التحكم في السطوع عن طريق السحب عموديًا على الجانب الأيسر';

  @override
  String get volume_gesture => 'إيماءة الصوت';

  @override
  String get volume_gesture_description =>
      'التحكم في الصوت عن طريق السحب عموديًا على الجانب الأيمن';

  @override
  String get seek_gesture => 'إيماءة البحث';

  @override
  String get seek_gesture_description => 'البحث عن طريق السحب أفقيًا';

  @override
  String get speed_up_on_long_press => 'تسريع عند الضغط الطويل';

  @override
  String get speed_up_on_long_press_description =>
      'تسريع التشغيل عند الضغط الطويل';

  @override
  String get seek_on_double_tap => 'البحث عند النقر المزدوج';

  @override
  String get seek_on_double_tap_description =>
      'البحث للأمام/للخلف بالنقر المزدوج';

  @override
  String get copied_to_clipboard => 'تم النسخ إلى الحافظة';

  @override
  String get about => 'حول';

  @override
  String get app_version => 'إصدار التطبيق';

  @override
  String get support_on_github => 'دعم على GitHub';

  @override
  String get support_on_github_description => 'ساهم في المشروع على GitHub';

  @override
  String get last_channel => 'القناة الأخيرة';

  @override
  String get select_channel => 'اختر القناة';

  @override
  String get episodes => 'حلقات';

  @override
  String get next_episode => 'الحلقة التالية';

  @override
  String get categories => 'الفئات';

  @override
  String get seasons => 'المواسم';

  @override
  String season_number_format(int number) {
    return 'الموسم $number';
  }

  @override
  String episode_count_format(int count) {
    return '$count حلقة';
  }

  @override
  String channel_count_format(int count) {
    return '$count قناة';
  }

  @override
  String get video_info => 'معلومات الفيديو';

  @override
  String get video_info_not_found => 'لم يتم العثور على معلومات الفيديو';

  @override
  String get name => 'الاسم';

  @override
  String get content_type => 'نوع المحتوى';

  @override
  String get plot => 'الحبكة';

  @override
  String get duration_unknown => 'غير معروف';

  @override
  String get url_copied_to_clipboard => 'تم نسخ الرابط إلى الحافظة';

  @override
  String get stream_id => 'معرف البث';

  @override
  String get epg_channel_id => 'معرف قناة EPG';

  @override
  String get category => 'الفئة';

  @override
  String get add_to_favorites => 'إضافة إلى المفضلة';

  @override
  String get no_tracks_available => 'لا توجد مسارات متاحة';

  @override
  String get live_stream_content_type => 'بث مباشر';

  @override
  String get movie_content_type => 'فيلم';

  @override
  String get series_content_type => 'مسلسل';

  @override
  String get last_update => 'آخر تحديث';

  @override
  String get minutes => 'دقيقة';

  @override
  String get duration_label => 'المدة';

  @override
  String get tmdb_global_search => 'البحث الشامل في TMDb';

  @override
  String get tmdb_credential_configured => 'تم تخزين بيانات اعتماد TMDb بأمان';

  @override
  String get tmdb_credential_missing =>
      'أضف مفتاح TMDb API أو رمز الوصول للقراءة لتفعيل البحث الشامل';

  @override
  String get tmdb_credential_label => 'رمز TMDb API';

  @override
  String get tmdb_credential_field_label => 'مفتاح API أو رمز الوصول للقراءة';

  @override
  String get tmdb_credential_save => 'حفظ بيانات الاعتماد';

  @override
  String get tmdb_credential_saved => 'تم حفظ بيانات اعتماد TMDb';

  @override
  String get tmdb_search_hint => 'ابحث عن الأفلام والمسلسلات على TMDb';

  @override
  String get tmdb_search_button => 'بحث';

  @override
  String get tmdb_search_description =>
      'اكتب 3 أحرف على الأقل واضغط على بحث. يتم تخزين النتائج مؤقتًا لمدة 24 ساعة لتقليل استخدام API.';

  @override
  String get tmdb_exact_match => 'تطابق تام';

  @override
  String get tmdb_not_found_in_playlists =>
      'غير موجود في قوائم التشغيل الخاصة بك';

  @override
  String tmdb_available_in(Object count) {
    return 'متاح في $count عنصر من قائمة التشغيل';
  }

  @override
  String get tmdb_wishlist => 'قائمة الرغبات';

  @override
  String get save => 'حفظ';

  @override
  String get export_playlists_and_settings => 'تصدير قوائم التشغيل والإعدادات';

  @override
  String get export_subtitle =>
      'حفظ جميع قوائم التشغيل وبيانات الاعتماد وإعدادات التطبيق';

  @override
  String get import_playlists_and_settings =>
      'استيراد قوائم التشغيل والإعدادات';

  @override
  String get import_subtitle =>
      'استعادة قوائم التشغيل واستبدال الإعدادات المتطابقة';

  @override
  String get backup_section => 'النسخ الاحتياطي';

  @override
  String get tmdb_credential_section => 'رمز TMDb API';

  @override
  String get export_success => 'تم تصدير النسخة الاحتياطية بنجاح';

  @override
  String get export_cancelled => 'تم إلغاء تصدير النسخة الاحتياطية';

  @override
  String get export_failed => 'فشل تصدير النسخة الاحتياطية';

  @override
  String import_success(Object count) {
    return 'تم استيراد النسخة الاحتياطية: تمت استعادة $count قائمة تشغيل';
  }

  @override
  String get import_cancelled => 'تم إلغاء استيراد النسخة الاحتياطية';

  @override
  String get import_failed => 'فشل استيراد النسخة الاحتياطية';

  @override
  String import_summary(int created, int updated, int skipped) {
    return 'تم الاستيراد: $created جديدة، $updated محدثة، $skipped متخطاة';
  }

  @override
  String get backup_passphrase_title => 'حماية هذه النسخة الاحتياطية';

  @override
  String get backup_passphrase_subtitle =>
      'اختر عبارة مرور لتشفير النسخة الاحتياطية. اتركها فارغة لتصدير JSON غير مشفر (ستكون بيانات الاعتماد قابلة للقراءة).';

  @override
  String get backup_passphrase_field => 'عبارة المرور';

  @override
  String get backup_passphrase_confirm => 'تأكيد عبارة المرور';

  @override
  String get backup_passphrase_mismatch => 'عبارات المرور غير متطابقة';

  @override
  String get backup_passphrase_required =>
      'هذه النسخة الاحتياطية مشفرة. أدخل عبارة المرور المستخدمة عند إنشائها.';

  @override
  String get backup_passphrase_invalid =>
      'عبارة مرور خاطئة أو نسخة احتياطية تالفة';

  @override
  String get backup_invalid_format => 'ملف النسخة الاحتياطية غير صالح';

  @override
  String backup_schema_unsupported(String version) {
    return 'إصدار النسخة الاحتياطية غير مدعوم: $version';
  }

  @override
  String get backup_plain_warning =>
      'التصدير بدون تشفير يترك عناوين URL وأسماء المستخدمين وكلمات المرور قابلة للقراءة في الملف.';

  @override
  String get backup_strategy_title =>
      'سيؤدي الاستيراد إلى استبدال قوائم التشغيل التي تحمل نفس المعرف.';

  @override
  String get backup_strategy_overwrite => 'استبدال الموجود';

  @override
  String get backup_strategy_keep_local => 'الاحتفاظ بالنسخ المحلية';

  @override
  String get backup_encrypt => 'تشفير';

  @override
  String get backup_skip_encryption => 'بدون تشفير';

  @override
  String get search_no_results => 'لم يتم العثور على نتائج';

  @override
  String get search_in_your_lists => 'في قوائمك';

  @override
  String get search_from_your_iptv => 'من IPTV الخاص بك';

  @override
  String get search_tmdb_section => 'TMDb';

  @override
  String get search_watch_action => 'مشاهدة';

  @override
  String playlist_load_failed(String error) {
    return 'فشل تحميل قوائم التشغيل: $error';
  }

  @override
  String playlist_save_failed(String error) {
    return 'فشل حفظ قائمة التشغيل: $error';
  }

  @override
  String playlist_update_failed(String error) {
    return 'فشل تحديث قائمة التشغيل: $error';
  }

  @override
  String playlist_delete_failed(String error) {
    return 'فشل حذف قائمة التشغيل: $error';
  }

  @override
  String m3u_file_read_failed(String error) {
    return 'تعذر قراءة ملف M3U: $error';
  }

  @override
  String get m3u_url_invalid_scheme =>
      'يجب أن يبدأ عنوان URL بـ http:// أو https://';

  @override
  String m3u_url_http_status(String status) {
    return 'أعاد عنوان M3U URL استجابة HTTP $status';
  }

  @override
  String get m3u_url_response_too_large => 'قائمة M3U أكبر من 50 ميغابايت';

  @override
  String m3u_url_fetch_failed(String error) {
    return 'تعذر تنزيل عنوان M3U URL: $error';
  }

  @override
  String get search_filter_all => 'الكل';

  @override
  String get search_filter_movies => 'الأفلام';

  @override
  String get search_filter_tv => 'TV';

  @override
  String get search_filter_wishlist => 'قائمة الرغبات';

  @override
  String get search_filter_people => 'الممثلون';

  @override
  String get search_person_hint => 'ابحث عن ممثل لعرض أعماله';

  @override
  String get search_person_no_results => 'لا توجد نتائج لهذا الممثل';

  @override
  String get search_back_to_actors => 'العودة إلى الممثلين';

  @override
  String get search_filter_studios => 'الاستوديوهات';

  @override
  String get search_studio_hint => 'ابحث عن استوديو لعرض أعماله';

  @override
  String get search_studio_no_results => 'لا توجد نتائج لهذا الاستوديو';

  @override
  String get search_back_to_studios => 'العودة إلى الاستوديوهات';

  @override
  String get search_filter_genre => 'الأنواع';

  @override
  String get search_genre_hint => 'اختر نوعًا لعرض عناوينك';

  @override
  String get search_genre_no_results => 'لا تملك أي عناوين من هذا النوع';

  @override
  String get search_back_to_genres => 'العودة إلى الأنواع';

  @override
  String get search_voice => 'البحث الصوتي';

  @override
  String get search_clear_history => 'مسح السجل';

  @override
  String get search_clear_history_confirm =>
      'هل تريد إزالة جميع عمليات البحث الأخيرة؟';

  @override
  String get search_remove_from_wishlist => 'إزالة من قائمة الرغبات';

  @override
  String get search_wishlist_empty =>
      'قائمة رغباتك فارغة. اضغط على إشارة الحفظ في أي نتيجة من TMDb لحفظها هنا.';

  @override
  String get search_detail_overview => 'نظرة عامة';

  @override
  String get search_detail_genres => 'الأنواع';

  @override
  String search_detail_runtime(int minutes) {
    return '$minutes دقيقة';
  }

  @override
  String search_detail_open_in_playlist(String playlist) {
    return 'فتح في $playlist';
  }

  @override
  String get search_detail_not_in_playlists => 'غير موجود في أي من قوائمك';

  @override
  String get stream_info => 'معلومات البث';

  @override
  String get resolution => 'الدقة';

  @override
  String get frames_per_second => 'إطار في الثانية';

  @override
  String get video_codec => 'ترميز الفيديو';

  @override
  String get audio_codec => 'ترميز الصوت';

  @override
  String get audio_channels => 'قنوات الصوت';

  @override
  String get bitrate => 'معدل البت';

  @override
  String get sort_recently_added => 'المضاف حديثاً';

  @override
  String get view_all_movies => 'كل الأفلام';

  @override
  String get view_all_series => 'كل المسلسلات';

  @override
  String get view_all_live => 'كل القنوات';

  @override
  String get import_from_url => 'الاستيراد من رابط';

  @override
  String get import_url_subtitle =>
      'تنزيل ملف النسخة الاحتياطية عبر HTTP — مفيد على أجهزة التلفاز بدون منتقي ملفات';

  @override
  String get import_url_hint => 'https://example.com/backup.aipbak';

  @override
  String get import_url_invalid => 'رابط غير صالح';

  @override
  String get import_url_failed => 'تعذر تنزيل النسخة الاحتياطية';

  @override
  String get import_from_device => 'تصفح الجهاز';

  @override
  String get import_from_device_subtitle =>
      'متصفح ملفات داخل التطبيق — يعمل على أجهزة التلفاز بدون منتقي ملفات النظام';

  @override
  String get file_browser_root_picker => 'تغيير المجلد الافتتاحي';

  @override
  String get file_browser_parent_directory => 'المجلد الأعلى';

  @override
  String get file_browser_permission_denied =>
      'تم رفض إذن التخزين. امنحه من إعدادات النظام لتصفح الملفات.';

  @override
  String get file_browser_unreadable => 'لا يمكن قراءة هذا المجلد.';

  @override
  String get file_browser_no_roots =>
      'لم يتم العثور على تخزين قابل للوصول على هذا الجهاز.';

  @override
  String get file_browser_empty => 'لا توجد ملفات متوافقة في هذا المجلد.';

  @override
  String get exit_confirm_title => 'هل تريد الخروج من التطبيق؟';

  @override
  String get exit_confirm_message => 'أنت على وشك الخروج من Rensi IPTV.';

  @override
  String get exit_confirm_action => 'خروج';

  @override
  String get nav_home => 'الرئيسية';

  @override
  String get nav_browse => 'تصفح';

  @override
  String get nav_live => 'مباشر';

  @override
  String get nav_my_list => 'قائمتي';

  @override
  String get onboarding_requirements_hint =>
      'ستحتاج إلى رابط أو بيانات الدخول من مزوّد IPTV الخاص بك';

  @override
  String get nav_settings => 'الإعدادات';

  @override
  String get empty_list_title => 'قائمتك فارغة';

  @override
  String get empty_list_body => 'أضف عناوين إلى قائمتك وستجدها هنا.';

  @override
  String get action_browse_catalogue => 'تصفح الكتالوج';

  @override
  String get video_decoding_label => 'فك ترميز الفيديو';

  @override
  String get video_decoding_description =>
      'يعمل الوضع التلقائي على معظم الأجهزة. غيّره فقط إذا تعذّر تشغيل قناة.';

  @override
  String get video_decoding_auto => 'تلقائي';

  @override
  String get video_decoding_hw => 'عتاد مباشر';

  @override
  String get video_decoding_software => 'برمجي';

  @override
  String get downloads_title => 'التنزيلات';

  @override
  String get downloads_empty => 'لا توجد تنزيلات بعد';

  @override
  String get downloads_storage_used => 'مساحة التخزين المستخدمة';

  @override
  String get download_status_queued => 'في قائمة الانتظار';

  @override
  String get download_status_downloading => 'جارٍ التنزيل';

  @override
  String get download_status_paused => 'متوقف مؤقتًا';

  @override
  String get download_status_complete => 'مكتمل';

  @override
  String get download_status_failed => 'فشل';

  @override
  String get download_pause => 'إيقاف مؤقت';

  @override
  String get download_resume => 'استئناف';

  @override
  String get download_cancel => 'إلغاء';

  @override
  String get download_delete => 'حذف';

  @override
  String get download_send_to_tv => 'إرسال إلى TV';

  @override
  String get download_for_offline => 'التنزيل للمشاهدة دون اتصال';

  @override
  String get download_available_offline => 'متاح دون اتصال';

  @override
  String get import_file => 'Import file';

  @override
  String get importing => 'Importing…';

  @override
  String get download_failed_retry => 'فشل التنزيل — انقر لإعادة المحاولة';

  @override
  String get download_on_cellular_title => 'Download on mobile data?';

  @override
  String get download_on_cellular_body =>
      'You\'re on mobile data and this download may use a lot of it. Continue?';

  @override
  String get download_anyway => 'Download';

  @override
  String get reminder_needs_notifications =>
      'Turn on notifications to get reminders.';

  @override
  String get tv_ready_subtitle => 'جاهز لاستقبال المحتوى من هاتفك';

  @override
  String get tv_playback_settings => 'إعدادات التشغيل';

  @override
  String get tv_replay_failed => 'تعذّر استرجاع هذا المحتوى لتشغيله.';

  @override
  String get cast_need_wifi =>
      'اتصل بنفس شبكة Wi‑Fi المتصل بها التلفزيون للإرسال إلى الشاشة.';

  @override
  String get download_err_http => 'خطأ HTTP';

  @override
  String get download_err_start_failed => 'تعذّر بدء التنزيل';

  @override
  String get download_err_file_missing => 'الملف الذي تم تنزيله لم يعد متاحًا';

  @override
  String get download_err_canceled => 'تم إلغاء التنزيل أو لم يتم العثور عليه';

  @override
  String get download_err_server_page =>
      'أعاد الخادم صفحة خطأ (انتهت صلاحية الجلسة أو المعرف غير صالح)';

  @override
  String get download_err_generic => 'فشل التنزيل';

  @override
  String get download_retry => 'إعادة المحاولة';

  @override
  String get tv_cast_replay_hint =>
      'تمت مشاهدته عبر البث من هاتفك. أعد إرساله من هاتفك لتشغيله هنا.';

  @override
  String tv_status_discoverable(String deviceName) {
    return 'مرئي باسم $deviceName';
  }

  @override
  String get tv_status_error => 'غير موجود على هذه الشبكة';

  @override
  String get tv_empty_step_wifi => 'نفس شبكة Wi-Fi الخاصة بالتلفاز';

  @override
  String get tv_empty_step_phone => 'افتح Rensi على هاتفك';

  @override
  String get tv_empty_step_cast => 'اضغط على البث واختر هذا التلفاز';

  @override
  String get tv_history_hint => 'تابع من حيث توقفت';

  @override
  String get tv_preparing_series => 'جارٍ التحضير…';

  @override
  String get developer => 'المطوّر';

  @override
  String get dev_account => 'الحساب';

  @override
  String get dev_server => 'الخادم';

  @override
  String get dev_application => 'التطبيق';

  @override
  String get dev_catalogue => 'الكتالوج';

  @override
  String get dev_playlist => 'قائمة التشغيل';

  @override
  String get dev_expires => 'تاريخ الانتهاء';

  @override
  String get dev_trial => 'حساب تجريبي';

  @override
  String get dev_active_connections => 'الاتصالات النشطة';

  @override
  String get dev_max_connections => 'الحد الأقصى للاتصالات';

  @override
  String get dev_created => 'تاريخ الإنشاء';

  @override
  String get dev_output_formats => 'الصيغ المسموح بها';

  @override
  String get dev_server_url => 'عنوان URL للخادم';

  @override
  String get dev_port => 'المنفذ';

  @override
  String get dev_https_port => 'منفذ HTTPS';

  @override
  String get dev_protocol => 'البروتوكول';

  @override
  String get dev_rtmp_port => 'منفذ RTMP';

  @override
  String get dev_server_time => 'وقت الخادم';

  @override
  String get dev_build_number => 'رقم الإصدار';

  @override
  String get dev_schema_version => 'مخطط قاعدة البيانات';

  @override
  String get dev_last_sync => 'آخر مزامنة';

  @override
  String get dev_never => 'أبدًا';

  @override
  String get dev_source_url => 'عنوان URL للمصدر';

  @override
  String get dev_series => 'المسلسلات';

  @override
  String get dev_items => 'العناصر';

  @override
  String get dev_yes => 'نعم';

  @override
  String get dev_no => 'لا';

  @override
  String get dev_no_data => 'لا توجد بيانات متاحة';

  @override
  String get dev_status => 'الحالة';

  @override
  String get tv_home_section => 'الشاشة الرئيسية لـ Google TV';

  @override
  String get tv_home_section_subtitle =>
      'اختر ما ينشره Rensi على الشاشة الرئيسية للتلفاز';

  @override
  String get tv_home_movies => 'صف الأفلام';

  @override
  String get tv_home_series => 'صف المسلسلات';

  @override
  String get tv_home_live => 'صف البث المباشر';

  @override
  String get tv_home_watch_next => 'متابعة المشاهدة';

  @override
  String get tv_home_watch_next_subtitle =>
      'ما لم تكمله يظهر في صف «متابعة المشاهدة» على التلفاز';

  @override
  String get tv_home_row_movies => 'Rensi · أفلام';

  @override
  String get tv_home_row_series => 'Rensi · مسلسلات';

  @override
  String get tv_home_row_live => 'Rensi · بث مباشر';

  @override
  String tv_home_published(int count) {
    return 'تم النشر: $count بطاقة';
  }

  @override
  String get tv_home_not_published => 'غير منشور';

  @override
  String tv_home_published_hidden(int count) {
    return '$count بطاقة · لم تظهر بعد على الشاشة الرئيسية';
  }

  @override
  String get tv_home_add_row => 'إظهار هذا الصف على الشاشة الرئيسية';

  @override
  String get tv_home_add_row_subtitle => 'سيطلب منك التلفزيون التأكيد';

  @override
  String get tv_home_single_row_subtitle =>
      'تظهر بطاقات Rensi في صف واحد؛ اختر ما يتضمنه';

  @override
  String get tv_home_include_movies => 'تضمين الأفلام';

  @override
  String get tv_home_include_series => 'تضمين المسلسلات';

  @override
  String get tv_home_include_live => 'تضمين البث المباشر';

  @override
  String tv_home_in_row(int count) {
    return '$count بطاقة في صف Rensi';
  }

  @override
  String tv_home_sent_unknown(int count) {
    return 'تم إرسال $count بطاقة · هذه الشاشة لا توضح ما إذا كانت تعرضها';
  }

  @override
  String get tv_home_watch_next_google =>
      'يرسل Rensi ما لم تكمل مشاهدته، لكن Google TV يقرر عرضه وقد يستبعد التطبيقات التي لم تعتمدها Google';

  @override
  String get tv_home_diagnostics => 'تشخيص الشاشة الرئيسية';

  @override
  String get tv_home_diagnostics_subtitle => 'ما أُرسل إلى التلفزيون وما قبله';
}
