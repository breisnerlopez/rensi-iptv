#!/usr/bin/env python3
"""Textos de la página del móvil (assets/companion/i18n/<idioma>.json).

Las frases que la página comparte con la app del móvil salen de los arb de la
app (`lib/l10n/src/companion_app/<idioma>.arb`, claves `mtv_*`): una sola
redacción para las dos caras. Las que son solo de la página están aquí abajo.

  python3 tool/companion_i18n.py           escribe los JSON
  python3 tool/companion_i18n.py --check   no escribe; sale con 1 si algún JSON
                                           no coincide (lo usa
                                           test/companion_page/idiomas.test.mjs)

Tras cambiar un texto `mtv_*` de la app o una frase de aquí: ejecutar sin
argumentos y subir los JSON.
"""
import json, os, sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANGS = ['es', 'en', 'fr', 'de', 'pt', 'ru', 'tr', 'ar', 'hi', 'zh']

COMUNES = {
    'tab_write': 'mtv_tab_write', 'tab_search': 'mtv_tab_search', 'tab_remote': 'mtv_tab_remote',
    'reconnecting': 'mtv_reconnecting', 'connected_to': 'mtv_connected_to', 'retry': 'mtv_retry',
    'cancel': 'mtv_cancel', 'close': 'mtv_close', 'no_tv_title': 'mtv_no_tv_title', 'no_tv': 'mtv_no_tv',
    'no_wifi_title': 'mtv_no_wifi_title', 'no_wifi': 'mtv_no_wifi', 'write_hint': 'mtv_write_hint',
    'write_field': 'mtv_write_field', 'write_field_plain': 'mtv_write_field_plain',
    'write_show': 'mtv_write_show', 'write_submit': 'mtv_write_submit', 'write_clear': 'mtv_write_clear',
    'write_submitted': 'mtv_write_submitted', 'write_no_field_title': 'mtv_write_no_field_title',
    'write_no_field': 'mtv_write_no_field', 'write_waiting': 'mtv_write_waiting', 'go_search': 'mtv_go_search',
    'search_hint': 'mtv_search_hint', 'search_clear': 'mtv_search_clear', 'searching': 'mtv_searching',
    'continue': 'mtv_continue', 'later': 'mtv_later', 'continue_empty': 'mtv_continue_empty',
    'later_empty': 'mtv_later_empty', 'results_none_title': 'mtv_results_none_title',
    'results_none': 'mtv_results_none', 'results_count': 'mtv_results_count', 'movies': 'mtv_movies',
    'shows': 'mtv_shows', 'channels': 'mtv_channels', 'more': 'mtv_more',
    'no_source_title': 'mtv_no_source_title', 'no_source': 'mtv_no_source',
    'load_failed_title': 'mtv_load_failed_title', 'kind_movie': 'mtv_kind_movie', 'kind_show': 'mtv_kind_show',
    'kind_channel': 'mtv_kind_channel', 'kind_episode': 'mtv_kind_episode', 'watch': 'mtv_watch',
    'resume_at': 'mtv_resume_at', 'restart': 'mtv_restart', 'opening': 'mtv_opening', 'opened': 'mtv_opened',
    'detail': 'mtv_detail', 'detail_opened': 'mtv_detail_opened', 'save': 'mtv_save', 'saved': 'mtv_saved',
    'unsave': 'mtv_unsave', 'unsaved': 'mtv_unsaved', 'episodes': 'mtv_episodes',
    'episodes_loading': 'mtv_episodes_loading', 'episodes_none': 'mtv_episodes_none',
    'season_n': 'mtv_season_n', 'episode_n': 'mtv_episode_n', 'episode_code': 'mtv_episode_code',
    'progress': 'mtv_progress', 'err_unreachable': 'mtv_err_unreachable', 
    'err_parental_detail': 'mtv_err_parental_detail', 'err_locked': 'mtv_err_locked',
    'err_not_found': 'mtv_err_not_found', 'err_other_source': 'mtv_err_other_source',
    'err_busy': 'mtv_err_busy', 'err_in_player': 'mtv_err_in_player',
    'err_back_in_player': 'mtv_err_back_in_player', 'err_nothing': 'mtv_err_nothing',
    'err_live': 'mtv_err_live', 'err_last': 'mtv_err_last', 'err_no_field': 'mtv_err_no_field',
    'err_rate': 'mtv_err_rate', 'err_off': 'mtv_err_off', 'err_outdated': 'mtv_err_outdated',
    'err_failed': 'mtv_err_failed', 'key_up': 'mtv_key_up', 'key_down': 'mtv_key_down',
    'key_left': 'mtv_key_left', 'key_right': 'mtv_key_right', 'key_ok': 'mtv_key_ok',
    'key_back': 'mtv_key_back', 'key_menu': 'mtv_key_menu', 'remote_help': 'mtv_remote_help',
    'now_playing': 'mtv_now_playing', 'now_private': 'mtv_now_private', 
    'play': 'mtv_play', 'pause': 'mtv_pause', 'back10': 'mtv_back10', 'forward10': 'mtv_forward10',
    'next': 'mtv_next', 'stop': 'mtv_stop', 'stop_title': 'mtv_stop_title', 'stopped': 'mtv_stopped',
    'position': 'mtv_position', 'position_value': 'mtv_position_value', 'buffering': 'mtv_buffering',
    'live': 'mtv_live', 'audio': 'mtv_audio', 'subtitles': 'mtv_subtitles', 'speed': 'mtv_speed',
    'subs_off': 'mtv_subs_off', 'speed_normal': 'mtv_speed_normal', 'track_n': 'mtv_track_n',
    'tracks_loading': 'mtv_tracks_loading', 'audio_none': 'mtv_audio_none', 'subs_none': 'mtv_subs_none',
     'code_label': 'mtv_pin_label', 'code_wrong': 'mtv_pin_wrong',
    'code_connect': 'mtv_pin_connect', 'off_title': 'mtv_off_title',
    'move': 'mtv_move', 'move_to': 'mtv_move_to', 'move_title': 'mtv_move_title', 'moving': 'mtv_moving',
    'moved': 'mtv_moved', 'move_none': 'mtv_move_none', 'move_cannot': 'mtv_move_cannot',
    'move_no_source': 'mtv_move_no_source', 'move_parental': 'mtv_move_parental',
    'move_unreachable': 'mtv_move_unreachable', 'move_failed': 'mtv_move_failed',
}

