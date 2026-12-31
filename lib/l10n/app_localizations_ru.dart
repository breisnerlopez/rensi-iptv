// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get accent_color => 'Акцентный цвет';

  @override
  String get search_trending => 'В тренде';

  @override
  String get dvr_record => 'Запись';

  @override
  String get dvr_stop => 'Остановить запись';

  @override
  String get dvr_recording => 'Идёт запись…';

  @override
  String get dvr_saved => 'Запись сохранена';

  @override
  String get dvr_failed => 'Не удалось записать этот поток';

  @override
  String get dvr_experimental => 'DVR (экспериментально)';

  @override
  String get dvr_experimental_hint =>
      'Запись прямого эфира во время просмотра. Надёжность зависит от провайдера.';

  @override
  String get epg_catchup_play => 'Смотреть с начала';

  @override
  String get epg_catchup_unavailable => 'Архив недоступен для этой передачи';

  @override
  String get epg_section => 'Телегид (EPG)';

  @override
  String get epg_xmltv_url => 'URL гида XMLTV';

  @override
  String get epg_xmltv_hint =>
      'Необязательно. Полный телегид (XMLTV) для линии сейчас/далее.';

  @override
  String get epg_refresh => 'Сохранить и обновить';

  @override
  String epg_refreshed(Object count) {
    return 'Гид обновлён ($count программ)';
  }

  @override
  String get epg_refresh_failed => 'Не удалось загрузить гид';

  @override
  String get epg_guide => 'Гид';

  @override
  String get set_reminder => 'Напомнить';

  @override
  String get reminder_set => 'Напоминание включено';

  @override
  String get reminder_removed => 'Напоминание удалено';

  @override
  String get confirm => 'Подтвердить';

  @override
  String get parental_control => 'Родительский контроль';

  @override
  String get parental_enter_pin => 'Введите PIN';

  @override
  String get parental_wrong_pin => 'Неверный PIN';

  @override
  String get parental_set_pin => 'Задать PIN';

  @override
  String get parental_remove_pin => 'Удалить PIN';

  @override
  String get parental_lock_category => 'Заблокировать (родит.)';

  @override
  String get parental_pin_hint => '4-значный PIN';

  @override
  String get parental_locked_note =>
      'Заблокированные категории запрашивают PIN при открытии. Задайте PIN для включения.';

  @override
  String get amoled_dark => 'AMOLED (чистый чёрный)';

  @override
  String get open_external_player => 'Открыть во внешнем плеере';

  @override
  String get external_player_failed => 'Внешний плеер не найден';

  @override
  String get reorder => 'Изменить порядок';

  @override
  String get reorder_done => 'Готово';

  @override
  String get screen_fit => 'Формат экрана';

  @override
  String get fit_contain => 'Вписать';

  @override
  String get fit_cover => 'Масштаб';

  @override
  String get fit_fill => 'Растянуть';

  @override
  String get tmdb_onboarding_title => 'Лучшие обложки';

  @override
  String get tmdb_onboarding_body =>
      'Rensi использует TMDb для показа постеров и фонов вашего каталога. Добавьте свой бесплатный API-ключ TMDb для наилучшего результата или пропустите — его можно добавить позже в настройках.';

  @override
  String get tmdb_onboarding_skip => 'Пропустить';

  @override
  String get cast_audio => 'Аудио';

  @override
  String get cast_subtitles => 'Субтитры';

  @override
  String get cast_subtitles_off => 'Выкл.';

  @override
  String get paste => 'Вставить';

  @override
  String get show_password => 'Показать пароль';

  @override
  String get hide_password => 'Скрыть пароль';

  @override
  String get prebuffer_too_slow =>
      'Соединение слишком медленное для этого качества';

  @override
  String get prebuffer_preparing => 'Подготовка…';

  @override
  String get prebuffer_ready => 'Готово к плавному воспроизведению';

  @override
  String get prebuffer_slow => 'Медленное соединение';

  @override
  String get prebuffer_stalled => 'Нет данных — проверьте соединение';

  @override
  String get prebuffer_play_now => 'Смотреть сейчас';

  @override
  String get cast_gate_prompt => 'Отправить на телевизор?';

  @override
  String get cast_gate_play_now => 'Смотреть здесь';

  @override
  String get cast_to_tv => 'Транслировать на ТВ';

  @override
  String get cast_sent_to_tv => 'Отправлено на ТВ';

  @override
  String get cast_send_failed => 'Не удалось отправить на ТВ';

  @override
  String get cast_searching => 'Поиск телевизоров в вашей сети…';

  @override
  String get cast_no_devices =>
      'Телевизоры не найдены. Убедитесь, что приложение открыто на телевизоре и оба устройства подключены к одной сети Wi-Fi.';

  @override
  String get cast_choose_device => 'Выберите телевизор';

  @override
  String get cast_connecting => 'Подключение…';

  @override
  String get cast_enter_pin => 'Введите код, показанный на телевизоре';

  @override
  String get cast_pair => 'Связать';

  @override
  String get cast_pairing => 'Сопряжение…';

  @override
  String get cast_wrong_pin => 'Неверный код. Попробуйте снова.';

  @override
  String get cast_playing_on => 'Воспроизводится на';

  @override
  String get cast_remote_hint => 'Ваш телефон — это пульт';

  @override
  String get cast_stop => 'Остановить трансляцию';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get cast_active => 'Casting to TV';

  @override
  String get cast_error => 'Не удалось подключиться к телевизору';

  @override
  String get cast_retry => 'Повторить';

  @override
  String cast_tv_volume(int value) {
    return 'Громкость ТВ  $value%';
  }

  @override
  String get tv_standalone_section => 'ТВ / Трансляция';

  @override
  String get tv_standalone_master_title =>
      'Продолжать просмотр на ТВ без телефона';

  @override
  String get tv_standalone_master_subtitle =>
      'Позволяет доверенному ТВ хранить учётные данные провайдера в зашифрованном виде, чтобы продолжать воспроизведение после закрытия приложения. По умолчанию выключено.';

  @override
  String get pause_cast_on_call_title => 'Приостанавливать ТВ во время звонка';

  @override
  String get pause_cast_on_call_subtitle =>
      'Во время трансляции входящий звонок приостанавливает воспроизведение на ТВ и возобновляет его после завершения звонка.';

  @override
  String tv_standalone_consent_title(String device) {
    return 'Сохранить сеанс на $device?';
  }

  @override
  String tv_standalone_consent_body(String provider) {
    return 'Ваши учётные данные $provider будут сохранены на ТВ В ЗАШИФРОВАННОМ виде, чтобы вы могли продолжить просмотр без телефона. Риск: на ТВ с root-доступом или скомпрометированном их можно извлечь; сопряжение по PIN не защищает от злоумышленника, перехватившего сопряжение (известная уязвимость).';
  }

  @override
  String get tv_standalone_consent_accept => 'Включить';

  @override
  String get tv_standalone_consent_decline => 'Не сейчас';

  @override
  String get tv_standalone_revoke_empty =>
      'Ни на одном ТВ нет сохранённых учётных данных.';

  @override
  String get tv_standalone_revoke_action => 'Забыть учётные данные на этом ТВ';

  @override
  String get slogan => 'IPTV-плеер';

  @override
  String get search => 'Поиск';

  @override
  String get search_live_stream => 'Поиск прямого эфира';

  @override
  String get search_movie => 'Поиск фильма';

  @override
  String get search_series => 'Поиск сериала';

  @override
  String get not_found_in_category => 'Контент в данной категории не найден';

  @override
  String get live_stream_not_found => 'Прямой эфир не найден';

  @override
  String get movie_not_found => 'Фильм не найден';

  @override
  String get see_all => 'Показать все';

  @override
  String get popular_section_title => 'Популярное';

  @override
  String get popular_window_month => 'За месяц';

  @override
  String get popular_window_year => 'За год';

  @override
  String get popular_window_all_time => 'За всё время';

  @override
  String get preview => 'Предпросмотр';

  @override
  String get info => 'Информация';

  @override
  String get close => 'Закрыть';

  @override
  String get reset => 'Сбросить';

  @override
  String get delete => 'Удалить';

  @override
  String get cancel => 'Отмена';

  @override
  String get refresh => 'Обновить';

  @override
  String get back => 'Назад';

  @override
  String get clear => 'Очистить';

  @override
  String get clear_all => 'Очистить всё';

  @override
  String get day => 'День';

  @override
  String get clear_all_confirmation_message =>
      'Вы уверены, что хотите удалить всю историю?';

  @override
  String get try_again => 'Попробовать снова';

  @override
  String get player_exit_press_back_again =>
      'Нажмите «Назад» ещё раз, чтобы выйти';

  @override
  String get history => 'История';

  @override
  String get history_empty_message =>
      'Просмотренные видео будут отображаться здесь';

  @override
  String get live => 'Прямой эфир';

  @override
  String get live_streams => 'Прямые трансляции';

  @override
  String get on_live => 'В эфире';

  @override
  String get other_channels => 'Другие каналы';

  @override
  String get movies => 'Фильмы';

  @override
  String get movie => 'Фильм';

  @override
  String get series_singular => 'Сериал';

  @override
  String get series_plural => 'Сериалы';

  @override
  String get category_id => 'ID категории';

  @override
  String get channel_information => 'Информация о канале';

  @override
  String get channel_id => 'ID канала';

  @override
  String get series_id => 'ID сериала';

  @override
  String get quality => 'Качество';

  @override
  String get stream_type => 'Тип потока';

  @override
  String get format => 'Формат';

  @override
  String get season => 'Сезоны';

  @override
  String episode_count(Object count) {
    return '$count эпизодов';
  }

  @override
  String duration(Object duration) {
    return 'Продолжительность: $duration';
  }

  @override
  String get episode_duration => 'Длительность эпизода';

  @override
  String episode_duration_minutes(String minutes) {
    return '$minutes мин';
  }

  @override
  String get creation_date => 'Дата добавления';

  @override
  String get release_date => 'Дата выхода';

  @override
  String get genre => 'Жанр';

  @override
  String get cast => 'В ролях';

  @override
  String get director => 'Режиссер';

  @override
  String get description => 'Описание';

  @override
  String get video_track => 'Видеодорожка';

  @override
  String get audio_track => 'Аудиодорожка';

  @override
  String get speed => 'Скорость';

  @override
  String get load => 'Загрузить';

  @override
  String get external_subtitle => 'Внешние субтитры';

  @override
  String get external_subtitle_url => 'Внешние субтитры (URL)';

  @override
  String get subtitle_track => 'Дорожка субтитров';

  @override
  String get settings => 'Настройки';

  @override
  String get hold_ok_for_options => 'Удерживайте OK для аудио и субтитров';

  @override
  String get general_settings => 'Общие настройки';

  @override
  String get app_language => 'Язык приложения';

  @override
  String get continue_on_background => 'Воспроизведение в фоне';

  @override
  String get continue_on_background_description =>
      'Продолжать воспроизведение, когда приложение свёрнуто';

  @override
  String get auto_pip_on_home => 'Картинка в картинке при выходе';

  @override
  String get auto_pip_on_home_description =>
      'Сжимает плеер в плавающее окно при выходе из приложения';

  @override
  String get sleep_timer => 'Таймер сна';

  @override
  String get sleep_timer_off => 'Выкл';

  @override
  String get sleep_timer_minutes_suffix => 'мин';

  @override
  String get sleep_timer_hours_suffix => 'ч';

  @override
  String get refresh_contents => 'Обновить контент';

  @override
  String get subtitle_settings => 'Настройки субтитров';

  @override
  String get subtitle_settings_description => 'Настроить внешний вид субтитров';

  @override
  String get sample_text => 'Пример текста субтитров\nТак это будет выглядеть';

  @override
  String get font_settings => 'Настройки шрифта';

  @override
  String get font_size => 'Размер шрифта';

  @override
  String get font_height => 'Высота строки';

  @override
  String get letter_spacing => 'Интервал между буквами';

  @override
  String get word_spacing => 'Интервал между словами';

  @override
  String get padding => 'Отступы';

  @override
  String get color_settings => 'Настройки цвета';

  @override
  String get text_color => 'Цвет текста';

  @override
  String get background_color => 'Цвет фона';

  @override
  String get style_settings => 'Настройки стиля';

  @override
  String get font_weight => 'Толщина шрифта';

  @override
  String get thin => 'Тонкий';

  @override
  String get normal => 'Обычный';

  @override
  String get medium => 'Средний';

  @override
  String get bold => 'Жирный';

  @override
  String get extreme_bold => 'Очень жирный';

  @override
  String get text_align => 'Выравнивание текста';

  @override
  String get left => 'По левому краю';

  @override
  String get center => 'По центру';

  @override
  String get right => 'По правому краю';

  @override
  String get justify => 'По ширине';

  @override
  String get pick_color => 'Выбрать цвет';

  @override
  String get my_playlists => 'Мои плейлисты';

  @override
  String get create_new_playlist => 'Создать новый плейлист';

  @override
  String get loading_playlists => 'Загрузка плейлистов...';

  @override
  String get playlist_list => 'Список плейлистов';

  @override
  String get playlist_information => 'Информация о плейлисте';

  @override
  String get playlist_name => 'Название плейлиста';

  @override
  String get playlist_name_placeholder => 'Введите название плейлиста';

  @override
  String get playlist_name_required => 'Название плейлиста обязательно';

  @override
  String get playlist_name_min_2 =>
      'Название должно содержать минимум 2 символа';

  @override
  String playlist_deleted(Object name) {
    return '$name удалён';
  }

  @override
  String get playlist_delete_confirmation_title => 'Удалить плейлист';

  @override
  String playlist_delete_confirmation_message(Object name) {
    return 'Вы уверены, что хотите удалить плейлист \'$name\'?\nЭто действие нельзя отменить.';
  }

  @override
  String get empty_playlist_title => 'Пока нет плейлистов';

  @override
  String get empty_playlist_message =>
      'Начните с создания вашего первого плейлиста.\nВы можете добавить плейлисты в формате Xtream Code или M3U.';

  @override
  String get empty_playlist_button => 'Создать первый плейлист';

  @override
  String get favorites => 'Избранное';

  @override
  String get see_all_favorites => 'Посмотреть Все';

  @override
  String get added_to_favorites => 'Добавлено в избранное';

  @override
  String get removed_from_favorites => 'Удалено из избранного';

  @override
  String get action_save_to_list => 'Мой список';

  @override
  String get action_saved => 'Сохранено';

  @override
  String get remove_from_favorites => 'Удалить из Избранного';

  @override
  String get select_playlist_type => 'Выберите тип плейлиста';

  @override
  String get select_playlist_message =>
      'Выберите тип плейлиста, который хотите создать';

  @override
  String get xtream_code_title => 'Подключение через API URL, логин и пароль';

  @override
  String get xtream_code_description =>
      'Легко подключайтесь с помощью данных от вашего IPTV-провайдера';

  @override
  String get select_playlist_type_footer =>
      'Информация о ваших плейлистах надёжно хранится на устройстве.';

  @override
  String get api_url => 'API URL';

  @override
  String get api_url_required => 'API URL обязателен';

  @override
  String get username => 'Имя пользователя';

  @override
  String get username_placeholder => 'Введите имя пользователя';

  @override
  String get username_required => 'Имя пользователя обязательно';

  @override
  String get username_min_3 =>
      'Имя пользователя должно содержать минимум 3 символа';

  @override
  String get password => 'Пароль';

  @override
  String get password_placeholder => 'Введите пароль';

  @override
  String get password_required => 'Пароль обязателен';

  @override
  String get password_min_3 => 'Пароль должен содержать минимум 3 символа';

  @override
  String get server_url => 'URL сервера';

  @override
  String get submitting => 'Сохранение...';

  @override
  String get submit_create_playlist => 'Сохранить плейлист';

  @override
  String get subscription_details => 'Детали подписки';

  @override
  String subscription_remaining_day(Object days) {
    return 'Подписка: $days';
  }

  @override
  String get remaining_day_title => 'Оставшееся время';

  @override
  String remaining_day(Object days) {
    return '$days дней';
  }

  @override
  String get connected => 'Подключён';

  @override
  String get no_connection => 'Нет соединения';

  @override
  String get expired => 'Истёк';

  @override
  String get active_connection => 'Активное соединение';

  @override
  String get maximum_connection => 'Максимальное соединение';

  @override
  String get server_information => 'Информация о сервере';

  @override
  String get timezone => 'Часовой пояс';

  @override
  String get server_message => 'Сообщение сервера';

  @override
  String get all_datas_are_stored_in_device =>
      'Все данные надёжно хранятся на вашем устройстве';

  @override
  String get url_format_validate_message =>
      'Формат URL должен быть как http://сервер:порт';

  @override
  String get url_format_validate_error =>
      'Введите корректный URL (должен начинаться с http:// или https://)';

  @override
  String get playlist_name_already_exists =>
      'Плейлист с таким названием уже существует';

  @override
  String get invalid_credentials =>
      'Не удалось получить ответ от вашего IPTV-провайдера, проверьте данные';

  @override
  String get error_occurred => 'Произошла ошибка';

  @override
  String get playback_failed => 'Не удалось воспроизвести контент';

  @override
  String get connecting => 'Подключение';

  @override
  String get preparing_categories => 'Подготовка категорий';

  @override
  String preparing_categories_exception(Object error) {
    return 'Не удалось загрузить категории: $error';
  }

  @override
  String get preparing_live_streams => 'Загрузка прямых каналов';

  @override
  String get preparing_live_streams_exception_1 =>
      'Не удалось получить прямые каналы';

  @override
  String preparing_live_streams_exception_2(Object error) {
    return 'Ошибка загрузки прямых каналов: $error';
  }

  @override
  String get preparing_movies => 'Открытие библиотеки фильмов';

  @override
  String get preparing_movies_exception_1 => 'Не удалось получить фильмы';

  @override
  String preparing_movies_exception_2(Object error) {
    return 'Ошибка загрузки фильмов: $error';
  }

  @override
  String get preparing_series => 'Подготовка библиотеки сериалов';

  @override
  String get preparing_series_exception_1 => 'Не удалось получить сериалы';

  @override
  String preparing_series_exception_2(Object error) {
    return 'Ошибка загрузки сериалов: $error';
  }

  @override
  String get preparing_user_info_exception_1 =>
      'Не удалось получить информацию о пользователе';

  @override
  String preparing_user_info_exception_2(Object error) {
    return 'Ошибка загрузки информации о пользователе: $error';
  }

  @override
  String get m3u_playlist_title => 'Добавить плейлист с файлом M3U или URL';

  @override
  String get m3u_playlist_description =>
      'Поддерживает файлы традиционного формата M3U';

  @override
  String get m3u_playlist => 'Плейлист M3U';

  @override
  String get m3u_playlist_load_description =>
      'Загрузить IPTV каналы с файлом плейлиста M3U или URL';

  @override
  String get playlist_name_hint => 'Введите название плейлиста';

  @override
  String get playlist_name_min_length =>
      'Название плейлиста должно содержать не менее 2 символов';

  @override
  String get source_type => 'Тип источника';

  @override
  String get url => 'URL';

  @override
  String get file => 'Файл';

  @override
  String get m3u_url => 'URL M3U';

  @override
  String get m3u_url_hint => 'http://example.com/playlist.m3u';

  @override
  String get m3u_url_required => 'URL M3U обязателен';

  @override
  String get url_format_error => 'Введите правильный формат URL';

  @override
  String get url_scheme_error => 'URL должен начинаться с http:// или https://';

  @override
  String get m3u_file => 'Файл M3U';

  @override
  String get file_selected => 'Файл выбран';

  @override
  String get select_m3u_file => 'Выберите файл M3U (.m3u, .m3u8)';

  @override
  String get please_select_m3u_file => 'Пожалуйста, выберите файл M3U';

  @override
  String get file_selection_error => 'Ошибка при выборе файла';

  @override
  String get processing => 'Обработка...';

  @override
  String get create_playlist => 'Создать плейлист';

  @override
  String get error_occurred_title => 'Произошла ошибка';

  @override
  String get m3u_info_message =>
      'Все данные надежно хранятся на вашем устройстве.\nПоддерживаемые форматы: .m3u, .m3u8\nФормат URL: Должен начинаться с http:// или https://';

  @override
  String get m3u_parse_error => 'Ошибка парсинга M3U';

  @override
  String get loading_m3u => 'Загрузка M3U';

  @override
  String get preparing_m3u_exception_no_source => 'Источник M3U не найден';

  @override
  String get preparing_m3u_exception_empty => 'Файл M3U пуст';

  @override
  String preparing_m3u_exception_parse(Object error) {
    return 'Ошибка парсинга M3U: $error';
  }

  @override
  String get not_categorized => 'Без категории';

  @override
  String get loading_lists => 'Загрузка списков...';

  @override
  String get all => 'Все';

  @override
  String iptv_channels_count(Object count) {
    return 'IPTV каналы ($count)';
  }

  @override
  String get unknown_channel => 'Неизвестный канал';

  @override
  String get live_content => 'ПРЯМОЙ ЭФИР';

  @override
  String get movie_content => 'ФИЛЬМ';

  @override
  String get series_content => 'СЕРИАЛ';

  @override
  String get media_content => 'МЕДИА';

  @override
  String get m3u_error => 'Ошибка M3U';

  @override
  String get episode_short => 'Эп';

  @override
  String season_number(Object number) {
    return '$number сезон';
  }

  @override
  String get image_loading => 'Загрузка изображения...';

  @override
  String get image_not_found => 'Изображение не найдено';

  @override
  String get select_all => 'Выбрать всё';

  @override
  String get deselect_all => 'Отменить выбор всего';

  @override
  String get hide_category => 'Скрыть категории';

  @override
  String get rating => 'рейтинг';

  @override
  String get remove_from_history => 'Удалить из истории';

  @override
  String get remove_from_history_confirmation =>
      'Вы уверены, что хотите удалить этот элемент из истории просмотров?';

  @override
  String get remove => 'Удалить';

  @override
  String get clear_old_records => 'Очистить старые записи';

  @override
  String get clear_old_records_confirmation =>
      'Вы уверены, что хотите удалить записи просмотров старше 30 дней?';

  @override
  String get clear_old => 'Очистить старые';

  @override
  String get clear_all_history => 'Очистить всю историю';

  @override
  String get clear_all_history_confirmation =>
      'Вы уверены, что хотите удалить всю историю просмотров?';

  @override
  String get resume_failed =>
      'Этот материал больше недоступен в этом плейлисте';

  @override
  String get search_in_your_library => 'В вашей библиотеке';

  @override
  String get search_discover_tmdb => 'Найти на TMDb';

  @override
  String get search_not_in_lists => 'Нет в ваших списках';

  @override
  String get search_global_disabled =>
      'Добавьте ключ TMDb, чтобы находить фильмы за пределами ваших списков.';

  @override
  String get search_enable_global => 'Включить глобальный поиск';

  @override
  String get search_key_rejected =>
      'Ключ TMDb отклонён. Проверьте его в настройках.';

  @override
  String get search_tmdb_rate_limited =>
      'Слишком много запросов. Повторите через мгновение.';

  @override
  String get search_tmdb_error => 'Не удалось связаться с TMDb.';

  @override
  String get search_add_to_wishlist => 'Добавить в список желаний';

  @override
  String get search_play_from => 'Смотреть из';

  @override
  String get search_not_available_body =>
      'Нет в ваших списках. Сохраните — мы проверим, когда он появится.';

  @override
  String get search_keep_typing_global =>
      'Продолжайте вводить для поиска на TMDb';

  @override
  String get search_saved => 'Сохранено';

  @override
  String get search_saved_confirm => 'Добавлено в список желаний';

  @override
  String get search_removed_confirm => 'Удалено из списка желаний';

  @override
  String get search_in_wishlist_body =>
      'В вашем списке желаний. Мы сообщим, когда его можно будет посмотреть.';

  @override
  String get key_space => 'Пробел';

  @override
  String get key_backspace => 'Удалить';

  @override
  String get home_empty_title =>
      'В этом плейлисте пока нет фильмов и сериалов.';

  @override
  String get home_empty_hint =>
      'Откройте раздел «Эфир» в меню, чтобы смотреть каналы, или воспользуйтесь поиском.';

  @override
  String get loading => 'Загрузка...';

  @override
  String get greeting_morning => 'Доброе утро';

  @override
  String get greeting_afternoon => 'Добрый день';

  @override
  String get greeting_evening => 'Добрый вечер';

  @override
  String get featured_today => 'РЕКОМЕНДУЕМ СЕГОДНЯ';

  @override
  String get search_catalog_hint => 'Поиск по всему каталогу';

  @override
  String get search_placeholder => 'Поиск фильмов, сериалов, каналов…';

  @override
  String get search_recent => 'Недавние запросы';

  @override
  String get search_recent_remove => 'Удалить';

  @override
  String get no_channels => 'Нет каналов';

  @override
  String get no_results_filter => 'Нет результатов для этого фильтра';

  @override
  String get preferred_audio => 'Предпочитаемое аудио';

  @override
  String get preferred_subtitles => 'Предпочитаемые субтитры';

  @override
  String get decoder_applies_next_video =>
      'Применится при открытии следующего видео';

  @override
  String no_results_for(String query) {
    return 'Нет результатов по запросу \"$query\"';
  }

  @override
  String saved_titles_count(int count) {
    return 'Сохранено: $count';
  }

  @override
  String get history_cleared => 'История просмотров очищена';

  @override
  String get history_clear_failed => 'Не удалось очистить историю просмотров';

  @override
  String get appearance => 'Внешний вид';

  @override
  String get theme => 'Тема';

  @override
  String get standard => 'По умолчанию';

  @override
  String get light => 'Светлый';

  @override
  String get dark => 'Темный';

  @override
  String get trailer => 'трейлер';

  @override
  String get new_ep => 'новый';

  @override
  String get continue_watching => 'Продолжить просмотр';

  @override
  String get start_watching => 'Начать просмотр';

  @override
  String continue_watching_label(String season, String episode) {
    return 'Продолжить: Сезон $season Серия $episode';
  }

  @override
  String get player_settings => 'Настройки плеера';

  @override
  String get brightness_gesture => 'Жест яркости';

  @override
  String get brightness_gesture_description =>
      'Управление яркостью вертикальным свайпом слева';

  @override
  String get volume_gesture => 'Жест громкости';

  @override
  String get volume_gesture_description =>
      'Управление громкостью вертикальным свайпом справа';

  @override
  String get seek_gesture => 'Жест поиска';

  @override
  String get seek_gesture_description => 'Поиск горизонтальным свайпом';

  @override
  String get speed_up_on_long_press => 'Ускорение при долгом нажатии';

  @override
  String get speed_up_on_long_press_description =>
      'Ускорение воспроизведения при долгом нажатии';

  @override
  String get seek_on_double_tap => 'Поиск при двойном нажатии';

  @override
  String get seek_on_double_tap_description =>
      'Поиск вперед/назад двойным нажатием';

  @override
  String get copied_to_clipboard => 'Скопировано в буфер обмена';

  @override
  String get about => 'О приложении';

  @override
  String get app_version => 'Версия приложения';

  @override
  String get support_on_github => 'Поддержать на GitHub';

  @override
  String get support_on_github_description => 'Внести вклад в проект на GitHub';

  @override
  String get last_channel => 'Последний канал';

  @override
  String get select_channel => 'Выбрать Канал';

  @override
  String get episodes => 'Эпизоды';

  @override
  String get next_episode => 'Следующий эпизод';

  @override
  String get categories => 'Категории';

  @override
  String get seasons => 'Сезоны';

  @override
  String season_number_format(int number) {
    return 'Сезон $number';
  }

  @override
  String episode_count_format(int count) {
    return '$count эпизодов';
  }

  @override
  String channel_count_format(int count) {
    return '$count каналов';
  }

  @override
  String get video_info => 'Информация о Видео';

  @override
  String get video_info_not_found => 'Информация о видео не найдена';

  @override
  String get name => 'Название';

  @override
  String get content_type => 'Тип Контента';

  @override
  String get plot => 'Сюжет';

  @override
  String get duration_unknown => 'Неизвестно';

  @override
  String get url_copied_to_clipboard => 'URL скопирован в буфер обмена';

  @override
  String get stream_id => 'ID Потока';

  @override
  String get epg_channel_id => 'ID Канала EPG';

  @override
  String get category => 'Категория';

  @override
  String get add_to_favorites => 'Добавить в Избранное';

  @override
  String get no_tracks_available => 'Дорожки недоступны';

  @override
  String get live_stream_content_type => 'Прямой Эфир';

  @override
  String get movie_content_type => 'Фильм';

  @override
  String get series_content_type => 'Сериал';

  @override
  String get last_update => 'Последнее Обновление';

  @override
  String get minutes => 'мин';

  @override
  String get duration_label => 'Продолжительность';

  @override
  String get tmdb_global_search => 'Глобальный поиск TMDb';

  @override
  String get tmdb_credential_configured =>
      'Учётные данные TMDb сохранены безопасно';

  @override
  String get tmdb_credential_missing =>
      'Добавьте свой API-ключ TMDb или токен доступа на чтение, чтобы включить глобальный поиск';

  @override
  String get tmdb_credential_label => 'API-токен TMDb';

  @override
  String get tmdb_credential_field_label =>
      'API-ключ или токен доступа на чтение';

  @override
  String get tmdb_credential_save => 'Сохранить учётные данные';

  @override
  String get tmdb_credential_saved => 'Учётные данные TMDb сохранены';

  @override
  String get tmdb_search_hint => 'Поиск фильмов и сериалов на TMDb';

  @override
  String get tmdb_search_button => 'Поиск';

  @override
  String get tmdb_search_description =>
      'Введите не менее 3 символов и нажмите Поиск. Результаты кэшируются на 24 часа для уменьшения использования API.';

  @override
  String get tmdb_exact_match => 'Точное совпадение';

  @override
  String get tmdb_not_found_in_playlists => 'Не найдено в ваших плейлистах';

  @override
  String tmdb_available_in(Object count) {
    return 'Доступно в $count элемент(ах) плейлиста';
  }

  @override
  String get tmdb_wishlist => 'Список желаний';

  @override
  String get save => 'Сохранить';

  @override
  String get export_playlists_and_settings => 'Экспорт плейлистов и настроек';

  @override
  String get export_subtitle =>
      'Сохранить все плейлисты, учётные данные и настройки приложения';

  @override
  String get import_playlists_and_settings => 'Импорт плейлистов и настроек';

  @override
  String get import_subtitle =>
      'Восстановить плейлисты и перезаписать совпадающие настройки';

  @override
  String get backup_section => 'Резервная копия';

  @override
  String get tmdb_credential_section => 'API-токен TMDb';

  @override
  String get export_success => 'Резервная копия успешно экспортирована';

  @override
  String get export_cancelled => 'Экспорт резервной копии отменён';

  @override
  String get export_failed => 'Не удалось экспортировать резервную копию';

  @override
  String import_success(Object count) {
    return 'Резервная копия импортирована: восстановлено плейлистов — $count';
  }

  @override
  String get import_cancelled => 'Импорт резервной копии отменён';

  @override
  String get import_failed => 'Не удалось импортировать резервную копию';

  @override
  String import_summary(int created, int updated, int skipped) {
    return 'Импортировано: $created новых, $updated обновлено, $skipped пропущено';
  }

  @override
  String get backup_passphrase_title => 'Защитить эту резервную копию';

  @override
  String get backup_passphrase_subtitle =>
      'Выберите парольную фразу для шифрования резервной копии. Оставьте пустым для экспорта в простом JSON (учётные данные будут читаемыми).';

  @override
  String get backup_passphrase_field => 'Парольная фраза';

  @override
  String get backup_passphrase_confirm => 'Подтвердите парольную фразу';

  @override
  String get backup_passphrase_mismatch => 'Парольные фразы не совпадают';

  @override
  String get backup_passphrase_required =>
      'Эта резервная копия зашифрована. Введите парольную фразу, использованную при её создании.';

  @override
  String get backup_passphrase_invalid =>
      'Неверная парольная фраза или повреждённая резервная копия';

  @override
  String get backup_invalid_format => 'Недопустимый файл резервной копии';

  @override
  String backup_schema_unsupported(String version) {
    return 'Неподдерживаемая версия резервной копии: $version';
  }

  @override
  String get backup_plain_warning =>
      'Экспорт без шифрования оставляет URL, имена пользователей и пароли читаемыми в файле.';

  @override
  String get backup_strategy_title =>
      'Импорт заменит плейлисты с тем же идентификатором.';

  @override
  String get backup_strategy_overwrite => 'Перезаписать существующие';

  @override
  String get backup_strategy_keep_local => 'Сохранить локальные версии';

  @override
  String get backup_encrypt => 'Шифровать';

  @override
  String get backup_skip_encryption => 'Без шифрования';

  @override
  String get search_no_results => 'Результаты не найдены';

  @override
  String get search_in_your_lists => 'В ваших списках';

  @override
  String get search_from_your_iptv => 'Из вашего IPTV';

  @override
  String get search_tmdb_section => 'TMDb';

  @override
  String get search_watch_action => 'Смотреть';

  @override
  String playlist_load_failed(String error) {
    return 'Не удалось загрузить плейлисты: $error';
  }

  @override
  String playlist_save_failed(String error) {
    return 'Не удалось сохранить плейлист: $error';
  }

  @override
  String playlist_update_failed(String error) {
    return 'Не удалось обновить плейлист: $error';
  }

  @override
  String playlist_delete_failed(String error) {
    return 'Не удалось удалить плейлист: $error';
  }

  @override
  String m3u_file_read_failed(String error) {
    return 'Не удалось прочитать файл M3U: $error';
  }

  @override
  String get m3u_url_invalid_scheme =>
      'URL должен начинаться с http:// или https://';

  @override
  String m3u_url_http_status(String status) {
    return 'URL M3U вернул HTTP $status';
  }

  @override
  String get m3u_url_response_too_large => 'Плейлист M3U превышает 50 МБ';

  @override
  String m3u_url_fetch_failed(String error) {
    return 'Не удалось загрузить URL M3U: $error';
  }

  @override
  String get search_filter_all => 'Все';

  @override
  String get search_filter_movies => 'Фильмы';

  @override
  String get search_filter_tv => 'TV';

  @override
  String get search_filter_wishlist => 'Список желаний';

  @override
  String get search_filter_people => 'Актёры';

  @override
  String get search_person_hint =>
      'Найдите актёра, чтобы увидеть его фильмографию';

  @override
  String get search_person_no_results => 'Нет результатов для этого актёра';

  @override
  String get search_back_to_actors => 'Назад к актёрам';

  @override
  String get search_filter_studios => 'Студии';

  @override
  String get search_studio_hint => 'Найдите студию, чтобы увидеть её фильмы';

  @override
  String get search_studio_no_results => 'Нет результатов для этой студии';

  @override
  String get search_back_to_studios => 'Назад к студиям';

  @override
  String get search_filter_genre => 'Жанры';

  @override
  String get search_genre_hint => 'Выберите жанр, чтобы увидеть свои названия';

  @override
  String get search_genre_no_results => 'У вас нет названий в этом жанре';

  @override
  String get search_back_to_genres => 'Назад к жанрам';

  @override
  String get search_voice => 'Голосовой поиск';

  @override
  String get search_clear_history => 'Очистить историю';

  @override
  String get search_clear_history_confirm => 'Удалить все недавние запросы?';

  @override
  String get search_remove_from_wishlist => 'Убрать из списка желаний';

  @override
  String get search_wishlist_empty =>
      'Ваш список желаний пуст. Коснитесь закладки у любого результата TMDb, чтобы сохранить его здесь.';

  @override
  String get search_detail_overview => 'Описание';

  @override
  String get search_detail_genres => 'Жанры';

  @override
  String search_detail_runtime(int minutes) {
    return '$minutes мин';
  }

  @override
  String search_detail_open_in_playlist(String playlist) {
    return 'Открыть в $playlist';
  }

  @override
  String get search_detail_not_in_playlists =>
      'Нет ни в одном из ваших плейлистов';

  @override
  String get stream_info => 'О потоке';

  @override
  String get resolution => 'Разрешение';

  @override
  String get frames_per_second => 'Кадров в секунду';

  @override
  String get video_codec => 'Видеокодек';

  @override
  String get audio_codec => 'Аудиокодек';

  @override
  String get audio_channels => 'Аудиоканалы';

  @override
  String get bitrate => 'Битрейт';

  @override
  String get sort_recently_added => 'Недавно добавленные';

  @override
  String get view_all_movies => 'Все фильмы';

  @override
  String get view_all_series => 'Все сериалы';

  @override
  String get view_all_live => 'Все каналы';

  @override
  String get import_from_url => 'Импорт по URL';

  @override
  String get import_url_subtitle =>
      'Загрузить резервную копию по HTTP — полезно на ТВ-боксах без файлового менеджера';

  @override
  String get import_url_hint => 'https://example.com/backup.aipbak';

  @override
  String get import_url_invalid => 'Неверный URL';

  @override
  String get import_url_failed => 'Не удалось загрузить резервную копию';

  @override
  String get import_from_device => 'Обзор устройства';

  @override
  String get import_from_device_subtitle =>
      'Встроенный файловый менеджер — работает на ТВ-боксах без системного селектора';

  @override
  String get file_browser_root_picker => 'Изменить начальную папку';

  @override
  String get file_browser_parent_directory => 'Родительская папка';

  @override
  String get file_browser_permission_denied =>
      'Разрешение на доступ к хранилищу отклонено. Включите его в настройках системы для просмотра файлов.';

  @override
  String get file_browser_unreadable => 'Эту папку невозможно прочитать.';

  @override
  String get file_browser_no_roots =>
      'Доступное хранилище не найдено на этом устройстве.';

  @override
  String get file_browser_empty => 'В этой папке нет совместимых файлов.';

  @override
  String get exit_confirm_title => 'Выйти из приложения?';

  @override
  String get exit_confirm_message => 'Вы собираетесь выйти из Rensi IPTV.';

  @override
  String get exit_confirm_action => 'Выйти';

  @override
  String get nav_home => 'Главная';

  @override
  String get nav_browse => 'Обзор';

  @override
  String get nav_live => 'Эфир';

  @override
  String get nav_my_list => 'Мой список';

  @override
  String get onboarding_requirements_hint =>
      'Понадобится URL или данные для входа от вашего IPTV-провайдера';

  @override
  String get nav_settings => 'Настройки';

  @override
  String get empty_list_title => 'Ваш список пуст';

  @override
  String get empty_list_body =>
      'Добавьте названия в список — они появятся здесь.';

  @override
  String get action_browse_catalogue => 'Открыть каталог';

  @override
  String get video_decoding_label => 'Декодирование видео';

  @override
  String get video_decoding_description =>
      'Автоматически работает почти на всех устройствах. Меняйте только если канал не воспроизводится.';

  @override
  String get video_decoding_auto => 'Автоматически';

  @override
  String get video_decoding_hw => 'Прямое аппаратное';

  @override
  String get video_decoding_software => 'Программное';

  @override
  String get downloads_title => 'Загрузки';

  @override
  String get downloads_empty => 'Пока нет загрузок';

  @override
  String get downloads_storage_used => 'Использовано памяти';

  @override
  String get download_status_queued => 'В очереди';

  @override
  String get download_status_downloading => 'Загрузка';

  @override
  String get download_status_paused => 'Приостановлено';

  @override
  String get download_status_complete => 'Завершено';

  @override
  String get download_status_failed => 'Ошибка';

  @override
  String get download_pause => 'Пауза';

  @override
  String get download_resume => 'Возобновить';

  @override
  String get download_cancel => 'Отмена';

  @override
  String get download_delete => 'Удалить';

  @override
  String get download_send_to_tv => 'Отправить на TV';

  @override
  String get download_for_offline => 'Скачать для просмотра офлайн';

  @override
  String get download_available_offline => 'Доступно офлайн';

  @override
  String get import_file => 'Import file';

  @override
  String get importing => 'Importing…';

  @override
  String get download_failed_retry =>
      'Не удалось загрузить — нажмите, чтобы повторить';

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
  String get tv_ready_subtitle => 'Готово к приёму контента с телефона';

  @override
  String get tv_playback_settings => 'Настройки воспроизведения';

  @override
  String get tv_replay_failed =>
      'Не удалось получить этот контент для воспроизведения.';

  @override
  String get cast_need_wifi =>
      'Подключитесь к той же сети Wi‑Fi, что и телевизор, чтобы транслировать.';

  @override
  String get download_err_http => 'Ошибка HTTP';

  @override
  String get download_err_start_failed => 'Не удалось начать загрузку';

  @override
  String get download_err_file_missing => 'Загруженный файл больше недоступен';

  @override
  String get download_err_canceled => 'Загрузка отменена или не найдена';

  @override
  String get download_err_server_page =>
      'Сервер вернул страницу с ошибкой (сеанс истёк или неверный id)';

  @override
  String get download_err_generic => 'Загрузка не удалась';

  @override
  String get download_retry => 'Повторить';

  @override
  String get tv_cast_replay_hint =>
      'Просмотрено при трансляции с телефона. Отправьте снова с телефона, чтобы воспроизвести здесь.';

  @override
  String tv_status_discoverable(String deviceName) {
    return 'Видна как $deviceName';
  }

  @override
  String get tv_status_error => 'Не обнаружена в этой сети';

  @override
  String get tv_empty_step_wifi => 'Тот же Wi-Fi, что и у ТВ';

  @override
  String get tv_empty_step_phone => 'Откройте Rensi на телефоне';

  @override
  String get tv_empty_step_cast => 'Нажмите «Трансляция» и выберите этот ТВ';

  @override
  String get tv_history_hint => 'Продолжите с того места, где остановились';

  @override
  String get tv_preparing_series => 'Подготовка…';

  @override
  String get developer => 'Разработчик';

  @override
  String get dev_account => 'Аккаунт';

  @override
  String get dev_server => 'Сервер';

  @override
  String get dev_application => 'Приложение';

  @override
  String get dev_catalogue => 'Каталог';

  @override
  String get dev_playlist => 'Плейлист';

  @override
  String get dev_expires => 'Срок действия';

  @override
  String get dev_trial => 'Пробный аккаунт';

  @override
  String get dev_active_connections => 'Активные подключения';

  @override
  String get dev_max_connections => 'Максимум подключений';

  @override
  String get dev_created => 'Создан';

  @override
  String get dev_output_formats => 'Разрешённые форматы';

  @override
  String get dev_server_url => 'URL сервера';

  @override
  String get dev_port => 'Порт';

  @override
  String get dev_https_port => 'Порт HTTPS';

  @override
  String get dev_protocol => 'Протокол';

  @override
  String get dev_rtmp_port => 'Порт RTMP';

  @override
  String get dev_server_time => 'Время сервера';

  @override
  String get dev_build_number => 'Номер сборки';

  @override
  String get dev_schema_version => 'Схема базы данных';

  @override
  String get dev_last_sync => 'Последняя синхронизация';

  @override
  String get dev_never => 'Никогда';

  @override
  String get dev_source_url => 'URL источника';

  @override
  String get dev_series => 'Сериалы';

  @override
  String get dev_items => 'Элементы';

  @override
  String get dev_yes => 'Да';

  @override
  String get dev_no => 'Нет';

  @override
  String get dev_no_data => 'Нет доступных данных';

  @override
  String get dev_status => 'Статус';

  @override
  String get tv_home_section => 'Главный экран Google TV';

  @override
  String get tv_home_section_subtitle =>
      'Выберите, что Rensi публикует на главном экране телевизора';

  @override
  String get tv_home_movies => 'Ряд фильмов';

  @override
  String get tv_home_series => 'Ряд сериалов';

  @override
  String get tv_home_live => 'Ряд прямого эфира';

  @override
  String get tv_home_watch_next => 'Продолжить просмотр';

  @override
  String get tv_home_watch_next_subtitle =>
      'Недосмотренное появляется в ряду «Продолжить просмотр» на телевизоре';

  @override
  String get tv_home_row_movies => 'Rensi · Фильмы';

  @override
  String get tv_home_row_series => 'Rensi · Сериалы';

  @override
  String get tv_home_row_live => 'Rensi · Прямой эфир';

  @override
  String tv_home_published(int count) {
    return 'Опубликовано: $count карточек';
  }

  @override
  String get tv_home_not_published => 'Не опубликовано';

  @override
  String tv_home_published_hidden(int count) {
    return '$count карточек · пока нет на главном экране';
  }

  @override
  String get tv_home_add_row => 'Показать этот ряд на главном экране';

  @override
  String get tv_home_add_row_subtitle => 'Телевизор попросит подтверждение';

  @override
  String get tv_home_single_row_subtitle =>
      'Карточки Rensi отображаются в одном ряду; выберите, что в него входит';

  @override
  String get tv_home_include_movies => 'Включить фильмы';

  @override
  String get tv_home_include_series => 'Включить сериалы';

  @override
  String get tv_home_include_live => 'Включить прямой эфир';

  @override
  String tv_home_in_row(int count) {
    return 'Карточек в ряду Rensi: $count';
  }

  @override
  String tv_home_sent_unknown(int count) {
    return 'Отправлено карточек: $count · этот экран не сообщает, показывает ли их';
  }

  @override
  String get tv_home_watch_next_google =>
      'Rensi отправляет недосмотренное, но Google TV сам решает, показывать ли это, и может пропускать приложения, не одобренные Google';

  @override
  String get tv_home_diagnostics => 'Диагностика главного экрана';

  @override
  String get tv_home_diagnostics_subtitle =>
      'Что отправлено на ТВ и что он принял';
}
