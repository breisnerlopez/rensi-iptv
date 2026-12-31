// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Turkish (`tr`).
class AppLocalizationsTr extends AppLocalizations {
  AppLocalizationsTr([String locale = 'tr']) : super(locale);

  @override
  String get accent_color => 'Vurgu rengi';

  @override
  String get search_trending => 'Trend';

  @override
  String get dvr_record => 'Kaydet';

  @override
  String get dvr_stop => 'Kaydı durdur';

  @override
  String get dvr_recording => 'Kaydediliyor…';

  @override
  String get dvr_saved => 'Kayıt kaydedildi';

  @override
  String get dvr_failed => 'Bu yayın kaydedilemedi';

  @override
  String get dvr_experimental => 'DVR (deneysel)';

  @override
  String get dvr_experimental_hint =>
      'Bir canlı kanalı izlerken kaydedin. Güvenilirlik sağlayıcıya bağlıdır.';

  @override
  String get epg_catchup_play => 'Baştan izle';

  @override
  String get epg_catchup_unavailable =>
      'Bu program için geri sarma kullanılamıyor';

  @override
  String get epg_section => 'TV Rehberi (EPG)';

  @override
  String get epg_xmltv_url => 'XMLTV rehber URL\'si';

  @override
  String get epg_xmltv_hint =>
      'İsteğe bağlı. Şimdi/sonraki için tam program rehberi (XMLTV).';

  @override
  String get epg_refresh => 'Kaydet ve yenile';

  @override
  String epg_refreshed(Object count) {
    return 'Rehber güncellendi ($count program)';
  }

  @override
  String get epg_refresh_failed => 'Rehber yüklenemedi';

  @override
  String get epg_guide => 'Rehber';

  @override
  String get set_reminder => 'Hatırlat';

  @override
  String get reminder_set => 'Hatırlatıcı ayarlandı';

  @override
  String get reminder_removed => 'Hatırlatıcı kaldırıldı';

  @override
  String get confirm => 'Onayla';

  @override
  String get parental_control => 'Ebeveyn denetimi';

  @override
  String get parental_enter_pin => 'PIN girin';

  @override
  String get parental_wrong_pin => 'Yanlış PIN';

  @override
  String get parental_set_pin => 'PIN ayarla';

  @override
  String get parental_remove_pin => 'PIN\'i kaldır';

  @override
  String get parental_lock_category => 'Kilitle (ebeveyn)';

  @override
  String get parental_pin_hint => '4 haneli PIN';

  @override
  String get parental_locked_note =>
      'Kilitli kategoriler açılırken PIN ister. Etkinleştirmek için bir PIN ayarlayın.';

  @override
  String get amoled_dark => 'AMOLED (saf siyah)';

  @override
  String get open_external_player => 'Harici oynatıcıda aç';

  @override
  String get external_player_failed => 'Harici oynatıcı bulunamadı';

  @override
  String get reorder => 'Yeniden sırala';

  @override
  String get reorder_done => 'Bitti';

  @override
  String get screen_fit => 'Ekran uyumu';

  @override
  String get fit_contain => 'Sığdır';

  @override
  String get fit_cover => 'Yakınlaştır';

  @override
  String get fit_fill => 'Uzat';

  @override
  String get tmdb_onboarding_title => 'En iyi görselleri edinin';

  @override
  String get tmdb_onboarding_body =>
      'Rensi, kataloğunuz için afiş ve arka plan görsellerini göstermek amacıyla TMDb kullanır. En iyi deneyim için ücretsiz TMDb API anahtarınızı ekleyin veya atlayın — daha sonra Ayarlar\'dan ekleyebilirsiniz.';

  @override
  String get tmdb_onboarding_skip => 'Şimdilik atla';

  @override
  String get cast_audio => 'Ses';

  @override
  String get cast_subtitles => 'Altyazılar';

  @override
  String get cast_subtitles_off => 'Kapalı';

  @override
  String get paste => 'Yapıştır';

  @override
  String get show_password => 'Şifreyi göster';

  @override
  String get hide_password => 'Şifreyi gizle';

  @override
  String get prebuffer_too_slow => 'Bu kalite için bağlantı çok yavaş';

  @override
  String get prebuffer_preparing => 'Hazırlanıyor…';

  @override
  String get prebuffer_ready => 'Akıcı oynatmaya hazır';

  @override
  String get prebuffer_slow => 'Yavaş bağlantı';

  @override
  String get prebuffer_stalled => 'Veri yok — bağlantını kontrol et';

  @override
  String get prebuffer_play_now => 'Şimdi oynat';

  @override
  String get cast_gate_prompt => 'TV\'ye gönderilsin mi?';

  @override
  String get cast_gate_play_now => 'Burada oynat';

  @override
  String get cast_to_tv => 'TV\'ye yayınla';

  @override
  String get cast_sent_to_tv => 'TV\'ye gönderildi';

  @override
  String get cast_send_failed => 'TV\'ye gönderilemedi';

  @override
  String get cast_searching => 'Ağınızdaki TV\'ler aranıyor…';

  @override
  String get cast_no_devices =>
      'TV bulunamadı. Uygulamanın TV\'nizde açık olduğundan ve ikisinin de aynı Wi-Fi ağında olduğundan emin olun.';

  @override
  String get cast_choose_device => 'Bir TV seçin';

  @override
  String get cast_connecting => 'Bağlanıyor…';

  @override
  String get cast_enter_pin => 'TV\'nizde görünen kodu girin';

  @override
  String get cast_pair => 'Eşleştir';

  @override
  String get cast_pairing => 'Eşleştiriliyor…';

  @override
  String get cast_wrong_pin => 'Yanlış kod. Tekrar deneyin.';

  @override
  String get cast_playing_on => 'Şurada oynatılıyor:';

  @override
  String get cast_remote_hint => 'Telefonunuz kumandanızdır';

  @override
  String get cast_stop => 'Yayını durdur';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get cast_active => 'Casting to TV';

  @override
  String get cast_error => 'TV\'ye bağlanılamadı';

  @override
  String get cast_retry => 'Yeniden dene';

  @override
  String cast_tv_volume(int value) {
    return 'TV sesi  %$value';
  }

  @override
  String get tv_standalone_section => 'TV / Yayın';

