// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get accent_color => '强调色';

  @override
  String get search_trending => '热门';

  @override
  String get dvr_record => '录制';

  @override
  String get dvr_stop => '停止录制';

  @override
  String get dvr_recording => '录制中…';

  @override
  String get dvr_saved => '录制已保存';

  @override
  String get dvr_failed => '无法录制此频道';

  @override
  String get dvr_experimental => 'DVR（实验性）';

  @override
  String get dvr_experimental_hint => '边看边录制直播频道。可靠性取决于提供商的流。';

  @override
  String get epg_catchup_play => '从头播放';

  @override
  String get epg_catchup_unavailable => '该节目无法回看';

  @override
  String get epg_section => '电视指南 (EPG)';

  @override
  String get epg_xmltv_url => 'XMLTV 指南网址';

  @override
  String get epg_xmltv_hint => '可选。用于当前/下一个时间线的完整节目指南 (XMLTV)。';

  @override
  String get epg_refresh => '保存并刷新指南';

  @override
  String epg_refreshed(Object count) {
    return '指南已更新（$count 个节目）';
  }

  @override
  String get epg_refresh_failed => '无法加载指南';

  @override
  String get epg_guide => '指南';

  @override
  String get set_reminder => '提醒我';

  @override
  String get reminder_set => '已设置提醒';

  @override
  String get reminder_removed => '已移除提醒';

  @override
  String get confirm => '确认';

  @override
  String get parental_control => '家长控制';

  @override
  String get parental_enter_pin => '输入 PIN';

  @override
  String get parental_wrong_pin => 'PIN 错误';

  @override
  String get parental_set_pin => '设置 PIN';

  @override
  String get parental_remove_pin => '移除 PIN';

  @override
  String get parental_lock_category => '锁定（家长）';

  @override
  String get parental_pin_hint => '4 位 PIN';

  @override
  String get parental_locked_note => '锁定的分类打开时需要输入 PIN。请先设置 PIN 以启用。';

  @override
  String get amoled_dark => 'AMOLED（纯黑）';

  @override
  String get open_external_player => '在外部播放器中打开';

  @override
  String get external_player_failed => '未找到外部播放器';

  @override
  String get reorder => '重新排序';

  @override
  String get reorder_done => '完成';

  @override
  String get screen_fit => '屏幕适配';

  @override
  String get fit_contain => '适应';

  @override
  String get fit_cover => '缩放';

  @override
  String get fit_fill => '拉伸';

  @override
  String get tmdb_onboarding_title => '获取最佳封面';

  @override
  String get tmdb_onboarding_body =>
      'Rensi 使用 TMDb 显示您目录的海报和背景图。添加您免费的 TMDb API 密钥以获得最佳体验，或跳过——您随时可以在设置中添加。';

  @override
  String get tmdb_onboarding_skip => '暂时跳过';

  @override
  String get cast_audio => '音频';

  @override
  String get cast_subtitles => '字幕';

  @override
  String get cast_subtitles_off => '关闭';

  @override
  String get paste => '粘贴';

  @override
  String get show_password => '显示密码';

  @override
  String get hide_password => '隐藏密码';

  @override
  String get prebuffer_too_slow => '连接速度太慢，无法播放此画质';

  @override
  String get prebuffer_preparing => '正在准备…';

  @override
  String get prebuffer_ready => '可以流畅播放了';

  @override
  String get prebuffer_slow => '连接较慢';

  @override
  String get prebuffer_stalled => '没有数据——请检查网络';

  @override
  String get prebuffer_play_now => '立即播放';

  @override
  String get cast_gate_prompt => '发送到电视？';

  @override
  String get cast_gate_play_now => '在此播放';

  @override
  String get cast_to_tv => '投屏到电视';

  @override
  String get cast_sent_to_tv => '已发送到电视';

  @override
  String get cast_send_failed => '无法发送到电视';

  @override
  String get cast_searching => '正在搜索网络中的电视…';

  @override
  String get cast_no_devices => '未找到电视。请确保电视上已打开该应用，并连接到同一 Wi-Fi。';

  @override
  String get cast_choose_device => '选择电视';

  @override
  String get cast_connecting => '正在连接…';

  @override
  String get cast_enter_pin => '请输入电视上显示的代码';

  @override
  String get cast_pair => '配对';

  @override
  String get cast_pairing => '正在配对…';

  @override
  String get cast_wrong_pin => '代码错误。请重试。';

  @override
  String get cast_playing_on => '正在播放于';

  @override
  String get cast_remote_hint => '你的手机就是遥控器';

  @override
  String get cast_stop => '停止投屏';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get cast_active => 'Casting to TV';

  @override
  String get cast_error => '无法连接到电视';

  @override
  String get cast_retry => '重试';

  @override
  String cast_tv_volume(int value) {
    return '电视音量  $value%';
  }

  @override
  String get tv_standalone_section => '电视 / 投放';

  @override
  String get tv_standalone_master_title => '无需手机在电视上继续观看';

  @override
  String get tv_standalone_master_subtitle =>
      '允许受信任的电视加密保存你的服务商凭据，以便在关闭应用后继续播放。默认关闭。';

  @override
  String get pause_cast_on_call_title => '来电时暂停电视播放';

  @override
  String get pause_cast_on_call_subtitle => '投屏时，来电会暂停电视上的播放，通话结束后自动恢复。';

  @override
  String tv_standalone_consent_title(String device) {
    return '在 $device 上保持会话？';
  }

  @override
  String tv_standalone_consent_body(String provider) {
    return '你的 $provider 凭据将以加密方式保存在电视上，让你无需手机即可继续观看。风险：在已 root 或被入侵的电视上可能被提取；PIN 配对无法防御截获配对过程的攻击者（已知漏洞）。';
  }

  @override
  String get tv_standalone_consent_accept => '开启';

  @override
  String get tv_standalone_consent_decline => '暂不';

  @override
  String get tv_standalone_revoke_empty => '没有电视保存了凭据。';

  @override
  String get tv_standalone_revoke_action => '忘记此电视上的凭据';

  @override
  String get slogan => 'IPTV 播放器';

  @override
  String get search => '搜索';

  @override
  String get search_live_stream => '搜索直播';

  @override
  String get search_movie => '搜索电影';

  @override
  String get search_series => '搜索剧集';

  @override
  String get not_found_in_category => '此分类中未找到内容';

  @override
  String get live_stream_not_found => '未找到直播';

  @override
  String get movie_not_found => '未找到电影';

  @override
  String get see_all => '查看全部';

  @override
  String get popular_section_title => '热门';

  @override
  String get popular_window_month => '本月';

  @override
  String get popular_window_year => '本年';

  @override
  String get popular_window_all_time => '历史最热';

  @override
  String get preview => '预览';

  @override
  String get info => '信息';

  @override
  String get close => '关闭';

  @override
  String get reset => '重置';

  @override
  String get delete => '删除';

  @override
  String get cancel => '取消';

  @override
  String get refresh => '刷新';

  @override
  String get back => '返回';

  @override
  String get clear => '清除';

  @override
  String get clear_all => '全部清除';

  @override
  String get day => '天';

  @override
  String get clear_all_confirmation_message => '您确定要删除所有历史记录吗？';

  @override
  String get try_again => '重试';

  @override
  String get player_exit_press_back_again => '再次按返回键退出';

  @override
  String get history => '历史记录';

  @override
  String get history_empty_message => '您观看的视频将显示在这里';

  @override
  String get live => '直播';

  @override
  String get live_streams => '直播频道';

  @override
  String get on_live => '直播中';

  @override
  String get other_channels => '其他频道';

  @override
  String get movies => '电影';

  @override
  String get movie => '电影';

  @override
  String get series_singular => '剧集';

  @override
  String get series_plural => '剧集';

  @override
  String get category_id => '分类ID';

  @override
  String get channel_information => '频道信息';

  @override
  String get channel_id => '频道ID';

  @override
  String get series_id => '剧集ID';

  @override
  String get quality => '画质';

  @override
  String get stream_type => '流类型';

  @override
  String get format => '格式';

  @override
  String get season => '季';

  @override
  String episode_count(Object count) {
    return '$count集';
  }

  @override
  String duration(Object duration) {
    return '时长：$duration';
  }

  @override
  String get episode_duration => '集时长';

  @override
  String episode_duration_minutes(String minutes) {
    return '$minutes分钟';
  }

  @override
  String get creation_date => '添加日期';

  @override
  String get release_date => '发布日期';

  @override
  String get genre => '类型';

  @override
  String get cast => '演员';

  @override
  String get director => '导演';

  @override
  String get description => '描述';

  @override
  String get video_track => '视频轨道';

  @override
  String get audio_track => '音频轨道';

  @override
  String get speed => '速度';

  @override
  String get load => '加载';

  @override
  String get external_subtitle => '外部字幕';

  @override
  String get external_subtitle_url => '外部字幕（URL）';

  @override
  String get subtitle_track => '字幕轨道';

  @override
  String get settings => '设置';

  @override
  String get hold_ok_for_options => '长按 OK 键选择音频和字幕';

  @override
  String get general_settings => '常规设置';

  @override
  String get app_language => '应用语言';

  @override
  String get continue_on_background => '后台继续播放';

  @override
  String get continue_on_background_description => '应用在后台时继续播放';

  @override
  String get auto_pip_on_home => '退出时画中画';

  @override
  String get auto_pip_on_home_description => '离开应用时将播放器缩小为浮动窗口';

  @override
  String get sleep_timer => '睡眠定时器';

  @override
  String get sleep_timer_off => '关闭';

  @override
  String get sleep_timer_minutes_suffix => '分钟';

  @override
  String get sleep_timer_hours_suffix => '小时';

  @override
  String get refresh_contents => '刷新内容';

  @override
  String get subtitle_settings => '字幕设置';

  @override
  String get subtitle_settings_description => '自定义字幕外观';

  @override
  String get sample_text => '示例字幕文本\n将显示为这样';

  @override
  String get font_settings => '字体设置';

  @override
  String get font_size => '字体大小';

  @override
  String get font_height => '行高';

  @override
  String get letter_spacing => '字符间距';

  @override
  String get word_spacing => '词间距';

  @override
  String get padding => '内边距';

  @override
  String get color_settings => '颜色设置';

  @override
  String get text_color => '文字颜色';

  @override
  String get background_color => '背景颜色';

  @override
  String get style_settings => '样式设置';

  @override
  String get font_weight => '字体粗细';

  @override
  String get thin => '细';

  @override
  String get normal => '正常';

  @override
  String get medium => '中等';

  @override
  String get bold => '粗体';

  @override
  String get extreme_bold => '超粗体';

  @override
  String get text_align => '文本对齐';

  @override
  String get left => '左对齐';

  @override
  String get center => '居中';

  @override
  String get right => '右对齐';

  @override
  String get justify => '两端对齐';

  @override
  String get pick_color => '选择颜色';

  @override
  String get my_playlists => '我的播放列表';

  @override
  String get create_new_playlist => '创建新播放列表';

  @override
  String get loading_playlists => '正在加载播放列表...';

  @override
  String get playlist_list => '播放列表';

  @override
  String get playlist_information => '播放列表信息';

  @override
  String get playlist_name => '播放列表名称';

  @override
  String get playlist_name_placeholder => '输入播放列表名称';

  @override
  String get playlist_name_required => '播放列表名称为必填项';

  @override
  String get playlist_name_min_2 => '名称至少需要2个字符';

  @override
  String playlist_deleted(Object name) {
    return '$name 已删除';
  }

  @override
  String get playlist_delete_confirmation_title => '删除播放列表';

  @override
  String playlist_delete_confirmation_message(Object name) {
    return '您确定要删除播放列表 \'$name\' 吗？\n此操作无法撤销。';
  }

  @override
  String get empty_playlist_title => '暂无播放列表';

  @override
  String get empty_playlist_message =>
      '从创建您的第一个播放列表开始。\n您可以添加 Xtream Code 或 M3U 格式的播放列表。';

  @override
  String get empty_playlist_button => '创建我的第一个播放列表';

  @override
  String get favorites => '收藏';

  @override
  String get see_all_favorites => '查看全部';

  @override
  String get added_to_favorites => '已添加到收藏';

  @override
  String get removed_from_favorites => '已从收藏中移除';

  @override
  String get action_save_to_list => '我的列表';

  @override
  String get action_saved => '已保存';

  @override
  String get remove_from_favorites => '从收藏中移除';

  @override
  String get select_playlist_type => '选择播放列表类型';

  @override
  String get select_playlist_message => '选择您要创建的播放列表类型';

  @override
  String get xtream_code_title => '使用API URL、用户名和密码连接';

  @override
  String get xtream_code_description => '使用您的IPTV提供商信息轻松连接';

  @override
  String get select_playlist_type_footer => '您的播放列表信息安全存储在设备上。';

  @override
  String get api_url => 'API URL';

  @override
  String get api_url_required => 'API URL为必填项';

  @override
  String get username => '用户名';

  @override
  String get username_placeholder => '输入您的用户名';

  @override
  String get username_required => '用户名为必填项';

  @override
  String get username_min_3 => '用户名至少需要3个字符';

  @override
  String get password => '密码';

  @override
  String get password_placeholder => '输入您的密码';

  @override
  String get password_required => '密码为必填项';

  @override
  String get password_min_3 => '密码至少需要3个字符';

  @override
  String get server_url => '服务器URL';

  @override
  String get submitting => '正在保存...';

  @override
  String get submit_create_playlist => '保存播放列表';

  @override
  String get subscription_details => '订阅详情';

  @override
  String subscription_remaining_day(Object days) {
    return '订阅：$days';
  }

  @override
  String get remaining_day_title => '剩余时间';

  @override
  String remaining_day(Object days) {
    return '$days天';
  }

  @override
  String get connected => '已连接';

  @override
  String get no_connection => '无连接';

  @override
  String get expired => '已过期';

  @override
  String get active_connection => '活跃连接';

  @override
  String get maximum_connection => '最大连接数';

  @override
  String get server_information => '服务器信息';

  @override
  String get timezone => '时区';

  @override
  String get server_message => '服务器消息';

  @override
  String get all_datas_are_stored_in_device => '所有数据安全存储在您的设备上';

  @override
  String get url_format_validate_message => 'URL格式应为 http://服务器:端口';

  @override
  String get url_format_validate_error => '请输入有效的URL（必须以http://或https://开头）';

  @override
  String get playlist_name_already_exists => '此名称的播放列表已存在';

  @override
  String get invalid_credentials => '无法从您的IPTV提供商获得响应，请检查您的信息';

  @override
  String get error_occurred => '发生错误';

  @override
  String get playback_failed => '无法播放此内容';

  @override
  String get connecting => '正在连接';

  @override
  String get preparing_categories => '正在准备分类';

  @override
  String preparing_categories_exception(Object error) {
    return '无法加载分类：$error';
  }

  @override
  String get preparing_live_streams => '正在加载直播频道';

  @override
  String get preparing_live_streams_exception_1 => '无法获取直播频道';

  @override
  String preparing_live_streams_exception_2(Object error) {
    return '加载直播频道时出错：$error';
  }

  @override
  String get preparing_movies => '正在打开电影库';

  @override
  String get preparing_movies_exception_1 => '无法获取电影';

  @override
  String preparing_movies_exception_2(Object error) {
    return '加载电影时出错：$error';
  }

  @override
  String get preparing_series => '正在准备剧集库';

  @override
  String get preparing_series_exception_1 => '无法获取剧集';

  @override
  String preparing_series_exception_2(Object error) {
    return '加载剧集时出错：$error';
  }

  @override
  String get preparing_user_info_exception_1 => '无法获取用户信息';

  @override
  String preparing_user_info_exception_2(Object error) {
    return '加载用户信息时出错：$error';
  }

  @override
  String get m3u_playlist_title => '使用M3U文件或URL添加播放列表';

  @override
  String get m3u_playlist_description => '支持传统M3U格式文件';

  @override
  String get m3u_playlist => 'M3U播放列表';

  @override
  String get m3u_playlist_load_description => '使用M3U播放列表文件或URL加载IPTV频道';

  @override
  String get playlist_name_hint => '输入播放列表名称';

  @override
  String get playlist_name_min_length => '播放列表名称至少需要2个字符';

  @override
  String get source_type => '源类型';

  @override
  String get url => '网址';

  @override
  String get file => '文件';

  @override
  String get m3u_url => 'M3U网址';

  @override
  String get m3u_url_hint => 'http://example.com/playlist.m3u';

  @override
  String get m3u_url_required => '需要M3U网址';

  @override
  String get url_format_error => '请输入有效的网址格式';

  @override
  String get url_scheme_error => '网址必须以http://或https://开头';

  @override
  String get m3u_file => 'M3U文件';

  @override
  String get file_selected => '文件已选择';

  @override
  String get select_m3u_file => '选择M3U文件（.m3u, .m3u8）';

  @override
  String get please_select_m3u_file => '请选择一个M3U文件';

  @override
  String get file_selection_error => '选择文件时出错';

  @override
  String get processing => '正在处理...';

  @override
  String get create_playlist => '创建播放列表';

  @override
  String get error_occurred_title => '发生错误';

  @override
  String get m3u_info_message =>
      '所有数据都安全存储在您的设备上。\n支持的格式：.m3u, .m3u8\n网址格式：必须以http://或https://开头';

  @override
  String get m3u_parse_error => 'M3U解析错误';

  @override
  String get loading_m3u => '正在加载M3U';

  @override
  String get preparing_m3u_exception_no_source => '未找到M3U源';

  @override
  String get preparing_m3u_exception_empty => 'M3U文件为空';

  @override
  String preparing_m3u_exception_parse(Object error) {
    return 'M3U解析错误：$error';
  }

  @override
  String get not_categorized => '未分类';

  @override
  String get loading_lists => '正在加载列表...';

  @override
  String get all => '全部';

  @override
  String iptv_channels_count(Object count) {
    return 'IPTV频道（$count）';
  }

  @override
  String get unknown_channel => '未知频道';

  @override
  String get live_content => '直播';

  @override
  String get movie_content => '电影';

  @override
  String get series_content => '剧集';

  @override
  String get media_content => '媒体';

  @override
  String get m3u_error => 'M3U错误';

  @override
  String get episode_short => '集';

  @override
  String season_number(Object number) {
    return '第$number季';
  }

  @override
  String get image_loading => '正在加载图片...';

  @override
  String get image_not_found => '图片未找到';

  @override
  String get select_all => '全选';

  @override
  String get deselect_all => '取消全选';

  @override
  String get hide_category => '隐藏类别';

  @override
  String get rating => '等級';

  @override
  String get remove_from_history => '从历史记录中移除';

  @override
  String get remove_from_history_confirmation => '您确定要从观看历史中移除此项目吗？';

  @override
  String get remove => '移除';

  @override
  String get clear_old_records => '清除旧记录';

  @override
  String get clear_old_records_confirmation => '您确定要删除30天前的观看记录吗？';

  @override
  String get clear_old => '清除旧的';

  @override
  String get clear_all_history => '清除所有历史记录';

  @override
  String get clear_all_history_confirmation => '您确定要删除所有观看历史吗？';

  @override
  String get resume_failed => '此内容已不在此播放列表中';

  @override
  String get search_in_your_library => '在您的媒体库中';

  @override
  String get search_discover_tmdb => '在 TMDb 上发现';

  @override
  String get search_not_in_lists => '不在您的列表中';

  @override
  String get search_global_disabled => '添加 TMDb 密钥，发现列表之外的内容。';

  @override
  String get search_enable_global => '启用全局搜索';

  @override
  String get search_key_rejected => '您的 TMDb 密钥被拒绝。请在设置中检查。';

  @override
  String get search_tmdb_rate_limited => '搜索过于频繁，请稍后再试。';

  @override
  String get search_tmdb_error => '无法连接 TMDb。';

  @override
  String get search_add_to_wishlist => '添加到心愿单';

  @override
  String get search_play_from => '播放来源';

  @override
  String get search_not_available_body => '不在您的列表中。收藏后，出现时我们会为您检查。';

  @override
  String get search_keep_typing_global => '继续输入以搜索 TMDb';

  @override
  String get search_saved => '已保存';

  @override
  String get search_saved_confirm => '已加入心愿单';

  @override
  String get search_removed_confirm => '已从心愿单移除';

  @override
  String get search_in_wishlist_body => '已在您的心愿单中。上线后我们会通知您。';

  @override
  String get key_space => '空格';

  @override
  String get key_backspace => '退格';

  @override
  String get home_empty_title => '此播放列表中还没有电影或剧集。';

  @override
  String get home_empty_hint => '在菜单中使用“直播”观看频道，或搜索内容。';

  @override
  String get loading => '加载中…';

  @override
  String get greeting_morning => '早上好';

  @override
  String get greeting_afternoon => '下午好';

  @override
  String get greeting_evening => '晚上好';

  @override
  String get featured_today => '今日推荐';

  @override
  String get search_catalog_hint => '搜索整个片库';

  @override
  String get search_placeholder => '搜索电影、剧集、频道…';

  @override
  String get search_recent => '最近搜索';

  @override
  String get search_recent_remove => '移除';

  @override
  String get no_channels => '无频道';

  @override
  String get no_results_filter => '此筛选无结果';

  @override
  String get preferred_audio => '首选音轨';

  @override
  String get preferred_subtitles => '首选字幕';

  @override
  String get decoder_applies_next_video => '将在下次打开视频时生效';

  @override
  String no_results_for(String query) {
    return '没有“$query”的结果';
  }

  @override
  String saved_titles_count(int count) {
    return '已保存 $count 个内容';
  }

  @override
  String get history_cleared => '观看记录已清除';

  @override
  String get history_clear_failed => '无法清除观看记录';

  @override
  String get appearance => '外观';

  @override
  String get theme => '主题';

  @override
  String get standard => '预设';

  @override
  String get light => '淺色';

  @override
  String get dark => '深色';

  @override
  String get trailer => '预告片';

  @override
  String get new_ep => '新的';

  @override
  String get continue_watching => '继续观看';

  @override
  String get start_watching => '开始观看';

  @override
  String continue_watching_label(String season, String episode) {
    return '继续观看：第 $season 季 第 $episode 集';
  }

  @override
  String get player_settings => '播放器设置';

  @override
  String get brightness_gesture => '亮度手势';

  @override
  String get brightness_gesture_description => '在左侧垂直滑动控制亮度';

  @override
  String get volume_gesture => '音量手势';

  @override
  String get volume_gesture_description => '在右侧垂直滑动控制音量';

  @override
  String get seek_gesture => '搜索手势';

  @override
  String get seek_gesture_description => '水平滑动搜索';

  @override
  String get speed_up_on_long_press => '长按时加速';

  @override
  String get speed_up_on_long_press_description => '长按时加速播放';

  @override
  String get seek_on_double_tap => '双击搜索';

  @override
  String get seek_on_double_tap_description => '双击前进/后退搜索';

  @override
  String get copied_to_clipboard => '已复制到剪贴板';

  @override
  String get about => '关于';

  @override
  String get app_version => '应用版本';

  @override
  String get support_on_github => '在 GitHub 上支持';

  @override
  String get support_on_github_description => '在 GitHub 上为项目做出贡献';

  @override
  String get last_channel => '上一个频道';

  @override
  String get select_channel => '选择频道';

  @override
  String get episodes => '剧集';

  @override
  String get next_episode => '下一集';

  @override
  String get categories => '分类';

  @override
  String get seasons => '季';

  @override
  String season_number_format(int number) {
    return '第 $number 季';
  }

  @override
  String episode_count_format(int count) {
    return '$count 集';
  }

  @override
  String channel_count_format(int count) {
    return '$count 个频道';
  }

  @override
  String get video_info => '视频信息';

  @override
  String get video_info_not_found => '未找到视频信息';

  @override
  String get name => '名称';

  @override
  String get content_type => '内容类型';

  @override
  String get plot => '剧情';

  @override
  String get duration_unknown => '未知';

  @override
  String get url_copied_to_clipboard => 'URL 已复制到剪贴板';

  @override
  String get stream_id => '流ID';

  @override
  String get epg_channel_id => 'EPG 频道ID';

  @override
  String get category => '分类';

  @override
  String get add_to_favorites => '添加到收藏';

  @override
  String get no_tracks_available => '没有可用的轨道';

  @override
  String get live_stream_content_type => '直播';

  @override
  String get movie_content_type => '电影';

  @override
  String get series_content_type => '剧集';

  @override
  String get last_update => '最后更新';

  @override
  String get minutes => '分钟';

  @override
  String get duration_label => '时长';

  @override
  String get tmdb_global_search => 'TMDb 全局搜索';

  @override
  String get tmdb_credential_configured => 'TMDb 凭证已安全存储';

  @override
  String get tmdb_credential_missing => '添加您的 TMDb API 密钥或读取访问令牌以启用全局搜索';

  @override
  String get tmdb_credential_label => 'TMDb API 令牌';

  @override
  String get tmdb_credential_field_label => 'API 密钥或读取访问令牌';

  @override
  String get tmdb_credential_save => '保存凭证';

  @override
  String get tmdb_credential_saved => 'TMDb 凭证已保存';

  @override
  String get tmdb_search_hint => '在 TMDb 上搜索电影和剧集';

  @override
  String get tmdb_search_button => '搜索';

  @override
  String get tmdb_search_description => '输入至少 3 个字符并按搜索。结果将缓存 24 小时以减少 API 使用。';

  @override
  String get tmdb_exact_match => '完全匹配';

  @override
  String get tmdb_not_found_in_playlists => '在您的播放列表中未找到';

  @override
  String tmdb_available_in(Object count) {
    return '在 $count 个播放列表项中可用';
  }

  @override
  String get tmdb_wishlist => '心愿单';

  @override
  String get save => '保存';

  @override
  String get export_playlists_and_settings => '导出播放列表和设置';

  @override
  String get export_subtitle => '保存所有播放列表、凭证和应用设置';

  @override
  String get import_playlists_and_settings => '导入播放列表和设置';

  @override
  String get import_subtitle => '恢复播放列表并覆盖匹配的设置';

  @override
  String get backup_section => '备份';

  @override
  String get tmdb_credential_section => 'TMDb API 令牌';

  @override
  String get export_success => '备份导出成功';

  @override
  String get export_cancelled => '备份导出已取消';

  @override
  String get export_failed => '备份导出失败';

  @override
  String import_success(Object count) {
    return '备份已导入：已恢复 $count 个播放列表';
  }

  @override
  String get import_cancelled => '备份导入已取消';

  @override
  String get import_failed => '备份导入失败';

  @override
  String import_summary(int created, int updated, int skipped) {
    return '已导入：$created 个新增，$updated 个更新，$skipped 个跳过';
  }

  @override
  String get backup_passphrase_title => '保护此备份';

  @override
  String get backup_passphrase_subtitle =>
      '选择一个密码短语来加密备份。留空将以未加密的 JSON 导出（凭证将可读）。';

  @override
  String get backup_passphrase_field => '密码短语';

  @override
  String get backup_passphrase_confirm => '确认密码短语';

  @override
  String get backup_passphrase_mismatch => '密码短语不匹配';

  @override
  String get backup_passphrase_required => '此备份已加密。请输入创建时使用的密码短语。';

  @override
  String get backup_passphrase_invalid => '密码短语错误或备份已损坏';

  @override
  String get backup_invalid_format => '无效的备份文件';

  @override
  String backup_schema_unsupported(String version) {
    return '不支持的备份版本：$version';
  }

  @override
  String get backup_plain_warning => '未加密的导出会使 URL、用户名和密码在文件中保持可读状态。';

  @override
  String get backup_strategy_title => '导入将替换具有相同 ID 的播放列表。';

  @override
  String get backup_strategy_overwrite => '覆盖现有';

  @override
  String get backup_strategy_keep_local => '保留本地版本';

  @override
  String get backup_encrypt => '加密';

  @override
  String get backup_skip_encryption => '不加密';

  @override
  String get search_no_results => '未找到结果';

  @override
  String get search_in_your_lists => '在您的列表中';

  @override
  String get search_from_your_iptv => '来自您的 IPTV';

  @override
  String get search_tmdb_section => 'TMDb';

  @override
  String get search_watch_action => '观看';

  @override
  String playlist_load_failed(String error) {
    return '加载播放列表失败：$error';
  }

  @override
  String playlist_save_failed(String error) {
    return '保存播放列表失败：$error';
  }

  @override
  String playlist_update_failed(String error) {
    return '更新播放列表失败：$error';
  }

  @override
  String playlist_delete_failed(String error) {
    return '删除播放列表失败：$error';
  }

  @override
  String m3u_file_read_failed(String error) {
    return '无法读取 M3U 文件：$error';
  }

  @override
  String get m3u_url_invalid_scheme => 'URL 必须以 http:// 或 https:// 开头';

  @override
  String m3u_url_http_status(String status) {
    return 'M3U URL 返回了 HTTP $status';
  }

  @override
  String get m3u_url_response_too_large => 'M3U 播放列表大于 50 MB';

  @override
  String m3u_url_fetch_failed(String error) {
    return '无法下载 M3U URL：$error';
  }

  @override
  String get search_filter_all => '全部';

  @override
  String get search_filter_movies => '电影';

  @override
  String get search_filter_tv => 'TV';

  @override
  String get search_filter_wishlist => '愿望清单';

  @override
  String get search_filter_people => '演员';

  @override
  String get search_person_hint => '搜索演员以查看其作品';

  @override
  String get search_person_no_results => '没有该演员的结果';

  @override
  String get search_back_to_actors => '返回演员';

  @override
  String get search_filter_studios => '制片厂';

  @override
  String get search_studio_hint => '搜索制片厂以查看其作品';

  @override
  String get search_studio_no_results => '没有该制片厂的结果';

  @override
  String get search_back_to_studios => '返回制片厂';

  @override
  String get search_filter_genre => '类型';

  @override
  String get search_genre_hint => '选择一个类型以查看您的片名';

  @override
  String get search_genre_no_results => '您在此类型中没有任何片名';

  @override
  String get search_back_to_genres => '返回类型';

  @override
  String get search_voice => '语音搜索';

  @override
  String get search_clear_history => '清除历史';

  @override
  String get search_clear_history_confirm => '要移除所有最近的搜索吗？';

  @override
  String get search_remove_from_wishlist => '从愿望清单中移除';

  @override
  String get search_wishlist_empty => '你的愿望清单是空的。点按任意 TMDb 结果上的书签将其保存到这里。';

  @override
  String get search_detail_overview => '简介';

  @override
  String get search_detail_genres => '类型';

  @override
  String search_detail_runtime(int minutes) {
    return '$minutes 分钟';
  }

  @override
  String search_detail_open_in_playlist(String playlist) {
    return '在 $playlist 中打开';
  }

  @override
  String get search_detail_not_in_playlists => '不在你的任何播放列表中';

  @override
  String get stream_info => '流信息';

  @override
  String get resolution => '分辨率';

  @override
  String get frames_per_second => '每秒帧数';

  @override
  String get video_codec => '视频编码';

  @override
  String get audio_codec => '音频编码';

  @override
  String get audio_channels => '音频声道';

  @override
  String get bitrate => '比特率';

  @override
  String get sort_recently_added => '最近添加';

  @override
  String get view_all_movies => '全部电影';

  @override
  String get view_all_series => '全部剧集';

  @override
  String get view_all_live => '全部频道';

  @override
  String get import_from_url => '从URL导入';

  @override
  String get import_url_subtitle => '通过HTTP下载备份文件 — 适用于没有文件选择器的电视盒子';

  @override
  String get import_url_hint => 'https://example.com/backup.aipbak';

  @override
  String get import_url_invalid => 'URL无效';

  @override
  String get import_url_failed => '无法下载备份';

  @override
  String get import_from_device => '浏览设备';

  @override
  String get import_from_device_subtitle => '应用内文件浏览器 — 适用于没有系统文件选择器的电视盒子';

  @override
  String get file_browser_root_picker => '更改起始文件夹';

  @override
  String get file_browser_parent_directory => '上级文件夹';

  @override
  String get file_browser_permission_denied => '存储权限被拒绝。请在系统设置中授予以浏览文件。';

  @override
  String get file_browser_unreadable => '此文件夹不可读。';

  @override
  String get file_browser_no_roots => '在此设备上未找到可访问的存储。';

  @override
  String get file_browser_empty => '此文件夹中无匹配文件。';

  @override
  String get exit_confirm_title => '退出应用？';

  @override
  String get exit_confirm_message => '您即将退出 Rensi IPTV。';

  @override
  String get exit_confirm_action => '退出';

  @override
  String get nav_home => '首页';

  @override
  String get nav_browse => '浏览';

  @override
  String get nav_live => '直播';

  @override
  String get nav_my_list => '我的列表';

  @override
  String get onboarding_requirements_hint => '你需要 IPTV 供应商提供的网址或登录信息';

  @override
  String get nav_settings => '设置';

  @override
  String get empty_list_title => '你的列表是空的';

  @override
  String get empty_list_body => '把片名加入列表后可在此找到。';

  @override
  String get action_browse_catalogue => '浏览片库';

  @override
  String get video_decoding_label => '视频解码';

  @override
  String get video_decoding_description => '自动模式几乎适用于所有设备。仅在频道无法播放时更改。';

  @override
  String get video_decoding_auto => '自动';

  @override
  String get video_decoding_hw => '直接硬件';

  @override
  String get video_decoding_software => '软件';

  @override
  String get downloads_title => '下载';

  @override
  String get downloads_empty => '暂无下载';

  @override
  String get downloads_storage_used => '已用存储空间';

  @override
  String get download_status_queued => '排队中';

  @override
  String get download_status_downloading => '下载中';

  @override
  String get download_status_paused => '已暂停';

  @override
  String get download_status_complete => '已完成';

  @override
  String get download_status_failed => '失败';

  @override
  String get download_pause => '暂停';

  @override
  String get download_resume => '继续';

  @override
  String get download_cancel => '取消';

  @override
  String get download_delete => '删除';

  @override
  String get download_send_to_tv => '发送到 TV';

  @override
  String get download_for_offline => '下载以离线观看';

  @override
  String get download_available_offline => '可离线观看';

  @override
  String get import_file => 'Import file';

  @override
  String get importing => 'Importing…';

  @override
  String get download_failed_retry => '下载失败 — 点按以重试';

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
  String get tv_ready_subtitle => '已准备好从您的手机接收内容';

  @override
  String get tv_playback_settings => '播放设置';

  @override
  String get tv_replay_failed => '无法获取此内容以进行播放。';

  @override
  String get cast_need_wifi => '连接到与电视相同的 Wi‑Fi 网络以进行投屏。';

  @override
  String get download_err_http => 'HTTP 错误';

  @override
  String get download_err_start_failed => '无法开始下载';

  @override
  String get download_err_file_missing => '下载的文件已不再可用';

  @override
  String get download_err_canceled => '下载已取消或未找到';

  @override
  String get download_err_server_page => '服务器返回了一个错误页面(会话已过期或 id 无效)';

  @override
  String get download_err_generic => '下载失败';

  @override
  String get download_retry => '重试';

  @override
  String get tv_cast_replay_hint => '通过手机投屏观看。请从手机重新发送以在此处播放。';

  @override
  String tv_status_discoverable(String deviceName) {
    return '以 $deviceName 的名称可被发现';
  }

  @override
  String get tv_status_error => '在此网络上未找到';

  @override
  String get tv_empty_step_wifi => '与电视连接相同的 Wi-Fi';

  @override
  String get tv_empty_step_phone => '在手机上打开 Rensi';

  @override
  String get tv_empty_step_cast => '点击投屏并选择这台电视';

  @override
  String get tv_history_hint => '从上次的位置继续观看';

  @override
  String get tv_preparing_series => '准备中…';

  @override
  String get developer => '开发者';

  @override
  String get dev_account => '账户';

  @override
  String get dev_server => '服务器';

  @override
  String get dev_application => '应用程序';

  @override
  String get dev_catalogue => '目录';

  @override
  String get dev_playlist => '播放列表';

  @override
  String get dev_expires => '到期时间';

  @override
  String get dev_trial => '试用账户';

  @override
  String get dev_active_connections => '活动连接数';

  @override
  String get dev_max_connections => '最大连接数';

  @override
  String get dev_created => '创建时间';

  @override
  String get dev_output_formats => '允许的格式';

  @override
  String get dev_server_url => '服务器 URL';

  @override
  String get dev_port => '端口';

  @override
  String get dev_https_port => 'HTTPS 端口';

  @override
  String get dev_protocol => '协议';

  @override
  String get dev_rtmp_port => 'RTMP 端口';

  @override
  String get dev_server_time => '服务器时间';

  @override
  String get dev_build_number => '内部版本号';

  @override
  String get dev_schema_version => '数据库架构';

  @override
  String get dev_last_sync => '上次同步';

  @override
  String get dev_never => '从未';

  @override
  String get dev_source_url => '源 URL';

  @override
  String get dev_series => '剧集';

  @override
  String get dev_items => '项目';

  @override
  String get dev_yes => '是';

  @override
  String get dev_no => '否';

  @override
  String get dev_no_data => '无可用数据';

  @override
  String get dev_status => '状态';

  @override
  String get tv_home_section => 'Google TV 主屏幕';

  @override
  String get tv_home_section_subtitle => '选择 Rensi 在电视主屏幕上发布的内容';

  @override
  String get tv_home_movies => '电影行';

  @override
  String get tv_home_series => '剧集行';

  @override
  String get tv_home_live => '直播电视行';

  @override
  String get tv_home_watch_next => '继续观看';

  @override
  String get tv_home_watch_next_subtitle => '未看完的内容会显示在电视的“继续观看”行中';

  @override
  String get tv_home_row_movies => 'Rensi · 电影';

  @override
  String get tv_home_row_series => 'Rensi · 剧集';

  @override
  String get tv_home_row_live => 'Rensi · 直播电视';

  @override
  String tv_home_published(int count) {
    return '已发布：$count 张卡片';
  }

  @override
  String get tv_home_not_published => '未发布';

  @override
  String tv_home_published_hidden(int count) {
    return '$count 张卡片 · 尚未显示在主屏幕上';
  }

  @override
  String get tv_home_add_row => '在主屏幕上显示此行';

  @override
  String get tv_home_add_row_subtitle => '电视会请您确认';

  @override
  String get tv_home_single_row_subtitle => 'Rensi 的卡片显示在同一行中；请选择其中包含的内容';

  @override
  String get tv_home_include_movies => '包含电影';

  @override
  String get tv_home_include_series => '包含剧集';

  @override
  String get tv_home_include_live => '包含电视直播';

  @override
  String tv_home_in_row(int count) {
    return 'Rensi 行中有 $count 张卡片';
  }

  @override
  String tv_home_sent_unknown(int count) {
    return '已发送 $count 张卡片 · 此主屏幕不会告知是否显示';
  }

  @override
  String get tv_home_watch_next_google =>
      'Rensi 会发送您未看完的内容，但是否显示由 Google TV 决定，未经 Google 批准的应用可能不会显示';

  @override
  String get tv_home_diagnostics => '主屏幕诊断';

  @override
  String get tv_home_diagnostics_subtitle => '发送到电视的内容以及电视接受的内容';
}