# Propias de la página. Orden de idiomas: LANGS.
P = {
 'pair_title': ['Conecta con tu TV', 'Connect to your TV', 'Connectez-vous à votre TV', 'Mit dem Fernseher verbinden', 'Ligue à sua TV', 'Подключитесь к телевизору', 'TV’nize bağlanın', 'اتصل بالتلفزيون', 'अपने टीवी से जुड़ें', '连接你的电视'],
 'pair_body': [
  'En la TV, abre Rensi y entra en Ajustes › Conectar el móvil. Escanea el código de la pantalla o escribe aquí sus 6 cifras.',
  'On the TV, open Rensi and go to Settings › Connect phone. Scan the code on the screen or type its 6 digits here.',
  'Sur la TV, ouvrez Rensi puis Réglages › Connecter le téléphone. Scannez le code à l’écran ou saisissez ici ses 6 chiffres.',
  'Öffne Rensi auf dem Fernseher und gehe zu Einstellungen › Handy verbinden. Scanne den Code auf dem Bildschirm oder gib hier seine 6 Ziffern ein.',
  'Na TV, abra o Rensi e entre em Definições › Ligar o telemóvel. Leia o código do ecrã ou escreva aqui os 6 dígitos.',
  'На телевизоре откройте Rensi и перейдите в Настройки › Подключить телефон. Отсканируйте код на экране или введите здесь его 6 цифр.',
  'TV’de Rensi’yi açın ve Ayarlar › Telefonu bağla bölümüne girin. Ekrandaki kodu tarayın veya 6 hanesini buraya yazın.',
  'على التلفزيون، افتح Rensi وادخل إلى الإعدادات › توصيل الهاتف. امسح الرمز الظاهر على الشاشة أو اكتب أرقامه الستة هنا.',
  'टीवी पर Rensi खोलें और सेटिंग › फ़ोन जोड़ें में जाएँ। स्क्रीन का कोड स्कैन करें या उसके 6 अंक यहाँ लिखें।',
  '在电视上打开 Rensi，进入“设置 › 连接手机”。扫描屏幕上的二维码，或在此输入 6 位数字。'],
 'code_help': [
  'El móvil tiene que estar en la misma wifi que la TV.',
  'Your phone must be on the same Wi-Fi as the TV.',
  'Le téléphone doit être sur le même Wi-Fi que la TV.',
  'Das Handy muss im selben WLAN wie der Fernseher sein.',
  'O telemóvel tem de estar na mesma Wi-Fi que a TV.',
  'Телефон должен быть в той же сети Wi-Fi, что и телевизор.',
  'Telefon, TV ile aynı Wi-Fi’de olmalı.',
  'يجب أن يكون الهاتف على شبكة Wi-Fi نفسها التي يتصل بها التلفزيون.',
  'फ़ोन उसी Wi-Fi पर होना चाहिए जिस पर टीवी है।',
  '手机必须和电视连接同一个 Wi-Fi。'],
 'code_short': [
  'Escribe las 6 cifras que enseña la TV.', 'Type the 6 digits shown on the TV.',
  'Saisissez les 6 chiffres affichés sur la TV.', 'Gib die 6 Ziffern ein, die der Fernseher zeigt.',
  'Escreva os 6 dígitos que a TV mostra.', 'Введите 6 цифр, показанных на телевизоре.',
  'TV’de görünen 6 haneyi yazın.', 'اكتب الأرقام الستة الظاهرة على التلفزيون.',
  'टीवी पर दिख रहे 6 अंक लिखें।', '请输入电视上显示的 6 位数字。'],
 'code_rate': [
  'Demasiados intentos. Espera un minuto y prueba otra vez.', 'Too many attempts. Wait a minute and try again.',
  'Trop de tentatives. Attendez une minute et réessayez.', 'Zu viele Versuche. Warte eine Minute und versuche es erneut.',
  'Demasiadas tentativas. Aguarde um minuto e tente de novo.', 'Слишком много попыток. Подождите минуту и попробуйте снова.',
  'Çok fazla deneme. Bir dakika bekleyip yeniden deneyin.', 'محاولات كثيرة جدًا. انتظر دقيقة ثم حاول مرة أخرى.',
  'बहुत ज़्यादा कोशिशें। एक मिनट रुककर फिर कोशिश करें।', '尝试次数过多。请等一分钟再试。'],
 'connecting': ['Conectando con la TV…', 'Connecting to the TV…', 'Connexion à la TV…', 'Verbindung zum Fernseher…', 'A ligar à TV…', 'Подключение к телевизору…', 'TV’ye bağlanılıyor…', 'جارٍ الاتصال بالتلفزيون…', 'टीवी से जुड़ रहा है…', '正在连接电视…'],
 'connected': ['Conectado a la TV', 'Connected to the TV', 'Connecté à la TV', 'Mit dem Fernseher verbunden', 'Ligado à TV', 'Подключено к телевизору', 'TV’ye bağlı', 'متصل بالتلفزيون', 'टीवी से जुड़ा है', '已连接电视'],
 'forgotten_title': ['Vuelve a escanear', 'Scan again', 'Scannez à nouveau', 'Erneut scannen', 'Leia o código de novo', 'Отсканируйте снова', 'Yeniden tarayın', 'امسح الرمز من جديد', 'फिर से स्कैन करें', '请重新扫描'],
 'forgotten_body': [
  'La TV ya no recuerda este móvil. Escanea el código de su pantalla o escribe aquí sus 6 cifras.',
  'The TV no longer remembers this phone. Scan the code on its screen or type its 6 digits here.',
  'La TV ne se souvient plus de ce téléphone. Scannez le code à l’écran ou saisissez ici ses 6 chiffres.',
  'Der Fernseher kennt dieses Handy nicht mehr. Scanne den Code auf dem Bildschirm oder gib hier seine 6 Ziffern ein.',
  'A TV já não se lembra deste telemóvel. Leia o código do ecrã ou escreva aqui os 6 dígitos.',
  'Телевизор больше не помнит этот телефон. Отсканируйте код на экране или введите здесь его 6 цифр.',
  'TV artık bu telefonu hatırlamıyor. Ekrandaki kodu tarayın veya 6 hanesini buraya yazın.',
  'لم يعد التلفزيون يتذكر هذا الهاتف. امسح الرمز الظاهر على شاشته أو اكتب أرقامه الستة هنا.',
  'टीवी को अब यह फ़ोन याद नहीं है। उसकी स्क्रीन का कोड स्कैन करें या उसके 6 अंक यहाँ लिखें।',
  '电视已不再记得这部手机。请扫描电视屏幕上的二维码，或在此输入 6 位数字。'],
 'expired_title': ['Este código caducó', 'This code has expired', 'Ce code a expiré', 'Dieser Code ist abgelaufen', 'Este código expirou', 'Срок действия кода истёк', 'Bu kodun süresi doldu', 'انتهت صلاحية هذا الرمز', 'यह कोड अब मान्य नहीं है', '此二维码已过期'],
 'expired_body': [
  'Escanea el de la pantalla o escribe aquí sus 6 cifras.',
  'Scan the one on the screen or type its 6 digits here.',
  'Scannez celui à l’écran ou saisissez ici ses 6 chiffres.',
  'Scanne den Code auf dem Bildschirm oder gib hier seine 6 Ziffern ein.',
  'Leia o que está no ecrã ou escreva aqui os 6 dígitos.',
  'Отсканируйте код на экране или введите здесь его 6 цифр.',
  'Ekrandakini tarayın veya 6 hanesini buraya yazın.',
  'امسح الرمز الظاهر على الشاشة أو اكتب أرقامه الستة هنا.',
  'स्क्रीन वाला कोड स्कैन करें या उसके 6 अंक यहाँ लिखें।',
  '请扫描屏幕上的二维码，或在此输入 6 位数字。'],
 'off_body': [
  'La TV tiene apagado «Conectar el móvil». Enciéndelo en la TV, en Ajustes › Conectar el móvil.',
  '“Connect phone” is turned off on the TV. Turn it on there, in Settings › Connect phone.',
  '« Connecter le téléphone » est désactivé sur la TV. Activez-le sur la TV, dans Réglages › Connecter le téléphone.',
  '„Handy verbinden“ ist am Fernseher ausgeschaltet. Schalte es dort unter Einstellungen › Handy verbinden ein.',
  'A TV tem «Ligar o telemóvel» desligado. Ligue-o na TV, em Definições › Ligar o telemóvel.',
  'На телевизоре выключена функция «Подключить телефон». Включите её на телевизоре: Настройки › Подключить телефон.',
  'TV’de “Telefonu bağla” kapalı. TV’de Ayarlar › Telefonu bağla bölümünden açın.',
  'خيار «توصيل الهاتف» متوقف على التلفزيون. شغّله من التلفزيون، في الإعدادات › توصيل الهاتف.',
  'टीवी पर “फ़ोन जोड़ें” बंद है। इसे टीवी पर सेटिंग › फ़ोन जोड़ें में चालू करें।',
  '电视上的“连接手机”已关闭。请在电视的“设置 › 连接手机”中打开。'],
 'locked_title': ['Desbloquea en la TV', 'Unlock on the TV', 'Déverrouillez sur la TV', 'Am Fernseher entsperren', 'Desbloqueie na TV', 'Разблокируйте на телевизоре', 'TV’de kilidi açın', 'افتح القفل على التلفزيون', 'टीवी पर अनलॉक करें', '请在电视上解锁'],
 'stale_title': ['Rensi se actualizó en la TV', 'Rensi was updated on the TV', 'Rensi a été mis à jour sur la TV', 'Rensi wurde am Fernseher aktualisiert', 'O Rensi foi atualizado na TV', 'Rensi на телевизоре обновился', 'TV’deki Rensi güncellendi', 'تم تحديث Rensi على التلفزيون', 'टीवी पर Rensi अपडेट हो गया', '电视上的 Rensi 已更新'],
 'stale_body': [
  'Recarga esta página para seguir manejando la TV.', 'Reload this page to keep controlling the TV.',
  'Rechargez cette page pour continuer à piloter la TV.', 'Lade diese Seite neu, um den Fernseher weiter zu steuern.',
  'Recarregue esta página para continuar a controlar a TV.', 'Обновите страницу, чтобы продолжить управлять телевизором.',
  'TV’yi yönetmeye devam etmek için bu sayfayı yenileyin.', 'أعد تحميل هذه الصفحة لمتابعة التحكم في التلفزيون.',
  'टीवी चलाते रहने के लिए यह पेज फिर से लोड करें।', '请刷新此页面以继续控制电视。'],
 'reload': ['Recargar', 'Reload', 'Recharger', 'Neu laden', 'Recarregar', 'Обновить', 'Yenile', 'إعادة التحميل', 'फिर से लोड करें', '刷新'],
 'left_title': ['Desconectado', 'Disconnected', 'Déconnecté', 'Getrennt', 'Desligado', 'Отключено', 'Bağlantı kesildi', 'تم قطع الاتصال', 'डिस्कनेक्ट हो गया', '已断开'],
 'left_body': [
  'La TV ya no recuerda este móvil. Para volver, escanea el código de su pantalla o escribe aquí sus 6 cifras.',
  'The TV no longer remembers this phone. To come back, scan the code on its screen or type its 6 digits here.',
  'La TV ne se souvient plus de ce téléphone. Pour revenir, scannez le code à l’écran ou saisissez ici ses 6 chiffres.',
  'Der Fernseher kennt dieses Handy nicht mehr. Um zurückzukehren, scanne den Code auf dem Bildschirm oder gib hier seine 6 Ziffern ein.',
  'A TV já não se lembra deste telemóvel. Para voltar, leia o código do ecrã ou escreva aqui os 6 dígitos.',
  'Телевизор больше не помнит этот телефон. Чтобы вернуться, отсканируйте код на экране или введите здесь его 6 цифр.',
  'TV artık bu telefonu hatırlamıyor. Geri dönmek için ekrandaki kodu tarayın veya 6 hanesini buraya yazın.',
  'لم يعد التلفزيون يتذكر هذا الهاتف. للعودة، امسح الرمز الظاهر على شاشته أو اكتب أرقامه الستة هنا.',
  'टीवी को अब यह फ़ोन याद नहीं है। वापस आने के लिए उसकी स्क्रीन का कोड स्कैन करें या उसके 6 अंक यहाँ लिखें।',
  '电视已不再记得这部手机。如需返回，请扫描电视屏幕上的二维码，或在此输入 6 位数字。'],
 'language': ['Idioma', 'Language', 'Langue', 'Sprache', 'Idioma', 'Язык', 'Dil', 'اللغة', 'भाषा', '语言'],
 'guest_badge': ['Visita', 'Guest', 'Invité', 'Gast', 'Visita', 'Гость', 'Misafir', 'ضيف', 'मेहमान', '访客'],
 'guest_hint': ['Busca algo y ponlo en la TV.', 'Search for something and play it on the TV.', 'Cherchez quelque chose et lancez-le sur la TV.', 'Suche etwas und spiele es auf dem Fernseher ab.', 'Procure algo e ponha a dar na TV.', 'Найдите что-нибудь и включите на телевизоре.', 'Bir şey arayın ve TV’de açın.', 'ابحث عن شيء وشغّله على التلفزيون.', 'कुछ खोजें और टीवी पर चलाएँ।', '搜索内容并在电视上播放。'],
 'guest_info': [
  'Estás de visita: puedes buscar, poner algo en la TV y pausarlo. El acceso dura 12 horas.',
  'You are a guest: you can search, play something on the TV and pause it. Access lasts 12 hours.',
  'Vous êtes invité : vous pouvez chercher, lancer quelque chose sur la TV et le mettre en pause. L’accès dure 12 heures.',
  'Du bist Gast: Du kannst suchen, etwas auf dem Fernseher abspielen und pausieren. Der Zugang gilt 12 Stunden.',
  'Está de visita: pode procurar, pôr algo a dar na TV e pausar. O acesso dura 12 horas.',
  'Вы гость: можно искать, включать что-нибудь на телевизоре и ставить на паузу. Доступ действует 12 часов.',
  'Misafirsiniz: arama yapabilir, TV’de bir şey açabilir ve duraklatabilirsiniz. Erişim 12 saat sürer.',
  'أنت ضيف: يمكنك البحث وتشغيل شيء على التلفزيون وإيقافه مؤقتًا. يستمر الوصول 12 ساعة.',
  'आप मेहमान हैं: आप खोज सकते हैं, टीवी पर कुछ चला सकते हैं और रोक सकते हैं। पहुँच 12 घंटे रहती है।',
  '你是访客：可以搜索、在电视上播放和暂停。访问权限持续 12 小时。'],
 'menu_open': ['Más opciones', 'More options', 'Plus d’options', 'Weitere Optionen', 'Mais opções', 'Ещё', 'Diğer seçenekler', 'خيارات أخرى', 'और विकल्प', '更多选项'],
 'menu_title': ['Opciones', 'Options', 'Options', 'Optionen', 'Opções', 'Параметры', 'Seçenekler', 'الخيارات', 'विकल्प', '选项'],
 'tabs_label': ['Secciones', 'Sections', 'Sections', 'Bereiche', 'Secções', 'Разделы', 'Bölümler', 'الأقسام', 'अनुभाग', '栏目'],
 'back': ['Volver', 'Back', 'Retour', 'Zurück', 'Voltar', 'Назад', 'Geri', 'رجوع', 'वापस', '返回'],
 'paste_warning': [
  'Lo que pegues aquí viaja sin cifrar por tu wifi. Para claves, usa la app Rensi.',
  'What you paste here travels unencrypted over your Wi-Fi. For passwords, use the Rensi app.',
  'Ce que vous collez ici circule sans chiffrement sur votre Wi-Fi. Pour les mots de passe, utilisez l’appli Rensi.',
  'Was du hier einfügst, wird unverschlüsselt über dein WLAN übertragen. Für Passwörter nutze die Rensi-App.',
  'O que colar aqui viaja sem encriptação pela sua Wi-Fi. Para palavras-passe, use a app Rensi.',
  'То, что вы вставляете здесь, передаётся по вашей сети Wi-Fi без шифрования. Для паролей используйте приложение Rensi.',
  'Buraya yapıştırdıklarınız Wi-Fi’nizde şifrelenmeden iletilir. Parolalar için Rensi uygulamasını kullanın.',
  'ما تلصقه هنا ينتقل عبر شبكة Wi-Fi لديك دون تشفير. لكلمات المرور، استخدم تطبيق Rensi.',
  'यहाँ चिपकाई गई चीज़ आपके Wi-Fi पर बिना एन्क्रिप्शन के जाती है। पासवर्ड के लिए Rensi ऐप इस्तेमाल करें।',
  '你在此粘贴的内容会在 Wi-Fi 中以未加密方式传输。输入密码请使用 Rensi 应用。'],
 'plain_warning': [
  'Esta página solo funciona dentro de tu wifi y viaja sin cifrar. La app Rensi del móvil va cifrada.',
  'This page only works inside your Wi-Fi and is not encrypted. The Rensi phone app is encrypted.',
  'Cette page ne fonctionne que sur votre Wi-Fi et n’est pas chiffrée. L’appli Rensi du téléphone est chiffrée.',
  'Diese Seite funktioniert nur in deinem WLAN und ist unverschlüsselt. Die Rensi-App auf dem Handy ist verschlüsselt.',
  'Esta página só funciona dentro da sua Wi-Fi e não é encriptada. A app Rensi do telemóvel é encriptada.',
  'Эта страница работает только в вашей сети Wi-Fi и не шифруется. Приложение Rensi на телефоне использует шифрование.',
  'Bu sayfa yalnızca Wi-Fi’nizin içinde çalışır ve şifrelenmez. Telefondaki Rensi uygulaması şifrelidir.',
  'تعمل هذه الصفحة داخل شبكة Wi-Fi لديك فقط ودون تشفير. تطبيق Rensi على الهاتف مشفّر.',
  'यह पेज सिर्फ़ आपके Wi-Fi के अंदर चलता है और एन्क्रिप्टेड नहीं है। फ़ोन का Rensi ऐप एन्क्रिप्टेड है।',
  '此页面仅在你的 Wi-Fi 内可用，且未加密。手机上的 Rensi 应用是加密的。'],
 'secret_label': ['Clave para la TV', 'Password for the TV', 'Mot de passe pour la TV', 'Passwort für den Fernseher', 'Palavra-passe para a TV', 'Пароль для телевизора', 'TV için parola', 'كلمة المرور للتلفزيون', 'टीवी के लिए पासवर्ड', '要发送到电视的密码'],
 'secret_send': ['Enviar a la TV', 'Send to the TV', 'Envoyer à la TV', 'An den Fernseher senden', 'Enviar para a TV', 'Отправить на телевизор', 'TV’ye gönder', 'إرسال إلى التلفزيون', 'टीवी पर भेजें', '发送到电视'],
 'secret_app_only': [
  'Este campo es una clave. Desde esta página no se puede escribir: usa la app Rensi o el mando de la TV.',
  'This field is a password. It cannot be typed from this page: use the Rensi app or the TV remote.',
  'Ce champ est un mot de passe. Il ne peut pas être saisi depuis cette page : utilisez l’appli Rensi ou la télécommande.',
  'Dieses Feld ist ein Passwort. Von dieser Seite aus kann es nicht eingegeben werden: Nutze die Rensi-App oder die Fernbedienung.',
  'Este campo é uma palavra-passe. Não pode ser escrito a partir desta página: use a app Rensi ou o comando da TV.',
  'Это поле для пароля. С этой страницы его ввести нельзя: используйте приложение Rensi или пульт телевизора.',
  'Bu alan bir parola. Bu sayfadan yazılamaz: Rensi uygulamasını veya TV kumandasını kullanın.',
  'هذا الحقل كلمة مرور. لا يمكن كتابتها من هذه الصفحة: استخدم تطبيق Rensi أو جهاز التحكم بالتلفزيون.',
  'यह फ़ील्ड पासवर्ड है। इसे इस पेज से नहीं लिखा जा सकता: Rensi ऐप या टीवी का रिमोट इस्तेमाल करें।',
  '此栏是密码，无法从此页面输入：请使用 Rensi 应用或电视遥控器。'],
 'secret_confirm': [
  'Confirma en la TV: pulsa OK con su mando.', 'Confirm on the TV: press OK on its remote.',
  'Confirmez sur la TV : appuyez sur OK avec sa télécommande.', 'Bestätige am Fernseher: Drücke OK auf der Fernbedienung.',
  'Confirme na TV: prima OK no comando.', 'Подтвердите на телевизоре: нажмите OK на пульте.',
  'TV’de onaylayın: kumandada OK’e basın.', 'أكّد على التلفزيون: اضغط OK بجهاز التحكم.',
  'टीवी पर पुष्टि करें: उसके रिमोट पर OK दबाएँ।', '请在电视上确认：按遥控器上的 OK。'],
 'secret_done': [
  'Pegado en la TV. Acepta allí con el mando.', 'Pasted on the TV. Accept there with the remote.',
  'Collé sur la TV. Validez là-bas avec la télécommande.', 'Am Fernseher eingefügt. Bestätige dort mit der Fernbedienung.',
  'Colado na TV. Aceite lá com o comando.', 'Вставлено на телевизоре. Подтвердите там пультом.',
  'TV’ye yapıştırıldı. Orada kumandayla onaylayın.', 'تم اللصق على التلفزيون. وافق هناك بجهاز التحكم.',
  'टीवी पर चिपका दिया गया। वहाँ रिमोट से स्वीकार करें।', '已粘贴到电视。请在电视上用遥控器确认。'],
 'secret_rejected': ['En la TV han dicho que no.', 'It was declined on the TV.', 'Cela a été refusé sur la TV.', 'Am Fernseher wurde abgelehnt.', 'Foi recusado na TV.', 'На телевизоре отказали.', 'TV’de reddedildi.', 'تم الرفض على التلفزيون.', 'टीवी पर मना कर दिया गया।', '电视上已拒绝。'],
 'secret_timeout': [
  'Nadie lo confirmó en la TV. Inténtalo otra vez.', 'Nobody confirmed it on the TV. Try again.',
  'Personne n’a confirmé sur la TV. Réessayez.', 'Niemand hat am Fernseher bestätigt. Versuche es erneut.',
  'Ninguém confirmou na TV. Tente de novo.', 'На телевизоре никто не подтвердил. Попробуйте ещё раз.',
  'TV’de kimse onaylamadı. Yeniden deneyin.', 'لم يؤكد أحد على التلفزيون. حاول مرة أخرى.',
  'टीवी पर किसी ने पुष्टि नहीं की। फिर कोशिश करें।', '电视上无人确认。请重试。'],
 'secret_busy': [
  'La TV está esperando otra confirmación. Espera un momento.', 'The TV is waiting for another confirmation. Wait a moment.',
  'La TV attend une autre confirmation. Patientez un instant.', 'Der Fernseher wartet auf eine andere Bestätigung. Warte einen Moment.',
  'A TV está à espera de outra confirmação. Aguarde um momento.', 'Телевизор ждёт другого подтверждения. Подождите немного.',
  'TV başka bir onay bekliyor. Biraz bekleyin.', 'التلفزيون ينتظر تأكيدًا آخر. انتظر لحظة.',
  'टीवी किसी और पुष्टि का इंतज़ार कर रहा है। थोड़ा रुकें।', '电视正在等待另一项确认。请稍候。'],
 'secret_empty': [
  'Escribe o pega algo antes de enviarlo.', 'Type or paste something before sending.',
  'Saisissez ou collez quelque chose avant d’envoyer.', 'Gib etwas ein oder füge es ein, bevor du sendest.',
  'Escreva ou cole algo antes de enviar.', 'Введите или вставьте что-нибудь перед отправкой.',
  'Göndermeden önce bir şey yazın veya yapıştırın.', 'اكتب أو الصق شيئًا قبل الإرسال.',
  'भेजने से पहले कुछ लिखें या चिपकाएँ।', '发送前请先输入或粘贴内容。'],
 'write_field_ready': [
  'La TV espera texto: escríbelo en la pestaña Escribir.', 'The TV is waiting for text: type it in the Type tab.',
  'La TV attend du texte : saisissez-le dans l’onglet Écrire.', 'Der Fernseher wartet auf Text: Gib ihn im Tab „Schreiben“ ein.',
  'A TV espera texto: escreva-o no separador Escrever.', 'Телевизор ждёт текст: введите его на вкладке «Ввод».',
  'TV metin bekliyor: Yaz sekmesinde yazın.', 'التلفزيون ينتظر نصًا: اكتبه في تبويب الكتابة.',
  'टीवी टेक्स्ट का इंतज़ार कर रहा है: उसे लिखें टैब में लिखें।', '电视正在等待输入文字：请在“输入”标签页中输入。'],
 'stop_body': [
  'Se cerrará lo que se está viendo en la TV.', 'What is playing on the TV will be closed.',
  'Ce qui est en cours sur la TV sera fermé.', 'Was gerade auf dem Fernseher läuft, wird geschlossen.',
  'O que está a dar na TV será fechado.', 'То, что идёт на телевизоре, будет закрыто.',
  'TV’de oynatılan kapatılacak.', 'سيُغلق ما يُعرض على التلفزيون.',
  'टीवी पर जो चल रहा है वह बंद हो जाएगा।', '电视上正在播放的内容将被关闭。'],
 'err_forbidden': [
  'Con tu acceso no se puede hacer esto.', 'Your access does not allow this.',
  'Votre accès ne permet pas cela.', 'Dein Zugang erlaubt das nicht.',
  'O seu acesso não permite isto.', 'Ваш доступ этого не позволяет.',
  'Erişiminiz buna izin vermiyor.', 'صلاحية وصولك لا تسمح بذلك.',
  'आपकी पहुँच से यह नहीं किया जा सकता।', '你的访问权限不允许此操作。'],
 'leave': ['Desconectar este móvil', 'Disconnect this phone', 'Déconnecter ce téléphone', 'Dieses Handy trennen', 'Desligar este telemóvel', 'Отключить этот телефон', 'Bu telefonun bağlantısını kes', 'قطع اتصال هذا الهاتف', 'यह फ़ोन डिस्कनेक्ट करें', '断开这部手机'],
 'leave_title': ['¿Desconectar este móvil?', 'Disconnect this phone?', 'Déconnecter ce téléphone ?', 'Dieses Handy trennen?', 'Desligar este telemóvel?', 'Отключить этот телефон?', 'Bu telefonun bağlantısı kesilsin mi?', 'قطع اتصال هذا الهاتف؟', 'यह फ़ोन डिस्कनेक्ट करें?', '要断开这部手机吗？'],
 'leave_body': [
  'La TV dejará de recordarlo. Para volver tendrás que escanear el código otra vez.',
  'The TV will stop remembering it. To come back you will need to scan the code again.',
  'La TV ne s’en souviendra plus. Pour revenir, il faudra scanner le code à nouveau.',
  'Der Fernseher merkt es sich dann nicht mehr. Um zurückzukehren, musst du den Code erneut scannen.',
  'A TV deixará de se lembrar dele. Para voltar terá de ler o código outra vez.',
  'Телевизор перестанет его помнить. Чтобы вернуться, придётся снова отсканировать код.',
  'TV onu artık hatırlamayacak. Geri dönmek için kodu yeniden taramanız gerekir.',
  'سيتوقف التلفزيون عن تذكّره. للعودة ستحتاج إلى مسح الرمز مرة أخرى.',
  'टीवी इसे याद रखना बंद कर देगा। वापस आने के लिए कोड फिर से स्कैन करना होगा।',
  '电视将不再记住它。如需返回，需要重新扫描二维码。'],
 'err_rate_open': [
  'La TV acaba de abrir varios títulos seguidos. Espera un momento y prueba otra vez.',
  'The TV has just opened several titles in a row. Wait a moment and try again.',
  'La TV vient d’ouvrir plusieurs titres à la suite. Patientez un instant et réessayez.',
  'Der Fernseher hat gerade mehrere Titel nacheinander geöffnet. Warte einen Moment und versuche es erneut.',
  'A TV acabou de abrir vários títulos seguidos. Aguarde um momento e tente de novo.',
  'Телевизор только что открыл несколько названий подряд. Подождите немного и попробуйте снова.',
  'TV az önce art arda birkaç içerik açtı. Biraz bekleyip yeniden deneyin.',
  'فتح التلفزيون للتو عدة عناوين متتالية. انتظر لحظة ثم حاول مرة أخرى.',
  'टीवी ने अभी-अभी लगातार कई शीर्षक खोले हैं। थोड़ा रुककर फिर कोशिश करें।',
  '电视刚刚连续打开了多个影片。请稍候再试。'],
 'now_open_item': [
  'Abrir los controles de «{title}»', 'Open the controls for “{title}”', 'Ouvrir les commandes de « {title} »',
  'Steuerung für „{title}“ öffnen', 'Abrir os controlos de «{title}»', 'Открыть управление: «{title}»',
  '“{title}” için kontrolleri aç', 'فتح عناصر التحكم في «{title}»', '“{title}” के नियंत्रण खोलें', '打开“{title}”的控制面板'],
 'selected_item': [
  'Elegido: {name}', 'Selected: {name}', 'Sélectionné : {name}', 'Ausgewählt: {name}', 'Escolhido: {name}',
  'Выбрано: {name}', 'Seçildi: {name}', 'تم الاختيار: {name}', 'चुना गया: {name}', '已选择：{name}'],
 'speed_x': ['{n}×'] * 10,
 'more_in_app': [
  'Para más, abre Rensi en el móvil.', 'For more, open Rensi on your phone.', 'Pour aller plus loin, ouvrez Rensi sur le téléphone.',
  'Für mehr öffne Rensi auf dem Handy.', 'Para mais, abra o Rensi no telemóvel.', 'Чтобы получить больше, откройте Rensi на телефоне.',
  'Daha fazlası için telefonda Rensi’yi açın.', 'للمزيد، افتح Rensi على الهاتف.', 'और सुविधाओं के लिए फ़ोन पर Rensi खोलें।', '如需更多功能，请在手机上打开 Rensi。'],
 'full_title': [
  'Hay demasiados móviles conectados', 'Too many phones are connected', 'Trop de téléphones sont connectés',
  'Zu viele Handys sind verbunden', 'Há demasiados telemóveis ligados', 'Подключено слишком много телефонов',
  'Çok fazla telefon bağlı', 'عدد الهواتف المتصلة كبير جدًا', 'बहुत ज़्यादा फ़ोन जुड़े हैं', '连接的手机太多'],
 'full_body': [
  'La TV solo atiende a unos pocos a la vez. Cierra esta página en otro móvil o en otra pestaña y vuelve a intentarlo.',
  'The TV only serves a few at a time. Close this page on another phone or in another tab and try again.',
  'La TV n’en gère que quelques-uns à la fois. Fermez cette page sur un autre téléphone ou dans un autre onglet, puis réessayez.',
  'Der Fernseher bedient nur wenige gleichzeitig. Schließe diese Seite auf einem anderen Handy oder in einem anderen Tab und versuche es erneut.',
  'A TV só atende alguns de cada vez. Feche esta página noutro telemóvel ou noutro separador e tente de novo.',
  'Телевизор обслуживает лишь несколько телефонов одновременно. Закройте эту страницу на другом телефоне или в другой вкладке и попробуйте снова.',
  'TV aynı anda yalnızca birkaç telefona yanıt verir. Bu sayfayı başka bir telefonda veya sekmede kapatıp yeniden deneyin.',
  'التلفزيون يخدم عددًا قليلًا فقط في الوقت نفسه. أغلق هذه الصفحة على هاتف آخر أو في تبويب آخر ثم حاول مرة أخرى.',
  'टीवी एक समय में कुछ ही फ़ोन संभालता है। यह पेज किसी और फ़ोन या टैब में बंद करके फिर कोशिश करें।',
  '电视一次只能服务少数几部手机。请在其他手机或标签页中关闭此页面，然后重试。'],
 'no_script': [
  'Activa JavaScript en el navegador para usar esta página.', 'Turn on JavaScript in your browser to use this page.',
  'Activez JavaScript dans le navigateur pour utiliser cette page.', 'Aktiviere JavaScript im Browser, um diese Seite zu nutzen.',
  'Ative o JavaScript no navegador para usar esta página.', 'Включите JavaScript в браузере, чтобы пользоваться этой страницей.',
  'Bu sayfayı kullanmak için tarayıcıda JavaScript’i açın.', 'فعّل JavaScript في المتصفح لاستخدام هذه الصفحة.',
  'यह पेज इस्तेमाल करने के लिए ब्राउज़र में JavaScript चालू करें।', '请在浏览器中启用 JavaScript 以使用此页面。'],
 'move_off': ["En la TV está apagado «Enviar y traer entre aparatos». Enciéndelo en sus Ajustes.", "“Send and bring between devices” is turned off on the TV. Turn it on in its Settings.", "« Envoyer et reprendre entre appareils » est désactivé sur la TV. Activez-le dans ses Réglages.", "„Zwischen Geräten senden und holen“ ist am Fernseher ausgeschaltet. Schalte es in dessen Einstellungen ein.", "«Enviar e trazer entre aparelhos» está desligado na TV. Ligue-o nas Definições da TV.", "На телевизоре выключено «Передача между устройствами». Включите это в его настройках.", "TV’de “Cihazlar arasında gönder ve getir” kapalı. TV’nin Ayarlar bölümünden açın.", "خيار «الإرسال والمتابعة بين الأجهزة» متوقف على التلفزيون. شغّله من إعداداته.", "टीवी पर “डिवाइसों के बीच भेजें और लाएँ” बंद है। इसे टीवी की सेटिंग में चालू करें।", "电视上的“设备间发送与接续”已关闭。请在电视的设置中打开。"],
 'move_pin_timeout': [
  'Nadie puso el PIN en {device}. Se sigue viendo en esta TV.',
  'Nobody entered the PIN on {device}. It keeps playing on this TV.',
  'Personne n’a saisi le code PIN sur {device}. La lecture continue sur cette TV.',
  'Niemand hat die PIN auf {device} eingegeben. Die Wiedergabe läuft auf diesem Fernseher weiter.',
  'Ninguém introduziu o PIN em {device}. Continua a ver-se nesta TV.',
  'Никто не ввёл PIN-код на {device}. Воспроизведение продолжается на этом телевизоре.',
  '{device} üzerinde PIN girilmedi. Oynatma bu TV’de devam ediyor.',
  'لم يُدخل أحد رمز PIN على {device}. يستمر العرض على هذا التلفزيون.',
  '{device} पर किसी ने PIN नहीं डाला। यह इसी टीवी पर चलता रहेगा।',
  '没有人在 {device} 上输入 PIN。将继续在这台电视上播放。'],
 'name_iphone': ['iPhone'] * 10,
 'name_ipad': ['iPad'] * 10,
 'name_android': ['Móvil Android', 'Android phone', 'Téléphone Android', 'Android-Handy', 'Telemóvel Android', 'Телефон Android', 'Android telefon', 'هاتف Android', 'Android फ़ोन', 'Android 手机'],
 'name_browser': ['Navegador', 'Browser', 'Navigateur', 'Browser', 'Navegador', 'Браузер', 'Tarayıcı', 'متصفح', 'ब्राउज़र', '浏览器'],
}