  @override
  String get tv_standalone_master_title =>
      'Telefon olmadan TV\'de izlemeye devam et';

  @override
  String get tv_standalone_master_subtitle =>
      'Güvenilir bir TV\'nin, uygulamayı kapattıktan sonra oynatmaya devam edebilmesi için sağlayıcı kimlik bilgilerinizi şifreli olarak saklamasına izin verir. Varsayılan olarak kapalı.';

  @override
  String get pause_cast_on_call_title => 'Arama sırasında TV\'yi duraklat';

  @override
  String get pause_cast_on_call_subtitle =>
      'Yayın sırasında gelen bir arama TV\'deki oynatmayı duraklatır ve arama bitince devam ettirir.';

  @override
  String tv_standalone_consent_title(String device) {
    return 'Oturum $device üzerinde tutulsun mu?';
  }

  @override
  String tv_standalone_consent_body(String provider) {
    return '$provider kimlik bilgileriniz, telefonunuz olmadan izlemeye devam edebilmeniz için TV\'de ŞİFRELİ olarak saklanacak. Risk: rootlanmış veya ele geçirilmiş bir TV\'de çıkarılabilirler; PIN ile eşleştirme, eşleştirmeyi yakalayan bir saldırgana karşı korumalı değildir (bilinen bir güvenlik açığı).';
  }

  @override
  String get tv_standalone_consent_accept => 'Aç';

  @override
  String get tv_standalone_consent_decline => 'Şimdi değil';

  @override
  String get tv_standalone_revoke_empty =>
      'Hiçbir TV\'de saklanan kimlik bilgisi yok.';

  @override
  String get tv_standalone_revoke_action =>
      'Bu TV\'deki kimlik bilgilerini unut';

  @override
  String get slogan => 'IPTV Oynatıcı';

  @override
  String get search => 'Ara';

  @override
  String get search_live_stream => 'Canlı yayın ara';

  @override
  String get search_movie => 'Film ara';

  @override
  String get search_series => 'Dizi ara';

  @override
  String get not_found_in_category => 'Bu kategoride içerik bulunamadı';

  @override
  String get live_stream_not_found => 'Canlı yayın bulunamadı';

  @override
  String get movie_not_found => 'Film bulunamadı';

  @override
  String get see_all => 'Tümünü Görüntüle';

  @override
  String get popular_section_title => 'Popüler';

  @override
  String get popular_window_month => 'Bu ay';

  @override
  String get popular_window_year => 'Bu yıl';

  @override
  String get popular_window_all_time => 'Tüm zamanlar';

  @override
  String get preview => 'Önizleme';

  @override
  String get info => 'Bilgi';

  @override
  String get close => 'Kapat';

  @override
  String get reset => 'Sıfırla';

  @override
  String get delete => 'Sil';

  @override
  String get cancel => 'İptal';

  @override
  String get refresh => 'Yenile';

  @override
  String get back => 'Geri';

  @override
  String get clear => 'Temizle';

  @override
  String get clear_all => 'Tümünü Temizle';

  @override
  String get day => 'Gün';

  @override
  String get clear_all_confirmation_message =>
      'Tüm izleme geçmişini silmek istediğinize emin misiniz?';

  @override
  String get try_again => 'Tekrar Dene';

  @override
  String get player_exit_press_back_again =>
      'Çıkmak için tekrar geri tuşuna basın';

  @override
  String get history => 'Geçmiş';

  @override
  String get history_empty_message =>
      'Video izlemeye başladığınızda burada görünecek';

  @override
  String get live => 'Canlı';

  @override
  String get live_streams => 'Canlı Yayınlar';

  @override
  String get on_live => 'Canlı';

  @override
  String get other_channels => 'Diğer Kanallar';

  @override
  String get movies => 'Filmler';

  @override
  String get movie => 'Film';

  @override
  String get series_singular => 'Dizi';

  @override
  String get series_plural => 'Diziler';

  @override
  String get category_id => 'Kategori ID';

  @override
  String get channel_information => 'Kanal Bilgileri';

  @override
  String get channel_id => 'Kanal ID';

  @override
  String get series_id => 'Dizi ID';

  @override
  String get quality => 'Kalite';

  @override
  String get stream_type => 'Yayın Türü';

  @override
  String get format => 'Format';

  @override
  String get season => 'Sezonlar';

  @override
  String episode_count(Object count) {
    return '$count Bölüm';
  }

  @override
  String duration(Object duration) {
    return 'Süre: $duration';
  }

  @override
  String get episode_duration => 'Bölüm Süresi';

  @override
  String episode_duration_minutes(String minutes) {
    return '$minutes dk';
  }

  @override
  String get creation_date => 'Eklenme Tarihi';

  @override
  String get release_date => 'Çıkış Tarihi';

  @override
  String get genre => 'Tür';

  @override
  String get cast => 'Oyuncular';

  @override
  String get director => 'Yönetmen';

  @override
  String get description => 'Açıklama';

  @override
  String get video_track => 'Video Parçası';

  @override
  String get audio_track => 'Ses Parçası';

  @override
  String get speed => 'Hız';

  @override
  String get load => 'Yükle';

  @override
  String get external_subtitle => 'Harici altyazı';

  @override
  String get external_subtitle_url => 'Harici altyazı (URL)';

  @override
  String get subtitle_track => 'Altyazı Parçası';

  @override
  String get settings => 'Ayarlar';

  @override
  String get hold_ok_for_options =>
      'Ses ve altyazı için OK tuşunu basılı tutun';

  @override
  String get general_settings => 'Genel Ayarlar';

  @override
  String get app_language => 'Uygulama Dili';

  @override
  String get continue_on_background => 'Arka Planda Çalmaya Devam Et';

  @override
  String get continue_on_background_description =>
      'Uygulama arka planda olsa da oynatmaya devam et';

  @override
  String get auto_pip_on_home => 'Çıkışta Resim İçinde Resim';

  @override
  String get auto_pip_on_home_description =>
      'Uygulamadan çıkarken oynatıcıyı kayan pencereye küçültür';

  @override
  String get sleep_timer => 'Uyku zamanlayıcısı';

  @override
  String get sleep_timer_off => 'Kapalı';

  @override
  String get sleep_timer_minutes_suffix => 'dk';

