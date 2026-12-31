// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get accent_color => 'Cor de destaque';

  @override
  String get search_trending => 'Em alta';

  @override
  String get dvr_record => 'Gravar';

  @override
  String get dvr_stop => 'Parar gravação';

  @override
  String get dvr_recording => 'Gravando…';

  @override
  String get dvr_saved => 'Gravação salva';

  @override
  String get dvr_failed => 'Não foi possível gravar este canal';

  @override
  String get dvr_experimental => 'DVR (experimental)';

  @override
  String get dvr_experimental_hint =>
      'Grave um canal ao vivo enquanto assiste. A confiabilidade depende do provedor.';

  @override
  String get epg_catchup_play => 'Assistir desde o início';

  @override
  String get epg_catchup_unavailable =>
      'O catch-up não está disponível para este programa';

  @override
  String get epg_section => 'Guia de TV (EPG)';

  @override
  String get epg_xmltv_url => 'URL do guia XMLTV';

  @override
  String get epg_xmltv_hint =>
      'Opcional. Um guia completo (XMLTV) para a linha agora/próximo.';

  @override
  String get epg_refresh => 'Salvar e atualizar guia';

  @override
  String epg_refreshed(Object count) {
    return 'Guia atualizado ($count programas)';
  }

  @override
  String get epg_refresh_failed => 'Não foi possível carregar o guia';

  @override
  String get epg_guide => 'Guia';

  @override
  String get set_reminder => 'Lembrar-me';

  @override
  String get reminder_set => 'Lembrete definido';

  @override
  String get reminder_removed => 'Lembrete removido';

  @override
  String get confirm => 'Confirmar';

  @override
  String get parental_control => 'Controle parental';

  @override
  String get parental_enter_pin => 'Digite o PIN';

  @override
  String get parental_wrong_pin => 'PIN incorreto';

  @override
  String get parental_set_pin => 'Definir PIN';

  @override
  String get parental_remove_pin => 'Remover PIN';

  @override
  String get parental_lock_category => 'Bloquear (parental)';

  @override
  String get parental_pin_hint => 'PIN de 4 dígitos';

  @override
  String get parental_locked_note =>
      'Categorias bloqueadas pedem o PIN ao abrir. Defina um PIN para ativar.';

  @override
  String get amoled_dark => 'AMOLED (preto puro)';

  @override
  String get open_external_player => 'Abrir em player externo';

  @override
  String get external_player_failed => 'Nenhum player externo encontrado';

  @override
  String get reorder => 'Reordenar';

  @override
  String get reorder_done => 'Concluído';

  @override
  String get screen_fit => 'Ajuste de tela';

  @override
  String get fit_contain => 'Ajustar';

  @override
  String get fit_cover => 'Zoom';

  @override
  String get fit_fill => 'Esticar';

  @override
  String get tmdb_onboarding_title => 'Obtenha a melhor arte';

  @override
  String get tmdb_onboarding_body =>
      'O Rensi usa o TMDb para mostrar pôsteres e imagens de fundo do seu catálogo. Adicione sua chave de API gratuita do TMDb para a melhor experiência, ou pule — você sempre pode adicioná-la depois nas Configurações.';

  @override
  String get tmdb_onboarding_skip => 'Pular por agora';

  @override
  String get cast_audio => 'Áudio';

  @override
  String get cast_subtitles => 'Legendas';

  @override
  String get cast_subtitles_off => 'Desativadas';

  @override
  String get paste => 'Colar';

  @override
  String get show_password => 'Mostrar senha';

  @override
  String get hide_password => 'Ocultar senha';

  @override
  String get prebuffer_too_slow => 'Conexão muito lenta para esta qualidade';

  @override
  String get prebuffer_preparing => 'Preparando…';

  @override
  String get prebuffer_ready => 'Pronto para reprodução fluida';

  @override
  String get prebuffer_slow => 'Conexão lenta';

  @override
  String get prebuffer_stalled => 'Sem dados: verifique sua conexão';

  @override
  String get prebuffer_play_now => 'Reproduzir agora';

  @override
  String get cast_gate_prompt => 'Enviar isto para a TV?';

  @override
  String get cast_gate_play_now => 'Reproduzir aqui';

  @override
  String get cast_to_tv => 'Transmitir para a TV';

  @override
  String get cast_sent_to_tv => 'Enviado para a TV';

  @override
  String get cast_send_failed => 'Não foi possível enviar para a TV';

  @override
  String get cast_searching => 'Procurando TVs na sua rede…';

  @override
  String get cast_no_devices =>
      'Nenhuma TV encontrada. Verifique se o app está aberto na sua TV e se ambos estão no mesmo Wi-Fi.';

  @override
  String get cast_choose_device => 'Escolha uma TV';

  @override
  String get cast_connecting => 'Conectando…';

  @override
  String get cast_enter_pin => 'Digite o código exibido na sua TV';

  @override
  String get cast_pair => 'Parear';

  @override
  String get cast_pairing => 'Pareando…';

  @override
  String get cast_wrong_pin => 'Código incorreto. Tente novamente.';

  @override
  String get cast_playing_on => 'Reproduzindo em';

  @override
  String get cast_remote_hint => 'Seu celular é o controle';

  @override
  String get cast_stop => 'Parar transmissão';

  @override
  String get play => 'Play';

  @override
  String get pause => 'Pause';

  @override
  String get cast_active => 'Casting to TV';

  @override
  String get cast_error => 'Não foi possível conectar à TV';

  @override
  String get cast_retry => 'Tentar novamente';

  @override
  String cast_tv_volume(int value) {
    return 'Volume da TV  $value%';
  }

  @override
  String get tv_standalone_section => 'TV / Transmissão';

  @override
  String get tv_standalone_master_title =>
      'Continuar assistindo na TV sem o celular';

  @override
  String get tv_standalone_master_subtitle =>
      'Permite que uma TV confiável armazene suas credenciais do provedor, criptografadas, para continuar reproduzindo após fechar o app. Desativado por padrão.';

  @override
  String get pause_cast_on_call_title => 'Pausar a TV ao receber uma chamada';

  @override
  String get pause_cast_on_call_subtitle =>
      'Durante a transmissão, uma chamada recebida pausa a reprodução na TV e a retoma quando a chamada termina.';

  @override
  String tv_standalone_consent_title(String device) {
    return 'Manter a sessão na $device?';
  }

  @override
  String tv_standalone_consent_body(String provider) {
    return 'Suas credenciais do $provider serão armazenadas CRIPTOGRAFADAS na TV para você continuar assistindo sem o celular. Risco: em uma TV com root ou comprometida elas poderiam ser extraídas; o emparelhamento por PIN não é à prova de um atacante que capture o emparelhamento (vulnerabilidade conhecida).';
  }

  @override
  String get tv_standalone_consent_accept => 'Ativar';

  @override
  String get tv_standalone_consent_decline => 'Agora não';

  @override
  String get tv_standalone_revoke_empty =>
      'Nenhuma TV tem credenciais armazenadas.';

  @override
  String get tv_standalone_revoke_action => 'Esquecer credenciais nesta TV';

  @override
  String get slogan => 'Player IPTV';

  @override
  String get search => 'Pesquisar';

  @override
  String get search_live_stream => 'Pesquisar transmissão ao vivo';

  @override
  String get search_movie => 'Pesquisar filme';

  @override
  String get search_series => 'Pesquisar série';

  @override
  String get not_found_in_category =>
      'Nenhum conteúdo encontrado nesta categoria';

  @override
  String get live_stream_not_found => 'Nenhuma transmissão ao vivo encontrada';

  @override
  String get movie_not_found => 'Nenhum filme encontrado';

  @override
  String get see_all => 'Ver Todos';

  @override
  String get popular_section_title => 'Populares';

  @override
  String get popular_window_month => 'Este mês';

  @override
  String get popular_window_year => 'Este ano';

  @override
  String get popular_window_all_time => 'De sempre';

  @override
  String get preview => 'Visualizar';

  @override
  String get info => 'Informações';

  @override
  String get close => 'Fechar';

  @override
  String get reset => 'Redefinir';

  @override
  String get delete => 'Excluir';

  @override
  String get cancel => 'Cancelar';

  @override
  String get refresh => 'Atualizar';

  @override
  String get back => 'Voltar';

  @override
  String get clear => 'Limpar';

  @override
  String get clear_all => 'Limpar Tudo';

  @override
  String get day => 'Dia';

  @override
  String get clear_all_confirmation_message =>
      'Tem certeza de que deseja excluir todo o histórico?';

  @override
  String get try_again => 'Tentar Novamente';

  @override
  String get player_exit_press_back_again =>
      'Pressione voltar novamente para sair';

  @override
  String get history => 'Histórico';

  @override
  String get history_empty_message => 'Seus vídeos assistidos aparecerão aqui';

  @override
  String get live => 'Ao Vivo';

  @override
  String get live_streams => 'Transmissões ao Vivo';

  @override
  String get on_live => 'Ao Vivo';

  @override
  String get other_channels => 'Outros Canais';

  @override
  String get movies => 'Filmes';

  @override
  String get movie => 'Filme';

  @override
  String get series_singular => 'Série';

  @override
  String get series_plural => 'Séries';

  @override
  String get category_id => 'ID da Categoria';

  @override
  String get channel_information => 'Informações do Canal';

  @override
  String get channel_id => 'ID do Canal';

  @override
  String get series_id => 'ID da Série';

  @override
  String get quality => 'Qualidade';

  @override
  String get stream_type => 'Tipo de Transmissão';

  @override
  String get format => 'Formato';

  @override
  String get season => 'Temporadas';

  @override
  String episode_count(Object count) {
    return '$count Episódios';
  }

  @override
  String duration(Object duration) {
    return 'Duração: $duration';
  }

  @override
  String get episode_duration => 'Duração do Episódio';

  @override
  String episode_duration_minutes(String minutes) {
    return '$minutes min';
  }

  @override
  String get creation_date => 'Data de Adição';

  @override
  String get release_date => 'Data de Lançamento';

  @override
  String get genre => 'Gênero';

  @override
  String get cast => 'Elenco';

  @override
  String get director => 'Diretor';

  @override
  String get description => 'Descrição';

  @override
  String get video_track => 'Faixa de Vídeo';

  @override
  String get audio_track => 'Faixa de Áudio';

  @override
  String get speed => 'Velocidade';

  @override
  String get load => 'Carregar';

  @override
  String get external_subtitle => 'Legenda externa';

  @override
  String get external_subtitle_url => 'Legenda externa (URL)';

  @override
  String get subtitle_track => 'Faixa de Legendas';

  @override
  String get settings => 'Configurações';

  @override
  String get hold_ok_for_options => 'Mantenha OK para áudio e legendas';

  @override
  String get general_settings => 'Configurações Gerais';

  @override
  String get app_language => 'Idioma do App';

  @override
  String get continue_on_background =>
      'Continuar Reproduzindo em Segundo Plano';

  @override
  String get continue_on_background_description =>
      'Continuar reproduzindo mesmo quando o app estiver em segundo plano';

  @override
  String get auto_pip_on_home => 'Picture-in-Picture ao sair';

  @override
  String get auto_pip_on_home_description =>
      'Reduz o player a uma janela flutuante ao sair do app';

  @override
  String get sleep_timer => 'Temporizador para dormir';

  @override
  String get sleep_timer_off => 'Desligado';

  @override
  String get sleep_timer_minutes_suffix => 'min';

  @override
  String get sleep_timer_hours_suffix => 'h';

  @override
  String get refresh_contents => 'Atualizar Conteúdo';

  @override
  String get subtitle_settings => 'Configurações de Legendas';

  @override
  String get subtitle_settings_description =>
      'Personalizar a aparência das legendas';

  @override
  String get sample_text => 'Texto de legenda de exemplo\nFicará assim';

  @override
  String get font_settings => 'Configurações de Fonte';

  @override
  String get font_size => 'Tamanho da Fonte';

  @override
  String get font_height => 'Altura da Linha';

  @override
  String get letter_spacing => 'Espaçamento de Letras';

  @override
  String get word_spacing => 'Espaçamento de Palavras';

  @override
  String get padding => 'Preenchimento';

  @override
  String get color_settings => 'Configurações de Cor';

  @override
  String get text_color => 'Cor do Texto';

  @override
  String get background_color => 'Cor de Fundo';

  @override
  String get style_settings => 'Configurações de Estilo';

  @override
  String get font_weight => 'Peso da Fonte';

  @override
  String get thin => 'Fino';

  @override
  String get normal => 'Normal';

  @override
  String get medium => 'Médio';

  @override
  String get bold => 'Negrito';

  @override
  String get extreme_bold => 'Extra Negrito';

  @override
  String get text_align => 'Alinhamento do Texto';

  @override
  String get left => 'Esquerda';

  @override
  String get center => 'Centro';

  @override
  String get right => 'Direita';

  @override
  String get justify => 'Justificar';

  @override
  String get pick_color => 'Escolher Cor';

  @override
  String get my_playlists => 'Minhas Playlists';

  @override
  String get create_new_playlist => 'Criar Nova Playlist';

  @override
  String get loading_playlists => 'Carregando Playlists...';

  @override
  String get playlist_list => 'Lista de Playlist';

  @override
  String get playlist_information => 'Informações da Playlist';

  @override
  String get playlist_name => 'Nome da Playlist';

  @override
  String get playlist_name_placeholder => 'Digite um nome para sua playlist';

  @override
  String get playlist_name_required => 'Nome da playlist é obrigatório';

  @override
  String get playlist_name_min_2 => 'O nome deve ter pelo menos 2 caracteres';

  @override
  String playlist_deleted(Object name) {
    return '$name excluída';
  }

  @override
  String get playlist_delete_confirmation_title => 'Excluir Playlist';

  @override
  String playlist_delete_confirmation_message(Object name) {
    return 'Tem certeza de que deseja excluir a playlist \'$name\'?\nEsta ação não pode ser desfeita.';
  }

  @override
  String get empty_playlist_title => 'Ainda Não Há Playlists';

  @override
  String get empty_playlist_message =>
      'Comece criando sua primeira playlist.\nVocê pode adicionar playlists no formato Xtream Code ou M3U.';

  @override
  String get empty_playlist_button => 'Criar Minha Primeira Playlist';

  @override
  String get favorites => 'Favoritos';

  @override
  String get see_all_favorites => 'Ver Todos';

  @override
  String get added_to_favorites => 'Adicionado aos favoritos';

  @override
  String get removed_from_favorites => 'Removido dos favoritos';

  @override
  String get action_save_to_list => 'Minha lista';

  @override
  String get action_saved => 'Guardado';

  @override
  String get remove_from_favorites => 'Remover dos Favoritos';

  @override
  String get select_playlist_type => 'Selecionar Tipo de Playlist';

  @override
  String get select_playlist_message =>
      'Escolha o tipo de playlist que deseja criar';

  @override
  String get xtream_code_title =>
      'Conectar com URL da API, Nome de Usuário e Senha';

  @override
  String get xtream_code_description =>
      'Conecte-se facilmente com as informações do seu provedor IPTV';

  @override
  String get select_playlist_type_footer =>
      'As informações da sua playlist são armazenadas com segurança no seu dispositivo.';

  @override
  String get api_url => 'URL da API';

  @override
  String get api_url_required => 'URL da API é obrigatória';

  @override
  String get username => 'Nome de Usuário';

  @override
  String get username_placeholder => 'Digite seu nome de usuário';

  @override
  String get username_required => 'Nome de usuário é obrigatório';

  @override
  String get username_min_3 =>
      'Nome de usuário deve ter pelo menos 3 caracteres';

  @override
  String get password => 'Senha';

  @override
  String get password_placeholder => 'Digite sua senha';

  @override
  String get password_required => 'Senha é obrigatória';

  @override
  String get password_min_3 => 'Senha deve ter pelo menos 3 caracteres';

  @override
  String get server_url => 'URL do Servidor';

  @override
  String get submitting => 'Salvando...';

  @override
  String get submit_create_playlist => 'Salvar Playlist';

  @override
  String get subscription_details => 'Detalhes da Assinatura';

  @override
  String subscription_remaining_day(Object days) {
    return 'Assinatura: $days';
  }

  @override
  String get remaining_day_title => 'Tempo Restante';

  @override
  String remaining_day(Object days) {
    return '$days Dias';
  }

  @override
  String get connected => 'Conectado';

  @override
  String get no_connection => 'Sem Conexão';

  @override
  String get expired => 'Expirado';

  @override
  String get active_connection => 'Conexão Ativa';

  @override
  String get maximum_connection => 'Conexão Máxima';

  @override
  String get server_information => 'Informações do Servidor';

  @override
  String get timezone => 'Fuso Horário';

  @override
  String get server_message => 'Mensagem do Servidor';

  @override
  String get all_datas_are_stored_in_device =>
      'Todos os dados são armazenados com segurança no seu dispositivo';

  @override
  String get url_format_validate_message =>
      'O formato da URL deve ser como http://servidor:porta';

  @override
  String get url_format_validate_error =>
      'Digite uma URL válida (deve começar com http:// ou https://)';

  @override
  String get playlist_name_already_exists =>
      'Já existe uma playlist com este nome';

  @override
  String get invalid_credentials =>
      'Não foi possível obter resposta do seu provedor IPTV, verifique suas informações';

  @override
  String get error_occurred => 'Ocorreu um erro';

  @override
  String get playback_failed => 'Não foi possível reproduzir este conteúdo';

  @override
  String get connecting => 'Conectando';

  @override
  String get preparing_categories => 'Preparando categorias';

  @override
  String preparing_categories_exception(Object error) {
    return 'Não foi possível carregar as categorias: $error';
  }

  @override
  String get preparing_live_streams => 'Carregando canais ao vivo';

  @override
  String get preparing_live_streams_exception_1 =>
      'Não foi possível obter os canais ao vivo';

  @override
  String preparing_live_streams_exception_2(Object error) {
    return 'Erro ao carregar canais ao vivo: $error';
  }

  @override
  String get preparing_movies => 'Abrindo biblioteca de filmes';

  @override
  String get preparing_movies_exception_1 => 'Não foi possível obter os filmes';

  @override
  String preparing_movies_exception_2(Object error) {
    return 'Erro ao carregar filmes: $error';
  }

  @override
  String get preparing_series => 'Preparando biblioteca de séries';

  @override
  String get preparing_series_exception_1 => 'Não foi possível obter as séries';

  @override
  String preparing_series_exception_2(Object error) {
    return 'Erro ao carregar séries: $error';
  }

  @override
  String get preparing_user_info_exception_1 =>
      'Não foi possível obter informações do usuário';

  @override
  String preparing_user_info_exception_2(Object error) {
    return 'Erro ao carregar informações do usuário: $error';
  }

  @override
  String get m3u_playlist_title => 'Adicionar playlist com arquivo M3U ou URL';

  @override
  String get m3u_playlist_description =>
      'Suporta arquivos de formato M3U tradicional';

  @override
  String get m3u_playlist => 'Playlist M3U';

  @override
  String get m3u_playlist_load_description =>
      'Carregar canais IPTV com arquivo de playlist M3U ou URL';

  @override
  String get playlist_name_hint => 'Digite o nome da playlist';

  @override
  String get playlist_name_min_length =>
      'O nome da playlist deve ter pelo menos 2 caracteres';

  @override
  String get source_type => 'Tipo de fonte';

  @override
  String get url => 'URL';

  @override
  String get file => 'Arquivo';

  @override
  String get m3u_url => 'URL M3U';

  @override
  String get m3u_url_hint => 'http://example.com/playlist.m3u';

  @override
  String get m3u_url_required => 'URL M3U é obrigatória';

  @override
  String get url_format_error => 'Digite um formato de URL válido';

  @override
  String get url_scheme_error => 'A URL deve começar com http:// ou https://';

  @override
  String get m3u_file => 'Arquivo M3U';

  @override
  String get file_selected => 'Arquivo selecionado';

  @override
  String get select_m3u_file => 'Selecionar arquivo M3U (.m3u, .m3u8)';

  @override
  String get please_select_m3u_file => 'Por favor, selecione um arquivo M3U';

  @override
  String get file_selection_error => 'Erro ao selecionar arquivo';

  @override
  String get processing => 'Processando...';

  @override
  String get create_playlist => 'Criar playlist';

  @override
  String get error_occurred_title => 'Erro ocorrido';

  @override
  String get m3u_info_message =>
      'Todos os dados são armazenados com segurança no seu dispositivo.\nFormatos suportados: .m3u, .m3u8\nFormato de URL: Deve começar com http:// ou https://';

  @override
  String get m3u_parse_error => 'Erro de análise M3U';

  @override
  String get loading_m3u => 'Carregando M3U';

  @override
  String get preparing_m3u_exception_no_source =>
      'Nenhuma fonte M3U encontrada';

  @override
  String get preparing_m3u_exception_empty => 'Arquivo M3U está vazio';

  @override
  String preparing_m3u_exception_parse(Object error) {
    return 'Erro de análise M3U: $error';
  }

  @override
  String get not_categorized => 'Não categorizado';

  @override
  String get loading_lists => 'Carregando listas...';

  @override
  String get all => 'Todos';

  @override
  String iptv_channels_count(Object count) {
    return 'Canais IPTV ($count)';
  }

  @override
  String get unknown_channel => 'Canal desconhecido';

  @override
  String get live_content => 'AO VIVO';

  @override
  String get movie_content => 'FILME';

  @override
  String get series_content => 'SÉRIE';

  @override
  String get media_content => 'MÍDIA';

  @override
  String get m3u_error => 'Erro M3U';

  @override
  String get episode_short => 'Ep';

  @override
  String season_number(Object number) {
    return 'Temporada $number';
  }

  @override
  String get image_loading => 'Carregando imagem...';

  @override
  String get image_not_found => 'Imagem não encontrada';

  @override
  String get select_all => 'Selecionar tudo';

  @override
  String get deselect_all => 'Desmarcar tudo';

  @override
  String get hide_category => 'Ocultar categorias';

  @override
  String get rating => 'Avaliação';

  @override
  String get remove_from_history => 'Remover do histórico';

  @override
  String get remove_from_history_confirmation =>
      'Tem certeza de que deseja remover este item do histórico de reprodução?';

  @override
  String get remove => 'Remover';

  @override
  String get clear_old_records => 'Limpar registros antigos';

  @override
  String get clear_old_records_confirmation =>
      'Tem certeza de que deseja excluir registros de reprodução com mais de 30 dias?';

  @override
  String get clear_old => 'Limpar antigos';

  @override
  String get clear_all_history => 'Limpar todo o histórico';

  @override
  String get clear_all_history_confirmation =>
      'Tem certeza de que deseja excluir todo o histórico de reprodução?';

  @override
  String get resume_failed => 'Este título já não está disponível nesta lista';

  @override
  String get search_in_your_library => 'Na sua biblioteca';

  @override
  String get search_discover_tmdb => 'Descobrir no TMDb';

  @override
  String get search_not_in_lists => 'Fora das suas listas';

  @override
  String get search_global_disabled =>
      'Adicione a sua chave TMDb para descobrir títulos além das suas listas.';

  @override
  String get search_enable_global => 'Ativar pesquisa global';

  @override
  String get search_key_rejected =>
      'A sua chave TMDb foi rejeitada. Verifique-a nas Definições.';

  @override
  String get search_tmdb_rate_limited =>
      'Demasiadas pesquisas. Tente novamente daqui a pouco.';

  @override
  String get search_tmdb_error => 'Não foi possível aceder ao TMDb.';

  @override
  String get search_add_to_wishlist => 'Adicionar à lista de desejos';

  @override
  String get search_play_from => 'Reproduzir de';

  @override
  String get search_not_available_body =>
      'Fora das suas listas. Guarde-o e verificamos quando aparecer.';

  @override
  String get search_keep_typing_global =>
      'Continue a escrever para pesquisar no TMDb';

  @override
  String get search_saved => 'Guardado';

  @override
  String get search_saved_confirm => 'Guardado na sua lista de desejos';

  @override
  String get search_removed_confirm => 'Removido da sua lista de desejos';

  @override
  String get search_in_wishlist_body =>
      'Na sua lista de desejos. Avisamos quando estiver disponível para reproduzir.';

  @override
  String get key_space => 'Espaço';

  @override
  String get key_backspace => 'Retrocesso';

  @override
  String get home_empty_title => 'Ainda não há filmes nem séries nesta lista.';

  @override
  String get home_empty_hint =>
      'Usa “Em Direto” no menu para ver canais, ou pesquisa conteúdo.';

  @override
  String get loading => 'A carregar...';

  @override
  String get greeting_morning => 'Bom dia';

  @override
  String get greeting_afternoon => 'Boa tarde';

  @override
  String get greeting_evening => 'Boa noite';

  @override
  String get featured_today => 'DESTAQUE DE HOJE';

  @override
  String get search_catalog_hint => 'Pesquisa em todo o teu catálogo';

  @override
  String get search_placeholder => 'Pesquisar filmes, séries, canais…';

  @override
  String get search_recent => 'Pesquisas recentes';

  @override
  String get search_recent_remove => 'Remover';

  @override
  String get no_channels => 'Sem canais';

  @override
  String get no_results_filter => 'Sem resultados para este filtro';

  @override
  String get preferred_audio => 'Áudio preferido';

  @override
  String get preferred_subtitles => 'Legendas preferidas';

  @override
  String get decoder_applies_next_video => 'Aplica-se ao abrir o próximo vídeo';

  @override
  String no_results_for(String query) {
    return 'Sem resultados para \"$query\"';
  }

  @override
  String saved_titles_count(int count) {
    return '$count títulos guardados';
  }

  @override
  String get history_cleared => 'Histórico de reprodução apagado';

  @override
  String get history_clear_failed =>
      'Não foi possível apagar o histórico de reprodução';

  @override
  String get appearance => 'Aparência';

  @override
  String get theme => 'Tema';

  @override
  String get standard => 'Padrão';

  @override
  String get light => 'Claro';

  @override
  String get dark => 'Escuro';

  @override
  String get trailer => 'Reboque';

  @override
  String get new_ep => 'Novo';

  @override
  String get continue_watching => 'Continuar assistindo';

  @override
  String get start_watching => 'Começar a assistir';

  @override
  String continue_watching_label(String season, String episode) {
    return 'Continuar: T $season Episódio $episode';
  }

  @override
  String get player_settings => 'Configurações do reprodutor';

  @override
  String get brightness_gesture => 'Gesto de brilho';

  @override
  String get brightness_gesture_description =>
      'Controlar o brilho deslizando verticalmente no lado esquerdo';

  @override
  String get volume_gesture => 'Gesto de volume';

  @override
  String get volume_gesture_description =>
      'Controlar o volume deslizando verticalmente no lado direito';

  @override
  String get seek_gesture => 'Gesto de busca';

  @override
  String get seek_gesture_description => 'Buscar deslizando horizontalmente';

  @override
  String get speed_up_on_long_press => 'Acelerar com toque longo';

  @override
  String get speed_up_on_long_press_description =>
      'Acelerar a reprodução ao manter pressionado';

  @override
  String get seek_on_double_tap => 'Buscar com toque duplo';

  @override
  String get seek_on_double_tap_description =>
      'Buscar para frente/trás com toque duplo';

  @override
  String get copied_to_clipboard => 'Copiado para a área de transferência';

  @override
  String get about => 'Sobre';

  @override
  String get app_version => 'Versão do aplicativo';

  @override
  String get support_on_github => 'Apoiar no GitHub';

  @override
  String get support_on_github_description =>
      'Contribuir para o projeto no GitHub';

  @override
  String get last_channel => 'Último canal';

  @override
  String get select_channel => 'Selecionar Canal';

  @override
  String get episodes => 'Episódios';

  @override
  String get next_episode => 'Próximo episódio';

  @override
  String get categories => 'Categorias';

  @override
  String get seasons => 'Temporadas';

  @override
  String season_number_format(int number) {
    return 'Temporada $number';
  }

  @override
  String episode_count_format(int count) {
    return '$count episódios';
  }

  @override
  String channel_count_format(int count) {
    return '$count canais';
  }

  @override
  String get video_info => 'Informações do Vídeo';

  @override
  String get video_info_not_found => 'Informações do vídeo não encontradas';

  @override
  String get name => 'Nome';

  @override
  String get content_type => 'Tipo de Conteúdo';

  @override
  String get plot => 'Enredo';

  @override
  String get duration_unknown => 'Desconhecido';

  @override
  String get url_copied_to_clipboard =>
      'URL copiada para a área de transferência';

  @override
  String get stream_id => 'ID da Transmissão';

  @override
  String get epg_channel_id => 'ID do Canal EPG';

  @override
  String get category => 'Categoria';

  @override
  String get add_to_favorites => 'Adicionar aos Favoritos';

  @override
  String get no_tracks_available => 'Nenhuma faixa disponível';

  @override
  String get live_stream_content_type => 'Transmissão ao Vivo';

  @override
  String get movie_content_type => 'Filme';

  @override
  String get series_content_type => 'Série';

  @override
  String get last_update => 'Última Atualização';

  @override
  String get minutes => 'min';

  @override
  String get duration_label => 'Duração';

  @override
  String get tmdb_global_search => 'Pesquisa Global TMDb';

  @override
  String get tmdb_credential_configured =>
      'Credencial TMDb armazenada com segurança';

  @override
  String get tmdb_credential_missing =>
      'Adicione sua chave de API TMDb ou token de acesso de leitura para habilitar a pesquisa global';

  @override
  String get tmdb_credential_label => 'Token de API TMDb';

  @override
  String get tmdb_credential_field_label =>
      'Chave de API ou token de acesso de leitura';

  @override
  String get tmdb_credential_save => 'Salvar credencial';

  @override
  String get tmdb_credential_saved => 'Credencial TMDb salva';

  @override
  String get tmdb_search_hint => 'Pesquisar filmes e séries no TMDb';

  @override
  String get tmdb_search_button => 'Pesquisar';

  @override
  String get tmdb_search_description =>
      'Digite pelo menos 3 caracteres e pressione Pesquisar. Os resultados ficam em cache por 24 horas para reduzir o uso da API.';

  @override
  String get tmdb_exact_match => 'Correspondência exata';

  @override
  String get tmdb_not_found_in_playlists => 'Não encontrado em suas listas';

  @override
  String tmdb_available_in(Object count) {
    return 'Disponível em $count item(ns) de lista';
  }

  @override
  String get tmdb_wishlist => 'Lista de desejos';

  @override
  String get save => 'Salvar';

  @override
  String get export_playlists_and_settings => 'Exportar listas e configurações';

  @override
  String get export_subtitle =>
      'Salvar todas as listas, credenciais e configurações do app';

  @override
  String get import_playlists_and_settings => 'Importar listas e configurações';

  @override
  String get import_subtitle =>
      'Restaurar listas e sobrescrever configurações correspondentes';

  @override
  String get backup_section => 'Backup';

  @override
  String get tmdb_credential_section => 'Token de API TMDb';

  @override
  String get export_success => 'Backup exportado com sucesso';

  @override
  String get export_cancelled => 'Exportação de backup cancelada';

  @override
  String get export_failed => 'Falha ao exportar backup';

  @override
  String import_success(Object count) {
    return 'Backup importado: $count listas restauradas';
  }

  @override
  String get import_cancelled => 'Importação de backup cancelada';

  @override
  String get import_failed => 'Falha ao importar backup';

  @override
  String import_summary(int created, int updated, int skipped) {
    return 'Importado: $created novos, $updated atualizados, $skipped ignorados';
  }

  @override
  String get backup_passphrase_title => 'Proteger este backup';

  @override
  String get backup_passphrase_subtitle =>
      'Escolha uma frase secreta para criptografar o backup. Deixe em branco para uma exportação JSON sem criptografia (as credenciais ficarão legíveis).';

  @override
  String get backup_passphrase_field => 'Frase secreta';

  @override
  String get backup_passphrase_confirm => 'Confirmar frase secreta';

  @override
  String get backup_passphrase_mismatch => 'As frases secretas não coincidem';

  @override
  String get backup_passphrase_required =>
      'Este backup está criptografado. Digite a frase secreta usada para criá-lo.';

  @override
  String get backup_passphrase_invalid =>
      'Frase secreta incorreta ou backup corrompido';

  @override
  String get backup_invalid_format => 'Arquivo de backup inválido';

  @override
  String backup_schema_unsupported(String version) {
    return 'Versão de backup não suportada: $version';
  }

  @override
  String get backup_plain_warning =>
      'Uma exportação sem criptografia mantém URLs, nomes de usuário e senhas legíveis no arquivo.';

  @override
  String get backup_strategy_title =>
      'A importação substituirá listas com o mesmo id.';

  @override
  String get backup_strategy_overwrite => 'Sobrescrever existentes';

  @override
  String get backup_strategy_keep_local => 'Manter versões locais';

  @override
  String get backup_encrypt => 'Criptografar';

  @override
  String get backup_skip_encryption => 'Sem criptografia';

  @override
  String get search_no_results => 'Nenhum resultado encontrado';

  @override
  String get search_in_your_lists => 'Em suas listas';

  @override
  String get search_from_your_iptv => 'Do seu IPTV';

  @override
  String get search_tmdb_section => 'TMDb';

  @override
  String get search_watch_action => 'Assistir';

  @override
  String playlist_load_failed(String error) {
    return 'Falha ao carregar as listas: $error';
  }

  @override
  String playlist_save_failed(String error) {
    return 'Falha ao salvar a lista: $error';
  }

  @override
  String playlist_update_failed(String error) {
    return 'Falha ao atualizar a lista: $error';
  }

  @override
  String playlist_delete_failed(String error) {
    return 'Falha ao excluir a lista: $error';
  }

  @override
  String m3u_file_read_failed(String error) {
    return 'Não foi possível ler o arquivo M3U: $error';
  }

  @override
  String get m3u_url_invalid_scheme =>
      'A URL deve começar com http:// ou https://';

  @override
  String m3u_url_http_status(String status) {
    return 'A URL M3U retornou HTTP $status';
  }

  @override
  String get m3u_url_response_too_large => 'A lista M3U é maior que 50 MB';

  @override
  String m3u_url_fetch_failed(String error) {
    return 'Não foi possível baixar a URL M3U: $error';
  }

  @override
  String get search_filter_all => 'Tudo';

  @override
  String get search_filter_movies => 'Filmes';

  @override
  String get search_filter_tv => 'TV';

  @override
  String get search_filter_wishlist => 'Lista de desejos';

  @override
  String get search_filter_people => 'Atores';

  @override
  String get search_person_hint => 'Busque um ator para ver sua filmografia';

  @override
  String get search_person_no_results => 'Sem resultados para este ator';

  @override
  String get search_back_to_actors => 'Voltar aos atores';

  @override
  String get search_filter_studios => 'Estúdios';

  @override
  String get search_studio_hint => 'Busque um estúdio para ver seus títulos';

  @override
  String get search_studio_no_results => 'Sem resultados para este estúdio';

  @override
  String get search_back_to_studios => 'Voltar aos estúdios';

  @override
  String get search_filter_genre => 'Gêneros';

  @override
  String get search_genre_hint => 'Escolha um gênero para ver seus títulos';

  @override
  String get search_genre_no_results => 'Você não tem títulos neste gênero';

  @override
  String get search_back_to_genres => 'Voltar aos gêneros';

  @override
  String get search_voice => 'Busca por voz';

  @override
  String get search_clear_history => 'Limpar histórico';

  @override
  String get search_clear_history_confirm =>
      'Remover todas as pesquisas recentes?';

  @override
  String get search_remove_from_wishlist => 'Remover da lista de desejos';

  @override
  String get search_wishlist_empty =>
      'Sua lista de desejos está vazia. Toque no marcador em qualquer resultado do TMDb para salvá-lo aqui.';

  @override
  String get search_detail_overview => 'Sinopse';

  @override
  String get search_detail_genres => 'Gêneros';

  @override
  String search_detail_runtime(int minutes) {
    return '$minutes min';
  }

  @override
  String search_detail_open_in_playlist(String playlist) {
    return 'Abrir em $playlist';
  }

  @override
  String get search_detail_not_in_playlists =>
      'Não está em nenhuma das suas listas';

  @override
  String get stream_info => 'Informações do stream';

  @override
  String get resolution => 'Resolução';

  @override
  String get frames_per_second => 'Quadros por segundo';

  @override
  String get video_codec => 'Codec de vídeo';

  @override
  String get audio_codec => 'Codec de áudio';

  @override
  String get audio_channels => 'Canais de áudio';

  @override
  String get bitrate => 'Bitrate';

  @override
  String get sort_recently_added => 'Recentes';

  @override
  String get view_all_movies => 'Todos os filmes';

  @override
  String get view_all_series => 'Todas as séries';

  @override
  String get view_all_live => 'Todos os canais';

  @override
  String get import_from_url => 'Importar de URL';

  @override
  String get import_url_subtitle =>
      'Baixa um arquivo de backup via HTTP — útil em TV boxes sem seletor de arquivos';

  @override
  String get import_url_hint => 'https://exemplo.com/backup.aipbak';

  @override
  String get import_url_invalid => 'URL inválida';

  @override
  String get import_url_failed => 'Não foi possível baixar o backup';

  @override
  String get import_from_device => 'Explorar o dispositivo';

  @override
  String get import_from_device_subtitle =>
      'Explorador de arquivos integrado — funciona em TV boxes sem seletor do sistema';

  @override
  String get file_browser_root_picker => 'Mudar pasta inicial';

  @override
  String get file_browser_parent_directory => 'Pasta superior';

  @override
  String get file_browser_permission_denied =>
      'Permissão de armazenamento negada. Conceda nas configurações para explorar arquivos.';

  @override
  String get file_browser_unreadable => 'Esta pasta não pode ser lida.';

  @override
  String get file_browser_no_roots =>
      'Nenhum armazenamento acessível encontrado neste dispositivo.';

  @override
  String get file_browser_empty => 'Nenhum arquivo compatível nesta pasta.';

  @override
  String get exit_confirm_title => 'Sair do aplicativo?';

  @override
  String get exit_confirm_message => 'Você está prestes a sair do Rensi IPTV.';

  @override
  String get exit_confirm_action => 'Sair';

  @override
  String get nav_home => 'Início';

  @override
  String get nav_browse => 'Explorar';

  @override
  String get nav_live => 'Ao vivo';

  @override
  String get nav_my_list => 'Minha lista';

  @override
  String get onboarding_requirements_hint =>
      'Você vai precisar da URL ou dos dados de acesso do seu provedor IPTV';

  @override
  String get nav_settings => 'Ajustes';

  @override
  String get empty_list_title => 'Sua lista está vazia';

  @override
  String get empty_list_body =>
      'Adicione títulos à sua lista e encontre-os aqui.';

  @override
  String get action_browse_catalogue => 'Explorar catálogo';

  @override
  String get video_decoding_label => 'Decodificação de vídeo';

  @override
  String get video_decoding_description =>
      'Automático funciona em quase todos os aparelhos. Mude apenas se um canal não reproduzir.';

  @override
  String get video_decoding_auto => 'Automático';

  @override
  String get video_decoding_hw => 'Hardware direto';

  @override
  String get video_decoding_software => 'Software';

  @override
  String get downloads_title => 'Downloads';

  @override
  String get downloads_empty => 'Ainda não há downloads';

  @override
  String get downloads_storage_used => 'Armazenamento usado';

  @override
  String get download_status_queued => 'Na fila';

  @override
  String get download_status_downloading => 'Baixando';

  @override
  String get download_status_paused => 'Pausado';

  @override
  String get download_status_complete => 'Concluído';

  @override
  String get download_status_failed => 'Falhou';

  @override
  String get download_pause => 'Pausar';

  @override
  String get download_resume => 'Retomar';

  @override
  String get download_cancel => 'Cancelar';

  @override
  String get download_delete => 'Excluir';

  @override
  String get download_send_to_tv => 'Enviar para a TV';

  @override
  String get download_for_offline => 'Baixar para ver offline';

  @override
  String get download_available_offline => 'Disponível offline';

  @override
  String get import_file => 'Import file';

  @override
  String get importing => 'Importing…';

  @override
  String get download_failed_retry =>
      'Falha no download — toque para tentar novamente';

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
  String get tv_ready_subtitle => 'Pronto para receber conteúdo do seu celular';

  @override
  String get tv_playback_settings => 'Configurações de reprodução';

  @override
  String get tv_replay_failed =>
      'Não foi possível recuperar este conteúdo para reproduzi-lo.';

  @override
  String get cast_need_wifi =>
      'Conecte-se à mesma rede Wi‑Fi da sua TV para transmitir.';

  @override
  String get download_err_http => 'Erro HTTP';

  @override
  String get download_err_start_failed => 'Não foi possível iniciar o download';

  @override
  String get download_err_file_missing =>
      'O arquivo baixado não está mais disponível';

  @override
  String get download_err_canceled => 'Download cancelado ou não encontrado';

  @override
  String get download_err_server_page =>
      'O servidor retornou uma página de erro (sessão expirada ou id inválido)';

  @override
  String get download_err_generic => 'O download falhou';

  @override
  String get download_retry => 'Tentar novamente';

  @override
  String get tv_cast_replay_hint =>
      'Assistido por transmissão do seu celular. Envie novamente do seu celular para reproduzir aqui.';

  @override
  String tv_status_discoverable(String deviceName) {
    return 'Visível como $deviceName';
  }

  @override
  String get tv_status_error => 'Não encontrada nesta rede';

  @override
  String get tv_empty_step_wifi => 'Mesmo Wi-Fi que a sua TV';

  @override
  String get tv_empty_step_phone => 'Abra o Rensi no seu celular';

  @override
  String get tv_empty_step_cast => 'Toque em Transmitir e escolha esta TV';

  @override
  String get tv_history_hint => 'Continue de onde parou';

  @override
  String get tv_preparing_series => 'Preparando…';

  @override
  String get developer => 'Desenvolvedor';

  @override
  String get dev_account => 'Conta';

  @override
  String get dev_server => 'Servidor';

  @override
  String get dev_application => 'Aplicativo';

  @override
  String get dev_catalogue => 'Catálogo';

  @override
  String get dev_playlist => 'Lista de reprodução';

  @override
  String get dev_expires => 'Expiração';

  @override
  String get dev_trial => 'Conta de teste';

  @override
  String get dev_active_connections => 'Conexões ativas';

  @override
  String get dev_max_connections => 'Conexões máximas';

  @override
  String get dev_created => 'Criado em';

  @override
  String get dev_output_formats => 'Formatos permitidos';

  @override
  String get dev_server_url => 'URL do servidor';

  @override
  String get dev_port => 'Porta';

  @override
  String get dev_https_port => 'Porta HTTPS';

  @override
  String get dev_protocol => 'Protocolo';

  @override
  String get dev_rtmp_port => 'Porta RTMP';

  @override
  String get dev_server_time => 'Hora do servidor';

  @override
  String get dev_build_number => 'Número da compilação';

  @override
  String get dev_schema_version => 'Esquema do banco de dados';

  @override
  String get dev_last_sync => 'Última sincronização';

  @override
  String get dev_never => 'Nunca';

  @override
  String get dev_source_url => 'URL de origem';

  @override
  String get dev_series => 'Séries';

  @override
  String get dev_items => 'Itens';

  @override
  String get dev_yes => 'Sim';

  @override
  String get dev_no => 'Não';

  @override
  String get dev_no_data => 'Nenhum dado disponível';

  @override
  String get dev_status => 'Status';

  @override
  String get tv_home_section => 'Tela inicial do Google TV';

  @override
  String get tv_home_section_subtitle =>
      'Escolha o que o Rensi publica na tela inicial da sua TV';

  @override
  String get tv_home_movies => 'Linha de filmes';

  @override
  String get tv_home_series => 'Linha de séries';

  @override
  String get tv_home_live => 'Linha de TV ao vivo';

  @override
  String get tv_home_watch_next => 'Continuar assistindo';

  @override
  String get tv_home_watch_next_subtitle =>
      'O que você deixou pela metade aparece na linha «Continuar assistindo» da TV';

  @override
  String get tv_home_row_movies => 'Rensi · Filmes';

  @override
  String get tv_home_row_series => 'Rensi · Séries';

  @override
  String get tv_home_row_live => 'Rensi · TV ao vivo';

  @override
  String tv_home_published(int count) {
    return 'Publicado: $count cartões';
  }

  @override
  String get tv_home_not_published => 'Não publicado';

  @override
  String tv_home_published_hidden(int count) {
    return '$count cartões · ainda não aparece no início';
  }

  @override
  String get tv_home_add_row => 'Mostrar esta fila no início';

  @override
  String get tv_home_add_row_subtitle => 'A TV vai pedir que você confirme';

  @override
  String get tv_home_single_row_subtitle =>
      'Os cartões do Rensi aparecem em uma única fileira; escolha o que ela inclui';

  @override
  String get tv_home_include_movies => 'Incluir filmes';

  @override
  String get tv_home_include_series => 'Incluir séries';

  @override
  String get tv_home_include_live => 'Incluir TV ao vivo';

  @override
  String tv_home_in_row(int count) {
    return '$count cartões na fileira do Rensi';
  }

  @override
  String tv_home_sent_unknown(int count) {
    return '$count cartões enviados · esta tela inicial não informa se os mostra';
  }

  @override
  String get tv_home_watch_next_google =>
      'O Rensi envia o que você deixou pela metade, mas o Google TV decide se mostra e pode omitir apps não aprovados pelo Google';

  @override
  String get tv_home_diagnostics => 'Diagnóstico da tela inicial';

  @override
  String get tv_home_diagnostics_subtitle =>
      'O que foi enviado à TV e o que ela aceitou';
}