def arb(lang):
    with open(os.path.join(REPO, 'lib/l10n/src/companion_app', lang + '.arb'), encoding='utf-8') as f:
        return json.load(f)


def generar():
    """{idioma: texto del archivo}. Lanza si a la app le falta una frase."""
    fuera, faltan = {}, []
    for i, lang in enumerate(LANGS):
        a = arb(lang)
        d = {}
        for k, v in COMUNES.items():
            if v in a:
                d[k] = a[v]
            else:
                faltan.append(f'{lang}: {v}')
        for k, vs in P.items():
            assert len(vs) == len(LANGS), k
            assert k not in d, k
            d[k] = vs[i]
        # Compacto (una clave por línea): el archivo viaja al teléfono.
        fuera[lang] = json.dumps(dict(sorted(d.items())), ensure_ascii=False,
                                 indent=0, separators=(',', ':')) + '\n'
    if faltan:
        sys.exit('A la app le faltan frases que la página usa:\n  ' + '\n  '.join(faltan))
    return fuera


def ruta(lang):
    # COMPANION_I18N_DIR: otra carpeta (las pruebas comprueban una copia).
    carpeta = os.environ.get('COMPANION_I18N_DIR') or os.path.join(REPO, 'assets/companion/i18n')
    return os.path.join(carpeta, lang + '.json')


def main():
    comprobar = '--check' in sys.argv[1:]
    mal = []
    for lang, texto in generar().items():
        if not comprobar:
            with open(ruta(lang), 'w', encoding='utf-8') as f:
                f.write(texto)
            continue
        try:
            with open(ruta(lang), encoding='utf-8') as f:
                hay = f.read()
        except OSError:
            hay = ''
        if hay == texto:
            continue
        try:
            viejo = json.loads(hay)
        except ValueError:
            viejo = {}
        nuevo = json.loads(texto)
        claves = sorted(k for k in set(viejo) | set(nuevo) if viejo.get(k) != nuevo.get(k))
        mal.append(f'{lang}: {", ".join(claves) or "formato"}')
    if mal:
        sys.exit('Los textos de la página no coinciden con los de la app. '
                 'Ejecuta: python3 tool/companion_i18n.py\n  ' + '\n  '.join(mal))


if __name__ == '__main__':
    main()