  @override
  String get sleep_timer_hours_suffix => 'sa';

  @override
  String get refresh_contents => 'İçerikleri Yenile';

  @override
  String get subtitle_settings => 'Altyazı Ayarları';

  @override
  String get subtitle_settings_description => 'Altyazı görünümünü özelleştirin';

  @override
  String get sample_text => 'Örnek altyazı metni\nBu şekilde görünecek';

  @override
  String get font_settings => 'Yazı Tipi Ayarları';

  @override
  String get font_size => 'Yazı Tipi Boyutu';

  @override
  String get font_height => 'Satır Yüksekliği';

  @override
  String get letter_spacing => 'Harf Aralığı';

  @override
  String get word_spacing => 'Kelime Aralığı';

  @override
  String get padding => 'İç Boşluk';

  @override
  String get color_settings => 'Renk Ayarları';

  @override
  String get text_color => 'Metin Rengi';

  @override
  String get background_color => 'Arka Plan Rengi';

  @override
  String get style_settings => 'Stil Ayarları';

  @override
  String get font_weight => 'Yazı Tipi Kalınlığı';

  @override
  String get thin => 'İnce';

  @override
  String get normal => 'Normal';

  @override
  String get medium => 'Orta';

  @override
  String get bold => 'Kalın';

  @override
  String get extreme_bold => 'Çok Kalın';

  @override
  String get text_align => 'Metin Hizalama';

  @override
  String get left => 'Sol';

  @override
  String get center => 'Orta';

  @override
  String get right => 'Sağ';

  @override
  String get justify => 'Yasla';

  @override
  String get pick_color => 'Renk Seç';

  @override
  String get my_playlists => 'Playlistlerim';

  @override
  String get create_new_playlist => 'Yeni Playlist Oluştur';

  @override
  String get loading_playlists => 'Playlistler Yükleniyor...';

  @override
  String get playlist_list => 'Playlist Listesi';

  @override
  String get playlist_information => 'Playlist Bilgileri';

  @override
  String get playlist_name => 'Playlist Adı';

  @override
  String get playlist_name_placeholder => 'Playlist için bir isim girin';

  @override
  String get playlist_name_required => 'Playlist adi gerekli';

  @override
  String get playlist_name_min_2 => 'Playlist adı en az 2 karakter olmalı';

  @override
  String playlist_deleted(Object name) {
    return '$name silindi';
  }

  @override
  String get playlist_delete_confirmation_title => 'Playlist\'i Sil';

  @override
  String playlist_delete_confirmation_message(Object name) {
    return '\'$name\' playlist\'ini silmek istediğinizden emin misiniz?\nBu işlem geri alınamaz.';
  }

  @override
  String get empty_playlist_title => 'Henüz Playlist Yok';

  @override
  String get empty_playlist_message =>
      'İlk playlist\'inizi oluşturarak başlayın.\nXtream Code veya M3U formatında\nplaylist ekleyebilirsiniz.';

  @override
  String get empty_playlist_button => 'İlk Playlist\'imi Oluştur';

  @override
  String get favorites => 'Favoriler';

  @override
  String get see_all_favorites => 'Tümünü Gör';

  @override
  String get added_to_favorites => 'Favorilere eklendi';

  @override
  String get removed_from_favorites => 'Favorilerden kaldırıldı';

  @override
  String get action_save_to_list => 'Listem';

  @override
  String get action_saved => 'Kaydedildi';

  @override
  String get remove_from_favorites => 'Favorilerden Kaldır';

  @override
  String get select_playlist_type => 'Playlist Türü Seçin';

  @override
  String get select_playlist_message =>
      'Oluşturmak istediğiniz playlist türünü seçin';

  @override
  String get xtream_code_title =>
      'API URL, Kullanıcı Adı ve Şifre ile bağlanın';

  @override
  String get xtream_code_description =>
      'IPTV sağlayıcınızdan aldığınız bilgilerle kolayca bağlanın';

  @override
  String get select_playlist_type_footer =>
      'Playlist bilgileriniz güvenli bir şekilde cihazınızda saklanır.';

  @override
  String get api_url => 'API URL';

  @override
  String get api_url_required => 'API URL gerekli';

  @override
  String get username => 'Kullanıcı Adı';

  @override
  String get username_placeholder => 'Kullanıcı adınızı girin';

  @override
  String get username_required => 'Kullanıcı Adı gerekli';

  @override
  String get username_min_3 => 'Kullanıcı adı en az 3 karakter olmalı';

  @override
  String get password => 'Parola';

  @override
  String get password_placeholder => 'Parolanızı girin';

  @override
  String get password_required => 'Parola gerekli';

  @override
  String get password_min_3 => 'Parola en az 3 karakter olmalı';

  @override
  String get server_url => 'Sunucu URL';

  @override
  String get submitting => 'Kaydediliyor...';

  @override
  String get submit_create_playlist => 'Playlist\'i Kaydet';

  @override
  String get subscription_details => 'Abonelik Detayları';

  @override
  String subscription_remaining_day(Object days) {
    return 'Abonelik: $days';
  }

  @override
  String get remaining_day_title => 'Kalan Süre';

  @override
  String remaining_day(Object days) {
    return '$days Gün';
  }

  @override
  String get connected => 'Bağlı';

  @override
  String get no_connection => 'Bağlantı yok';

  @override
  String get expired => 'Süresi dolmuş';

  @override
  String get active_connection => 'Aktif Bağlantı';

  @override
  String get maximum_connection => 'Maksimum Bağlantı';

  @override
  String get server_information => 'Sunucu Bilgileri';

  @override
  String get timezone => 'Saat Dilimi';

  @override
  String get server_message => 'Sunucu Mesajı';

  @override
  String get all_datas_are_stored_in_device =>
      'Tüm bilgiler güvenli bir şekilde cihazınızda saklanır';

  @override
  String get url_format_validate_message =>
      'URL formatı http://sunucu:port şeklinde olmalıdır';

  @override
  String get url_format_validate_error =>
      'Geçerli bir URL giriniz (http:// veya https:// ile başlamalı)';

  @override
  String get playlist_name_already_exists =>
      'Bu isimde bir playlist zaten mevcut';

