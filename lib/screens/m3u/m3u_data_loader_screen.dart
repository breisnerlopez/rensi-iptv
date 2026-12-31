import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:provider/provider.dart';
import '../playlist_screen.dart';
import 'm3u_home_screen.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';

class M3uDataLoaderScreen extends StatefulWidget {
  final Playlist playlist;
  final List<M3uItem> m3uItems;
  bool refreshAll = false;
  final List<M3uItem>? oldM3uItems;

  M3uDataLoaderScreen({
    super.key,
    required this.playlist,
    required this.m3uItems,
    this.refreshAll = false,
    this.oldM3uItems,
  });

  @override
  M3uDataLoaderScreenState createState() => M3uDataLoaderScreenState();
}

class M3uDataLoaderScreenState extends State<M3uDataLoaderScreen>
    with TickerProviderStateMixin {
  late AnimationController _animationController;
  late AnimationController _pulseAnimationController;
  late AnimationController _waveAnimationController;
  late Animation<double> _progressAnimation;
  late Animation<double> _pulseAnimation;
  late Animation<double> _waveAnimation;
  late M3uController _controller;

  Map<ProgressStep, String> get stepTitles => {
    // ProgressStep.userInfo: context.loc.loading_m3u,
    ProgressStep.categories: context.loc.preparing_categories,
    ProgressStep.liveChannels: context.loc.preparing_live_streams,
    ProgressStep.movies: context.loc.preparing_movies,
    ProgressStep.series: context.loc.preparing_series,
  };

  final Map<ProgressStep, IconData> stepIcons = {
    ProgressStep.userInfo: Icons.download,
    ProgressStep.categories: Icons.category,
    ProgressStep.liveChannels: Icons.live_tv,
    ProgressStep.movies: Icons.movie,
    ProgressStep.series: Icons.tv,
  };

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      duration: Duration(milliseconds: 3000),
      vsync: this,
    );

    _pulseAnimationController = AnimationController(
      duration: Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);

    _waveAnimationController = AnimationController(
      duration: Duration(milliseconds: 2000),
      vsync: this,
    )..repeat();

    _progressAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _animationController, curve: Curves.easeInOut),
    );

    _pulseAnimation = Tween<double>(begin: 0.8, end: 1.2).animate(
      CurvedAnimation(
        parent: _pulseAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    _waveAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _waveAnimationController, curve: Curves.linear),
    );

    _controller = M3uController(
      playlistId: widget.playlist.id,
      m3uItems: widget.m3uItems,
      refreshAll: widget.refreshAll,
    );

    _startLoading();
  }

  @override
  void dispose() {
    _animationController.dispose();
    _pulseAnimationController.dispose();
    _waveAnimationController.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _startLoading() async {
    final success = await _controller.loadAllData();

    if (success) {
      _animationController.animateTo(1.0);
      _pulseAnimationController.stop();
      _waveAnimationController.stop();
      // await Future.delayed(Duration(milliseconds: 800));

      AppState.currentPlaylist = widget.playlist;
      await UserPreferences.setLastPlaylist(widget.playlist.id);
      if (!mounted) return; // se salió con ATRÁS a la pantalla de debajo
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(
          builder: (context) => ChangeNotifierProvider.value(
            value: _controller,
            child: M3UHomeScreen(playlist: widget.playlist),
          ),
        ),
        (route) => false,
      );
    }
  }

  double _getProgressValue(ProgressStep step) {
    switch (step) {
      case ProgressStep.userInfo:
        return 0.2;
      case ProgressStep.categories:
        return 0.4;
      case ProgressStep.liveChannels:
        return 0.6;
      case ProgressStep.movies:
        return 0.8;
      case ProgressStep.series:
        return 1.0;
    }
  }

  /// Sin nada debajo, ATRÁS cerraría la app en silencio y las teclas siguientes
  /// irían a parar al lanzador: se pregunta antes.
  @override
  Widget build(BuildContext context) {
    final screen = _screen(context);
    return ModalRoute.of(context)?.isFirst ?? true
        ? ConfirmExitScope(always: true, child: screen)
        : screen;
  }

  Widget _screen(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0B0B0D), Color(0xFF16161B), Color(0xFF2A1A12)],
          ),
        ),
        child: ChangeNotifierProvider.value(
          value: _controller,
          child: Consumer<M3uController>(
            builder: (context, controller, child) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _animationController.animateTo(
                  _getProgressValue(controller.currentStep),
                );
              });

              return SafeArea(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 32, vertical: 40),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Top Section - Logo
                      Column(
                        children: [
                          AnimatedBuilder(
                            animation: _pulseAnimation,
                            builder: (context, child) {
                              return Transform.scale(
                                scale: _pulseAnimation.value,
                                child: Container(
                                  width: 100,
                                  height: 100,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        Color(0xFFC75F41),
                                        Color(0xFFA0472C),
                                      ],
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Color(
                                          0xFFC75F41,
                                        ).withOpacity(0.3),
                                        blurRadius: 20,
                                        spreadRadius: 5,
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    Icons.playlist_play,
                                    size: 60,
                                    color: Colors.white,
                                  ),
                                ),
                              );
                            },
                          ),
                          SizedBox(height: 24),
                          Text(
                            'Rensi IPTV',
                            // One wordmark, one typeface. This used to be
                            // BabaPro at +1.5 tracking while the home rendered
                            // the same brand in Bricolage at -0.4: two fonts and
                            // two trackings for one name. BabaPro appeared in
                            // exactly these two files.
                            style: TextStyle(
                              fontFamily: 'Bricolage Grotesque',
                              fontSize: AppThemes.h1Size,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: -1.1,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            context.loc.slogan,
                            style: TextStyle(
                              fontSize: AppThemes.labelSize,
                              color: Colors.white.withOpacity(0.7),
                              letterSpacing: 1,
                            ),
                          ),
                        ],
                      ),

                      // Middle Section - Current Step
                      Column(
                        children: [
                          // Wave Animation
                          AnimatedBuilder(
                            animation: _waveAnimation,
                            builder: (context, child) {
                              return SizedBox(
                                width: 200,
                                height: 200,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    // Outer waves
                                    for (int i = 0; i < 3; i++)
                                      Transform.scale(
                                        scale:
                                            1 +
                                            (i * 0.3) +
                                            (_waveAnimation.value * 0.5),
                                        child: Container(
                                          width: 120 + (i * 20),
                                          height: 120 + (i * 20),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Color(0xFFC75F41)
                                                  .withOpacity(
                                                    (1 - _waveAnimation.value) *
                                                        (0.3 - i * 0.1),
                                                  ),
                                              width: 2,
                                            ),
                                          ),
                                        ),
                                      ),
                                    // Center icon
                                    Container(
                                      width: 80,
                                      height: 80,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: LinearGradient(
                                          colors: [
                                            Color(0xFFC75F41),
                                            Color(0xFFA0472C),
                                          ],
                                        ),
                                      ),
                                      child: Icon(
                                        stepIcons[controller.currentStep],
                                        size: 40,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),

                          SizedBox(height: 32),

                          Text(
                            stepTitles[controller.currentStep]!,
                            style: TextStyle(
                              fontSize: AppThemes.bodySize,
                              fontWeight: FontWeight.w400,
                              color: Colors.white,
                            ),
                            textAlign: TextAlign.center,
                          ),

                          SizedBox(height: 40),

                          // Progress indicator
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: ProgressStep.values.map((step) {
                              bool isActive =
                                  step.index <= controller.currentStep.index;
                              bool isCurrent = step == controller.currentStep;

                              return AnimatedContainer(
                                duration: Duration(milliseconds: 300),
                                margin: EdgeInsets.symmetric(horizontal: 4),
                                width: isCurrent ? 32 : 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  color: isActive
                                      ? Color(0xFFC75F41)
                                      : Colors.white.withOpacity(0.3),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),

                      // Bottom Section - Progress
                      Column(
                        children: [
                          AnimatedBuilder(
                            animation: _progressAnimation,
                            builder: (context, child) {
                              return Column(
                                children: [
                                  Container(
                                    width: double.infinity,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(3),
                                      color: Colors.white.withOpacity(0.1),
                                    ),
                                    child: FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: _progressAnimation.value,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                          gradient: LinearGradient(
                                            colors: [
                                              Color(0xFFC75F41),
                                              Color(0xFFA0472C),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  SizedBox(height: 16),
                                  Text(
                                    '${(_progressAnimation.value * 100).toInt()}%',
                                    style: TextStyle(
                                      fontSize: AppThemes.bodySmallSize,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFFC75F41),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),

                          // Error handling
                          if (controller.errorMessage != null) ...[
                            SizedBox(height: 32),
                            Container(
                              padding: EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: Colors.red.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.red.withOpacity(0.3),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    color: Colors.red,
                                    size: 32,
                                  ),
                                  SizedBox(height: 12),
                                  Text(
                                    context.loc.error_occurred,
                                    style: TextStyle(
                                      fontSize: AppThemes.bodySmallSize,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.red,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  Text(
                                    _getLocalizedError(
                                      controller.errorKey,
                                      controller.errorMessage!,
                                    ),
                                    style: TextStyle(
                                      fontSize: AppThemes.labelSize,
                                      color: Colors.white.withOpacity(0.8),
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                  SizedBox(height: 16),
                                  ElevatedButton(
                                    onPressed: () {
                                      Navigator.pushAndRemoveUntil(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              PlaylistScreen(),
                                        ),
                                        (route) => false,
                                      );
                                    },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Color(0xFFC75F41),
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    child: Text(context.loc.close),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  String _getLocalizedError(String? errorKey, String fallbackMessage) {
    // Was returning '' → the M3U error card showed a blank body. Surface the
    // real message so the user knows what failed (bad URL, timeout, parse…).
    return fallbackMessage;
  }

  //   if (errorKey == null) return fallbackMessage;
  //
  //   switch (errorKey) {
  //     // case 'preparing_m3u_exception_no_source':
  //     //   return context.loc.preparing_m3u_exception_no_source;
  //     // case 'preparing_m3u_exception_empty':
  //     //   return context.loc.preparing_m3u_exception_empty;
  //     // case 'preparing_m3u_exception_parse':
  //     //   return context.loc.preparing_m3u_exception_parse(fallbackMessage);
  //     // case 'preparing_categories_exception':
  //       return context.loc.preparing_categories_exception(fallbackMessage);
  //     case 'preparing_live_streams_exception_2':
  //       return context.loc.preparing_live_streams_exception_2(fallbackMessage);
  //     case 'preparing_movies_exception_2':
  //       return context.loc.preparing_movies_exception_2(fallbackMessage);
  //     case 'preparing_series_exception_2':
  //       return context.loc.preparing_series_exception_2(fallbackMessage);
  //     default:
  //       return fallbackMessage;
  //   }
  // }
}