  @override
  String get invalid_credentials =>
      'IPTV sağlayıcınızdan cevap alınamadı, bilgilerinizi kontrol edin';

  @override
  String get error_occurred => 'Hata oluştu';

  @override
  String get playback_failed => 'Bu içerik oynatılamadı';

  @override
  String get connecting => 'Bağlantı kuruluyor';

  @override
  String get preparing_categories => 'Kategoriler hazırlanıyor';

  @override
  String preparing_categories_exception(Object error) {
    return 'Kategoriler yüklenemedi: $error';
  }

  @override
  String get preparing_live_streams => 'Canlı kanallar yükleniyor';

  @override
  String get preparing_live_streams_exception_1 => 'Canlı kanallar alınamadı';

  @override
  String preparing_live_streams_exception_2(Object error) {
    return 'Canlı kanallar yüklenirken hata: $error';
  }

  @override
  String get preparing_movies => 'Film kütüphanesi açılıyor';

  @override
  String get preparing_movies_exception_1 => 'Filmler alınamadı';

  @override
  String preparing_movies_exception_2(Object error) {
    return 'Filmler yüklenirken hata: $error';
  }

  @override
  String get preparing_series => 'Dizi arşivi hazırlanıyor';

  @override
  String get preparing_series_exception_1 => 'Diziler alınamadı';

  @override
  String preparing_series_exception_2(Object error) {
    return 'Diziler yüklenirken hata: $error';
  }

  @override
  String get preparing_user_info_exception_1 => 'Kullanıcı bilgileri alınamadı';

  @override
  String preparing_user_info_exception_2(Object error) {
    return 'Kullanıcı bilgileri yüklenirken hata: $error';
  }

  @override
  String get m3u_playlist_title => 'M3U dosyası veya URL ile playlist ekle';

  @override
  String get m3u_playlist_description =>
      'Geleneksel M3U format dosyalarını destekler';

  @override
  String get m3u_playlist => 'M3U Playlist';

  @override
  String get m3u_playlist_load_description =>
      'M3U playlist dosyası veya URL\'si ile IPTV kanallarını yükleyin';

  @override
  String get playlist_name_hint => 'Playlist adını girin';

  @override
  String get playlist_name_min_length =>
      'Playlist adı en az 2 karakter olmalıdır';

  @override
  String get source_type => 'Kaynak Türü';

  @override
  String get url => 'URL';

  @override
  String get file => 'Dosya';

  @override
  String get m3u_url => 'M3U URL';

  @override
  String get m3u_url_hint => 'http://example.com/playlist.m3u';

  @override
  String get m3u_url_required => 'M3U URL gereklidir';

  @override
  String get url_format_error => 'Geçerli bir URL formatı girin';

  @override
  String get url_scheme_error => 'URL http:// veya https:// ile başlamalıdır';

  @override
  String get m3u_file => 'M3U Dosyası';

  @override
  String get file_selected => 'Dosya seçildi';

  @override
  String get select_m3u_file => 'M3U dosyası seçin (.m3u, .m3u8)';

  @override
  String get please_select_m3u_file => 'Lütfen bir M3U dosyası seçin';

  @override
  String get file_selection_error => 'Dosya seçilirken hata oluştu';

  @override
  String get processing => 'İşlem yapılıyor...';

  @override
  String get create_playlist => 'Playlist Oluştur';

  @override
  String get error_occurred_title => 'Hata Oluştu';

  @override
  String get m3u_info_message =>
      'Tüm veriler cihazınızda güvenli şekilde saklanır.\nDesteklenen formatlar: .m3u, .m3u8\nURL formatı: http:// veya https:// ile başlamalıdır';

  @override
  String get m3u_parse_error => 'M3U ayrıştırma hatası';

  @override
  String get loading_m3u => 'M3U Yükleniyor';

  @override
  String get preparing_m3u_exception_no_source => 'M3U kaynağı bulunamadı';

  @override
  String get preparing_m3u_exception_empty => 'M3U dosyası boş';

  @override
  String preparing_m3u_exception_parse(Object error) {
    return 'M3U ayrıştırma hatası: $error';
  }

  @override
  String get not_categorized => 'Kategorilendirilmemiş';

  @override
  String get loading_lists => 'Listeler Yükleniyor...';

  @override
  String get all => 'Tümü';

  @override
  String iptv_channels_count(Object count) {
    return 'IPTV Kanalları ($count)';
  }

  @override
  String get unknown_channel => 'Bilinmeyen Kanal';

  @override
  String get live_content => 'CANLI';

  @override
  String get movie_content => 'FİLM';

  @override
  String get series_content => 'DİZİ';

  @override
  String get media_content => 'MEDYA';

  @override
  String get m3u_error => 'M3U Hatası';

  @override
  String get episode_short => 'Bölüm';

  @override
  String season_number(Object number) {
    return '$number. Sezon';
  }

  @override
  String get image_loading => 'Görsel yükleniyor...';

  @override
  String get image_not_found => 'Görsel Bulunamadı';

  @override
  String get select_all => 'Tümünü Seç';

  @override
  String get deselect_all => 'Tümünün Seçimini Kaldır';

  @override
  String get hide_category => 'Kategorileri Gizle';

  @override
  String get rating => 'Puan';

  @override
  String get remove_from_history => 'Geçmişten Kaldır';

  @override
  String get remove_from_history_confirmation =>
      'Bu öğeyi izleme geçmişinden kaldırmak istediğinizden emin misiniz?';

  @override
  String get remove => 'Kaldır';

  @override
  String get clear_old_records => 'Eski Kayıtları Temizle';

  @override
  String get clear_old_records_confirmation =>
      '30 günden eski izleme kayıtlarını silmek istediğinizden emin misiniz?';

  @override
  String get clear_old => 'Temizle';

  @override
  String get clear_all_history => 'Tümünü Temizle';

  @override
  String get clear_all_history_confirmation =>
      'Tüm izleme geçmişini silmek istediğinizden emin misiniz?';

  @override
  String get resume_failed => 'Bu içerik artık bu oynatma listesinde yok';

  @override
  String get search_in_your_library => 'Kitaplığınızda';

  @override
  String get search_discover_tmdb => 'TMDb\'de keşfet';

  @override
  String get search_not_in_lists => 'Listelerinizde yok';

  @override
  String get search_global_disabled =>
      'Listelerinizin ötesindeki başlıkları keşfetmek için TMDb anahtarınızı ekleyin.';

  @override
  String get search_enable_global => 'Genel aramayı etkinleştir';

  @override
  String get search_key_rejected =>
      'TMDb anahtarınız reddedildi. Ayarlar\'dan kontrol edin.';

  @override
  String get search_tmdb_rate_limited =>
      'Çok fazla arama. Birazdan tekrar deneyin.';

  @override
  String get search_tmdb_error => 'TMDb\'ye ulaşılamadı.';

  @override
  String get search_add_to_wishlist => 'İstek listesine ekle';

  @override
  String get search_play_from => 'Şuradan oynat';

  @override
  String get search_not_available_body =>
      'Listelerinizde yok. Kaydedin, eklendiğinde kontrol edelim.';

  @override
  String get search_keep_typing_global =>
      'TMDb\'de aramak için yazmaya devam edin';

  @override
  String get search_saved => 'Kaydedildi';

  @override
  String get search_saved_confirm => 'İstek listenize eklendi';

  @override
  String get search_removed_confirm => 'İstek listenizden kaldırıldı';

  @override
  String get search_in_wishlist_body =>
      'İstek listenizde. İzlemeye hazır olduğunda sizi bilgilendireceğiz.';

  @override
  String get key_space => 'Boşluk';

  @override
  String get key_backspace => 'Geri sil';

  @override
  String get home_empty_title => 'Bu listede henüz film veya dizi yok.';

  @override
  String get home_empty_hint =>
      'Kanalları izlemek için menüdeki “Canlı” bölümünü kullan veya içerik ara.';

  @override
  String get loading => 'Yükleniyor...';

  @override
  String get greeting_morning => 'Günaydın';

  @override
  String get greeting_afternoon => 'İyi günler';

  @override
  String get greeting_evening => 'İyi akşamlar';

  @override
  String get featured_today => 'BUGÜN ÖNE ÇIKAN';

  @override
  String get search_catalog_hint => 'Tüm kataloğunda ara';

  @override
  String get search_placeholder => 'Film, dizi, kanal ara…';

  @override
  String get search_recent => 'Son aramalar';

  @override
  String get search_recent_remove => 'Kaldır';

  @override
  String get no_channels => 'Kanal yok';

  @override
  String get no_results_filter => 'Bu filtre için sonuç yok';

  @override
  String get preferred_audio => 'Tercih edilen ses';

  @override
  String get preferred_subtitles => 'Tercih edilen altyazı';

  @override
  String get decoder_applies_next_video =>
      'Bir sonraki videoyu açtığında uygulanır';

  @override
  String no_results_for(String query) {
    return '\"$query\" için sonuç yok';
  }

  @override
  String saved_titles_count(int count) {
    return '$count kayıtlı içerik';
  }

  @override
  String get history_cleared => 'İzleme geçmişi temizlendi';

  @override
  String get history_clear_failed => 'İzleme geçmişi temizlenemedi';

  @override
  String get appearance => 'Görünüm';

  @override
  String get theme => 'Tema';

  @override
  String get standard => 'Varsayılan';

  @override
  String get light => 'Açık';

  @override
  String get dark => 'Koyu';

  @override
  String get trailer => 'Fragman';

  @override
  String get new_ep => 'Yeni';

  @override
  String get continue_watching => 'Devam Et';

  @override
  String get start_watching => 'İzlemeye Başla';

  @override
  String continue_watching_label(String season, String episode) {
    return 'Devam Et: $season. Sezon $episode. Bölüm';
  }

  @override
  String get player_settings => 'Oynatıcı Ayarları';

  @override
  String get brightness_gesture => 'Parlaklık Hareketi';

  @override
  String get brightness_gesture_description =>
      'Sol tarafta dikey kaydırarak parlaklığı kontrol et';

  @override
  String get volume_gesture => 'Ses Hareketi';

  @override
  String get volume_gesture_description =>
      'Sağ tarafta dikey kaydırarak sesi kontrol et';

  @override
  String get seek_gesture => 'İleri/Sar Hareketi';

  @override
  String get seek_gesture_description => 'Yatay kaydırarak ileri/sar';

  @override
  String get speed_up_on_long_press => 'Uzun Basışta Hızlandır';

  @override
  String get speed_up_on_long_press_description =>
      'Uzun basıldığında oynatmayı hızlandır';

  @override
  String get seek_on_double_tap => 'Çift Dokunuşta İleri/Sar';

  @override
  String get seek_on_double_tap_description => 'Çift dokunarak ileri/geri sar';

  @override
  String get copied_to_clipboard => 'Panoya kopyalandı';

  @override
  String get about => 'Hakkında';

  @override
  String get app_version => 'Uygulama Sürümü';

  @override
  String get support_on_github => 'GitHub\'da Destekle';

  @override
  String get support_on_github_description =>
      'Projeye GitHub üzerinden katkıda bulunun';

  @override
  String get last_channel => 'Son kanal';

  @override
  String get select_channel => 'Kanal Seç';

  @override
  String get episodes => 'Bölümler';

  @override
  String get next_episode => 'Sonraki bölüm';

  @override
  String get categories => 'Kategoriler';

  @override
  String get seasons => 'Sezonlar';

  @override
  String season_number_format(int number) {
    return 'Sezon $number';
  }

  @override
  String episode_count_format(int count) {
    return '$count bölüm';
  }

  @override
  String channel_count_format(int count) {
    return '$count kanal';
  }

  @override
  String get video_info => 'Video Bilgileri';

  @override
  String get video_info_not_found => 'Video bilgisi bulunamadı';

  @override
  String get name => 'İsim';

  @override
  String get content_type => 'İçerik Tipi';

  @override
  String get plot => 'Konu';

  @override
  String get duration_unknown => 'Bilinmiyor';

  @override
  String get url_copied_to_clipboard => 'URL panoya kopyalandı';

  @override
  String get stream_id => 'Stream ID';

  @override
  String get epg_channel_id => 'EPG Kanal ID';

  @override
  String get category => 'Kategori';

  @override
  String get add_to_favorites => 'Favorilere Ekle';

  @override
  String get no_tracks_available => 'Parça bulunamadı';

  @override
  String get live_stream_content_type => 'Canlı Yayın';

  @override
  String get movie_content_type => 'Film';

  @override
  String get series_content_type => 'Dizi';

  @override
  String get last_update => 'Son Güncelleme';

  @override
  String get minutes => 'dk';

  @override
  String get duration_label => 'Süre';

  @override
  String get tmdb_global_search => 'TMDb Genel Arama';

  @override
  String get tmdb_credential_configured =>
      'TMDb kimlik bilgileri güvenli şekilde saklandı';

  @override
  String get tmdb_credential_missing =>
      'Genel aramayı etkinleştirmek için TMDb API anahtarınızı veya okuma erişim tokenınızı ekleyin';

  @override
  String get tmdb_credential_label => 'TMDb API tokenı';

  @override
  String get tmdb_credential_field_label =>
      'API anahtarı veya okuma erişim tokenı';

  @override
  String get tmdb_credential_save => 'Kimlik bilgisini kaydet';

  @override
  String get tmdb_credential_saved => 'TMDb kimlik bilgisi kaydedildi';

  @override
  String get tmdb_search_hint => 'TMDb\'de film ve dizi ara';

  @override
  String get tmdb_search_button => 'Ara';

  @override
  String get tmdb_search_description =>
      'En az 3 karakter yazıp Ara\'ya basın. Sonuçlar API kullanımını azaltmak için 24 saat önbelleğe alınır.';

  @override
  String get tmdb_exact_match => 'Tam eşleşme';

  @override
  String get tmdb_not_found_in_playlists => 'Oynatma listelerinizde bulunamadı';

  @override
  String tmdb_available_in(Object count) {
    return '$count oynatma listesi öğesinde mevcut';
  }

  @override
  String get tmdb_wishlist => 'İstek listesi';

  @override
  String get save => 'Kaydet';

  @override
  String get export_playlists_and_settings =>
      'Oynatma listelerini ve ayarları dışa aktar';

  @override
  String get export_subtitle =>
      'Tüm oynatma listelerini, kimlik bilgilerini ve uygulama ayarlarını kaydet';

  @override
  String get import_playlists_and_settings =>
      'Oynatma listelerini ve ayarları içe aktar';

  @override
  String get import_subtitle =>
      'Oynatma listelerini geri yükle ve eşleşen ayarların üzerine yaz';

  @override
  String get backup_section => 'Yedekleme';

  @override
  String get tmdb_credential_section => 'TMDb API tokenı';

  @override
  String get export_success => 'Yedek başarıyla dışa aktarıldı';

  @override
  String get export_cancelled => 'Yedek dışa aktarımı iptal edildi';

  @override
  String get export_failed => 'Yedek dışa aktarımı başarısız oldu';

  @override
  String import_success(Object count) {
    return 'Yedek içe aktarıldı: $count oynatma listesi geri yüklendi';
  }

  @override
  String get import_cancelled => 'Yedek içe aktarımı iptal edildi';

  @override
  String get import_failed => 'Yedek içe aktarımı başarısız oldu';

  @override
  String import_summary(int created, int updated, int skipped) {
    return 'İçe aktarıldı: $created yeni, $updated güncellendi, $skipped atlandı';
  }

  @override
  String get backup_passphrase_title => 'Bu yedeği koru';

  @override
  String get backup_passphrase_subtitle =>
      'Yedeği şifrelemek için bir parola seçin. Şifrelenmemiş bir JSON dışa aktarımı için boş bırakın (kimlik bilgileri okunabilir olacaktır).';

  @override
  String get backup_passphrase_field => 'Parola';

  @override
  String get backup_passphrase_confirm => 'Parolayı onayla';

  @override
  String get backup_passphrase_mismatch => 'Parolalar eşleşmiyor';

  @override
  String get backup_passphrase_required =>
      'Bu yedek şifrelenmiş. Oluştururken kullanılan parolayı girin.';

  @override
  String get backup_passphrase_invalid => 'Yanlış parola veya bozuk yedek';

  @override
  String get backup_invalid_format => 'Geçersiz yedek dosyası';

  @override
  String backup_schema_unsupported(String version) {
    return 'Desteklenmeyen yedek sürümü: $version';
  }

  @override
  String get backup_plain_warning =>
      'Şifrelenmemiş bir dışa aktarım URL\'leri, kullanıcı adlarını ve şifreleri dosyada okunabilir bırakır.';

  @override
  String get backup_strategy_title =>
      'İçe aktarma, aynı kimliğe sahip oynatma listelerini değiştirecek.';

  @override
  String get backup_strategy_overwrite => 'Mevcut olanların üzerine yaz';

  @override
  String get backup_strategy_keep_local => 'Yerel sürümleri koru';

  @override
  String get backup_encrypt => 'Şifrele';

  @override
  String get backup_skip_encryption => 'Şifrelemeyi atla';

  @override
  String get search_no_results => 'Sonuç bulunamadı';

  @override
  String get search_in_your_lists => 'Listelerinizde';

  @override
  String get search_from_your_iptv => 'IPTV\'nizden';

  @override
  String get search_tmdb_section => 'TMDb';

  @override
  String get search_watch_action => 'İzle';

  @override
  String playlist_load_failed(String error) {
    return 'Oynatma listeleri yüklenemedi: $error';
  }

  @override
  String playlist_save_failed(String error) {
    return 'Oynatma listesi kaydedilemedi: $error';
  }

  @override
  String playlist_update_failed(String error) {
    return 'Oynatma listesi güncellenemedi: $error';
  }

  @override
  String playlist_delete_failed(String error) {
    return 'Oynatma listesi silinemedi: $error';
  }

  @override
  String m3u_file_read_failed(String error) {
    return 'M3U dosyası okunamadı: $error';
  }

  @override
  String get m3u_url_invalid_scheme =>
      'URL http:// veya https:// ile başlamalıdır';

  @override
  String m3u_url_http_status(String status) {
    return 'M3U URL\'si HTTP $status döndürdü';
  }

  @override
  String get m3u_url_response_too_large =>
      'M3U oynatma listesi 50 MB\'tan büyük';

  @override
  String m3u_url_fetch_failed(String error) {
    return 'M3U URL\'si indirilemedi: $error';
  }

  @override
  String get search_filter_all => 'Tümü';

  @override
  String get search_filter_movies => 'Filmler';

  @override
  String get search_filter_tv => 'TV';

  @override
  String get search_filter_wishlist => 'İstek listesi';

  @override
  String get search_filter_people => 'Oyuncular';

  @override
  String get search_person_hint =>
      'Filmografisini görmek için bir oyuncu arayın';

  @override
  String get search_person_no_results => 'Bu oyuncu için sonuç yok';

  @override
  String get search_back_to_actors => 'Oyunculara dön';

  @override
  String get search_filter_studios => 'Stüdyolar';

  @override
  String get search_studio_hint => 'Yapımlarını görmek için bir stüdyo arayın';

  @override
  String get search_studio_no_results => 'Bu stüdyo için sonuç yok';

  @override
  String get search_back_to_studios => 'Stüdyolara dön';

  @override
  String get search_filter_genre => 'Türler';

  @override
  String get search_genre_hint => 'Başlıklarınızı görmek için bir tür seçin';

  @override
  String get search_genre_no_results => 'Bu türde hiç başlığınız yok';

  @override
  String get search_back_to_genres => 'Türlere dön';

  @override
  String get search_voice => 'Sesli arama';

  @override
  String get search_clear_history => 'Geçmişi temizle';

  @override
  String get search_clear_history_confirm => 'Tüm son aramalar kaldırılsın mı?';

  @override
  String get search_remove_from_wishlist => 'İstek listesinden kaldır';

  @override
  String get search_wishlist_empty =>
      'İstek listeniz boş. Buraya kaydetmek için herhangi bir TMDb sonucundaki yer iminize dokunun.';

  @override
  String get search_detail_overview => 'Özet';

  @override
  String get search_detail_genres => 'Türler';

  @override
  String search_detail_runtime(int minutes) {
    return '$minutes dk';
  }

  @override
  String search_detail_open_in_playlist(String playlist) {
    return '$playlist içinde aç';
  }

  @override
  String get search_detail_not_in_playlists => 'Hiçbir oynatma listenizde yok';

  @override
  String get stream_info => 'Yayın bilgisi';

  @override
  String get resolution => 'Çözünürlük';

  @override
  String get frames_per_second => 'Saniye başına kare';

  @override
  String get video_codec => 'Video codec';

  @override
  String get audio_codec => 'Ses codec';

  @override
  String get audio_channels => 'Ses kanalları';

  @override
  String get bitrate => 'Bit hızı';

  @override
  String get sort_recently_added => 'Son eklenenler';

  @override
  String get view_all_movies => 'Tüm filmler';

  @override
  String get view_all_series => 'Tüm diziler';

  @override
  String get view_all_live => 'Tüm kanallar';

  @override
  String get import_from_url => 'URL\'den içe aktar';

  @override
  String get import_url_subtitle =>
      'Yedek dosyasını HTTP üzerinden indir — dosya seçici olmayan TV kutuları için faydalı';

  @override
  String get import_url_hint => 'https://ornek.com/yedek.aipbak';

  @override
  String get import_url_invalid => 'Geçersiz URL';

  @override
  String get import_url_failed => 'Yedek dosyası indirilemedi';

  @override
  String get import_from_device => 'Cihazda ara';

  @override
  String get import_from_device_subtitle =>
      'Uygulama içi dosya gezgini — sistem seçicisi olmayan TV kutularında çalışır';

  @override
  String get file_browser_root_picker => 'Başlangıç klasörünü değiştir';

  @override
  String get file_browser_parent_directory => 'Üst klasör';

  @override
  String get file_browser_permission_denied =>
      'Depolama izni reddedildi. Dosyalara göz atmak için sistem ayarlarından izin verin.';

  @override
  String get file_browser_unreadable => 'Bu klasör okunamıyor.';

  @override
  String get file_browser_no_roots =>
      'Bu cihazda erişilebilir depolama bulunamadı.';

  @override
  String get file_browser_empty => 'Bu klasörde uyumlu dosya yok.';

  @override
  String get exit_confirm_title => 'Uygulamadan çıkılsın mı?';

  @override
  String get exit_confirm_message => 'Rensi IPTV\'den çıkmak üzeresiniz.';

  @override
  String get exit_confirm_action => 'Çık';

  @override
  String get nav_home => 'Ana Sayfa';

  @override
  String get nav_browse => 'Keşfet';

  @override
  String get nav_live => 'Canlı';

  @override
  String get nav_my_list => 'Listem';

  @override
  String get onboarding_requirements_hint =>
      'IPTV sağlayıcınızın URL\'sine veya giriş bilgilerine ihtiyacınız olacak';

  @override
  String get nav_settings => 'Ayarlar';

  @override
  String get empty_list_title => 'Listeniz boş';

  @override
  String get empty_list_body => 'Listenize başlık ekleyin, burada bulun.';

  @override
  String get action_browse_catalogue => 'Kataloğa göz at';

  @override
  String get video_decoding_label => 'Video kod çözme';

  @override
  String get video_decoding_description =>
      'Otomatik neredeyse tüm cihazlarda çalışır. Yalnızca bir kanal açılmıyorsa değiştirin.';

  @override
  String get video_decoding_auto => 'Otomatik';

  @override
  String get video_decoding_hw => 'Doğrudan donanım';

  @override
  String get video_decoding_software => 'Yazılım';

  @override
  String get downloads_title => 'İndirilenler';

  @override
  String get downloads_empty => 'Henüz indirme yok';

  @override
  String get downloads_storage_used => 'Kullanılan depolama';

  @override
  String get download_status_queued => 'Sırada';

  @override
  String get download_status_downloading => 'İndiriliyor';

  @override
  String get download_status_paused => 'Duraklatıldı';

  @override
  String get download_status_complete => 'Tamamlandı';

  @override
  String get download_status_failed => 'Başarısız';

  @override
  String get download_pause => 'Duraklat';

  @override
  String get download_resume => 'Sürdür';

  @override
  String get download_cancel => 'İptal';

  @override
  String get download_delete => 'Sil';

  @override
  String get download_send_to_tv => 'TV\'ye gönder';

  @override
  String get download_for_offline => 'Çevrimdışı için indir';

  @override
  String get download_available_offline => 'Çevrimdışı kullanılabilir';

  @override
  String get import_file => 'Import file';

  @override
  String get importing => 'Importing…';

  @override
  String get download_failed_retry =>
      'İndirme başarısız — yeniden denemek için dokunun';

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
  String get tv_ready_subtitle => 'Telefonunuzdan içerik almaya hazır';

  @override
  String get tv_playback_settings => 'Oynatma ayarları';

  @override
  String get tv_replay_failed => 'Bu içerik oynatmak için alınamadı.';

  @override
  String get cast_need_wifi =>
      'Yayınlamak için TV\'nizle aynı Wi‑Fi ağına bağlanın.';

  @override
  String get download_err_http => 'HTTP hatası';

  @override
  String get download_err_start_failed => 'İndirme başlatılamadı';

  @override
  String get download_err_file_missing => 'İndirilen dosya artık mevcut değil';

  @override
  String get download_err_canceled => 'İndirme iptal edildi veya bulunamadı';

  @override
  String get download_err_server_page =>
      'Sunucu bir hata sayfası döndürdü (oturum süresi doldu veya geçersiz id)';

  @override
  String get download_err_generic => 'İndirme başarısız oldu';

  @override
  String get download_retry => 'Yeniden dene';

  @override
  String get tv_cast_replay_hint =>
      'Telefonunuzdan yayınlanarak izlendi. Burada oynatmak için telefonunuzdan tekrar gönderin.';

  @override
  String tv_status_discoverable(String deviceName) {
    return '$deviceName olarak görünür';
  }

  @override
  String get tv_status_error => 'Bu ağda bulunamıyor';

  @override
  String get tv_empty_step_wifi => 'TV\'nizle aynı Wi-Fi';

  @override
  String get tv_empty_step_phone => 'Telefonunuzda Rensi\'yi açın';

  @override
  String get tv_empty_step_cast => 'Yayınla\'ya dokunun ve bu TV\'yi seçin';

  @override
  String get tv_history_hint => 'Kaldığınız yerden devam edin';

  @override
  String get tv_preparing_series => 'Hazırlanıyor…';

  @override
  String get developer => 'Geliştirici';

  @override
  String get dev_account => 'Hesap';

  @override
  String get dev_server => 'Sunucu';

  @override
  String get dev_application => 'Uygulama';

  @override
  String get dev_catalogue => 'Katalog';

  @override
  String get dev_playlist => 'Oynatma listesi';

  @override
  String get dev_expires => 'Son kullanma tarihi';

  @override
  String get dev_trial => 'Deneme hesabı';

  @override
  String get dev_active_connections => 'Aktif bağlantılar';

  @override
  String get dev_max_connections => 'Maksimum bağlantı';

  @override
  String get dev_created => 'Oluşturulma tarihi';

  @override
  String get dev_output_formats => 'İzin verilen biçimler';

  @override
  String get dev_server_url => 'Sunucu URL\'si';

  @override
  String get dev_port => 'Port';

  @override
  String get dev_https_port => 'HTTPS portu';

  @override
  String get dev_protocol => 'Protokol';

  @override
  String get dev_rtmp_port => 'RTMP portu';

  @override
  String get dev_server_time => 'Sunucu saati';

  @override
  String get dev_build_number => 'Yapı numarası';

  @override
  String get dev_schema_version => 'Veritabanı şeması';

  @override
  String get dev_last_sync => 'Son senkronizasyon';

  @override
  String get dev_never => 'Hiçbir zaman';

  @override
  String get dev_source_url => 'Kaynak URL';

  @override
  String get dev_series => 'Diziler';

  @override
  String get dev_items => 'Öğeler';

  @override
  String get dev_yes => 'Evet';

  @override
  String get dev_no => 'Hayır';

  @override
  String get dev_no_data => 'Veri yok';

  @override
  String get dev_status => 'Durum';

  @override
  String get tv_home_section => 'Google TV ana ekranı';

  @override
  String get tv_home_section_subtitle =>
      'Rensi\'nin TV ana ekranında ne yayınlayacağını seçin';

  @override
  String get tv_home_movies => 'Film satırı';

  @override
  String get tv_home_series => 'Dizi satırı';

  @override
  String get tv_home_live => 'Canlı TV satırı';

  @override
  String get tv_home_watch_next => 'İzlemeye devam et';

  @override
  String get tv_home_watch_next_subtitle =>
      'Yarım bıraktıklarınız TV\'nin «İzlemeye devam et» satırında görünür';

  @override
  String get tv_home_row_movies => 'Rensi · Filmler';

  @override
  String get tv_home_row_series => 'Rensi · Diziler';

  @override
  String get tv_home_row_live => 'Rensi · Canlı TV';

  @override
  String tv_home_published(int count) {
    return 'Yayınlandı: $count kart';
  }

  @override
  String get tv_home_not_published => 'Yayınlanmadı';

  @override
  String tv_home_published_hidden(int count) {
    return '$count kart · henüz ana ekranda değil';
  }

  @override
  String get tv_home_add_row => 'Bu satırı ana ekranda göster';

  @override
  String get tv_home_add_row_subtitle => 'TV\'niz onaylamanızı isteyecek';

  @override
  String get tv_home_single_row_subtitle =>
      'Rensi kartları tek bir satırda görünür; neleri içereceğini seçin';

  @override
  String get tv_home_include_movies => 'Filmleri dahil et';

  @override
  String get tv_home_include_series => 'Dizileri dahil et';

  @override
  String get tv_home_include_live => 'Canlı TV\'yi dahil et';

  @override
  String tv_home_in_row(int count) {
    return 'Rensi satırında $count kart';
  }

  @override
  String tv_home_sent_unknown(int count) {
    return '$count kart gönderildi · bu ana ekran gösterip göstermediğini bildirmiyor';
  }

  @override
  String get tv_home_watch_next_google =>
      'Rensi yarım bıraktıklarınızı gönderir, ancak gösterip göstermemeye Google TV karar verir ve Google\'ın onaylamadığı uygulamaları atlayabilir';

  @override
  String get tv_home_diagnostics => 'Ana ekran tanılaması';

  @override
  String get tv_home_diagnostics_subtitle =>
      'TV\'ye ne gönderildiği ve neyi kabul ettiği';
}
